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
  const CoursePick({required this.courseIds, required this.total, required this.titles, this.students, this.bundleIds = const []});

  /// pay: the NEW courses to buy. trial / record: the full list.
  final List<String> courseIds;

  /// pay: course packs to buy (several courses at one price per student).
  final List<String> bundleIds;
  final num total;
  final List<String> titles;

  /// pay / record with per-student prices: how many students get the courses.
  final int? students;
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
  /// Course packs on sale (pay mode, per-student terms): id, title, levels, courseIds, courseCount, price, paid, paidPrice.
  late final List<Map<String, dynamic>> _packs = SchoolService.list(widget.data['bundles']);
  final Set<String> _selectedPacks = {};
  String? _level; // null = levels of my school
  bool _onlyMine = true;

  bool get _pay => widget.mode == CoursePickMode.pay;
  bool get _trial => widget.mode == CoursePickMode.trial;

  /// Course prices are per student (× the students chosen). Old terms: one flat price per course.
  bool get _perStudent => !_trial && widget.data['perStudent'] != false;
  int get _placesPaid => (widget.data['studentsPaid'] as num?)?.toInt() ?? 0;
  int get _studentCount => (widget.data['studentCount'] as num?)?.toInt() ?? 0;
  late final _studentsCtl = TextEditingController(text: '${[_placesPaid, _studentCount, 1].reduce((a, b) => a > b ? a : b)}');
  int get _students => int.tryParse(_studentsCtl.text.trim()) ?? 0;
  int get _minStudents => _pay && _placesPaid > 0 ? _placesPaid : 1;
  int get _extraStudents => _pay && _placesPaid > 0 && _students > _placesPaid ? _students - _placesPaid : 0;

  /// Courses already on the term that cost more when students are added.
  List<Map<String, dynamic>> get _paidPerStudent =>
      _courses.where((c) => c['paid'] == true && c['paidPerStudent'] == true && ((c['paidPrice'] as num?) ?? 0) > 0).toList();

  @override
  void dispose() {
    _search.dispose();
    _studentsCtl.dispose();
    super.dispose();
  }

  bool get _showPacks => _pay && _perStudent && _packs.isNotEmpty;

  /// Courses held by the packs ticked now (not charged on their own).
  Map<String, String> get _inChosenPack => {
        for (final p in _packs.where((p) => _selectedPacks.contains(p['id'])))
          for (final id in ((p['courseIds'] as List?) ?? const [])) '$id': '${p['title']}',
      };

  List<Map<String, dynamic>> get _chosenPacks => _packs.where((p) => _selectedPacks.contains(p['id']) && p['paid'] != true).toList();

  /// Packs already on the term that cost more when students are added.
  List<Map<String, dynamic>> get _paidPacks => _packs.where((p) => p['paid'] == true && ((p['paidPrice'] as num?) ?? 0) > 0).toList();

  bool _isLocked(Map<String, dynamic> c) =>
      widget.locked.contains(c['id']) || (_pay && c['paid'] == true) || (_pay && _inChosenPack.containsKey('${c['id']}'));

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

  void _togglePack(Map<String, dynamic> p) {
    if (p['paid'] == true) return;
    setState(() {
      final id = '${p['id']}';
      if (!_selectedPacks.remove(id)) _selectedPacks.add(id);
    });
  }

  num get _total {
    final courses = _chosen.fold<num>(0, (n, c) => n + ((c['price'] as num?) ?? 0));
    if (!_perStudent) return courses;
    if (!_pay) {
      // record: every course on the term at its price (already-paid ones keep theirs) × students.
      return _courses.where((c) => _selected.contains(c['id'])).fold<num>(0, (n, c) => n + (((c['paid'] == true ? c['paidPrice'] : c['price']) as num?) ?? 0)) * _students;
    }
    final packs = _chosenPacks.fold<num>(0, (n, p) => n + ((p['price'] as num?) ?? 0));
    final extra = (_paidPerStudent.fold<num>(0, (n, c) => n + ((c['paidPrice'] as num?) ?? 0)) +
            _paidPacks.fold<num>(0, (n, p) => n + ((p['paidPrice'] as num?) ?? 0))) *
        _extraStudents;
    return (courses + packs) * _students + extra;
  }

  bool get _studentsOk => !_perStudent || _students >= _minStudents;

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
    if (!_studentsOk) {
      showSnack(context, _placesPaid > 0 && _pay ? 'You already paid for $_placesPaid students. Enter $_placesPaid or more.' : 'Enter how many students get the courses.', error: true);
      return;
    }
    final packs = _pay ? _chosenPacks : const <Map<String, dynamic>>[];
    Navigator.pop(context, CoursePick(
      courseIds: list.map((c) => '${c['id']}').toList(),
      total: _total,
      titles: [...packs.map((p) => '${p['title']} (${trSchool(context, 'course pack')})'), ...list.map((c) => '${c['title']}')],
      students: _perStudent ? _students : null,
      bundleIds: packs.map((p) => '${p['id']}').toList(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.getSecondaryTextColor(context);
    final visible = _visible;
    final chosen = _chosen;
    final hiddenOther = _courses.where((c) => c['fitsSchool'] == false).length;
    final packsChosen = _chosenPacks;
    final canFinish = _pay ? (chosen.isNotEmpty || packsChosen.isNotEmpty || _extraStudents > 0) && _studentsOk : true;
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
                      : [
                          [
                            if (packsChosen.isNotEmpty) plural(packsChosen.length, trSchool(context, 'pack')),
                            if (!_pay || chosen.isNotEmpty || packsChosen.isEmpty) _pay ? plural(chosen.length, trSchool(context, 'course')) : plural(_selected.length, trSchool(context, 'course')),
                          ].join(' + '),
                          if (_perStudent) plural(_students, trSchool(context, 'student')),
                        ].join(' × '),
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
            text: _perStudent
                ? 'Choose the courses and how many students get them this term. Each course costs its price per student, so the total changes with the number of students. '
                    'Then choose which students are in the plan (Students → Students in the plan).'
                : 'Choose the courses your school will use this term. Each course has one price for the whole term. '
                    'Students get the courses made for their class level.',
          ),
        if (_perStudent && widget.mode != CoursePickMode.trial) _studentsCard(),
        if (_showPacks) _packsCard(),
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

  Widget _studentsCard() {
    final muted = AppTheme.getSecondaryTextColor(context);
    void bump(int d) {
      final n = (_students + d).clamp(_minStudents, 100000);
      setState(() => _studentsCtl.text = '$n');
    }

    return SectionCard(
      icon: Icons.groups_outlined,
      title: trSchool(context, 'Students who get the courses'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 6, children: [
          IconButton.outlined(onPressed: _students > _minStudents ? () => bump(-1) : null, icon: const Icon(Icons.remove)),
          const SizedBox(width: 8),
          SizedBox(
            width: 110,
            child: TextField(
              controller: _studentsCtl,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              decoration: const InputDecoration(isDense: true),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.outlined(key: const ValueKey('students-plus'), onPressed: () => bump(1), icon: const Icon(Icons.add)),
          const SizedBox(width: 8),
          if (_studentCount > 0 && _students != _studentCount && _studentCount >= _minStudents)
            TextButton(onPressed: () => setState(() => _studentsCtl.text = '$_studentCount'), child: Text('${trSchool(context, 'All registered')} ($_studentCount)')),
        ]),
        const SizedBox(height: 8),
        Text(
          [
            '${trSchool(context, 'Registered students')}: $_studentCount.',
            if (_pay && _placesPaid > 0) '${trSchool(context, 'Already paid for')} $_placesPaid ${trSchool(context, 'students this term; you can add more')}.',
            if (_extraStudents > 0 && _paidPacks.isNotEmpty)
              '+$_extraStudents ${trSchool(context, 'students on the')} ${plural(_paidPacks.length, trSchool(context, 'pack'))} ${trSchool(context, 'already paid')}: ${fmtMoney(_paidPacks.fold<num>(0, (n, p) => n + ((p['paidPrice'] as num?) ?? 0)) * _extraStudents, widget.currency)}.',
            if (_extraStudents > 0 && _paidPerStudent.isNotEmpty)
              '+$_extraStudents ${trSchool(context, 'students on the')} ${plural(_paidPerStudent.length, trSchool(context, 'course'))} ${trSchool(context, 'already paid')}: ${fmtMoney(_paidPerStudent.fold<num>(0, (n, c) => n + ((c['paidPrice'] as num?) ?? 0)) * _extraStudents, widget.currency)}.',
            if (!_studentsOk) '${trSchool(context, 'Enter at least')} $_minStudents.',
          ].join(' '),
          style: TextStyle(fontSize: 12.5, color: _studentsOk ? muted : Colors.red),
        ),
      ]),
    );
  }

  /// Course packs: several courses at one price per student.
  Widget _packsCard() {
    final muted = AppTheme.getSecondaryTextColor(context);
    return SectionCard(
      icon: Icons.inventory_2_outlined,
      title: trSchool(context, 'Course packs'),
      subtitle: trSchool(context, 'Many courses at one price per student. Courses added to a pack later are included.'),
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
      child: Column(children: [
        for (var i = 0; i < _packs.length; i++) ...[
          if (i > 0) const RowDivider(),
          Builder(builder: (_) {
            final p = _packs[i];
            final paid = p['paid'] == true;
            final on = paid || _selectedPacks.contains(p['id']);
            final levels = ((p['levels'] as List?) ?? const []).map((e) => '$e').toList();
            return EntityTile(
              key: ValueKey('pack-${p['id']}'),
              onTap: paid ? null : () => _togglePack(p),
              leading: const CircleAvatar(child: Icon(Icons.inventory_2_outlined)),
              title: '${p['title']}',
              subtitle: [if (levels.isNotEmpty) levels.join(', '), plural((p['courseCount'] as num?)?.toInt() ?? 0, trSchool(context, 'course'))].join(' · '),
              pills: [
                if (paid) const StatusPill('Paid', tone: Tone.good, icon: Icons.check_circle),
                if (p['fitsSchool'] == false) const StatusPill('Other levels', tone: Tone.neutral),
              ],
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(fmtMoney((paid ? p['paidPrice'] ?? p['price'] : p['price']) as num?, widget.currency),
                      style: TextStyle(fontWeight: FontWeight.w700, color: paid ? muted : AppTheme.getTextColor(context))),
                  Text(trSchool(context, 'per student'), style: TextStyle(fontSize: 11, color: muted)),
                ]),
                Checkbox(value: on, onChanged: paid ? null : (_) => _togglePack(p)),
              ]),
            );
          }),
        ],
      ]),
    );
  }

  Widget _tile(Map<String, dynamic> c, Color muted) {
    final id = '${c['id']}';
    final locked = _isLocked(c);
    final inPack = _pay ? (_inChosenPack[id] ?? (c['paidInPack'] as String?)) : null;
    final on = _selected.contains(id);
    final levels = ((c['levels'] as List?) ?? const []).map((e) => '$e').toList();
    final subject = '${c['subject'] ?? ''}';
    return EntityTile(
      onTap: locked ? null : () => _toggle(c),
      leading: CourseThumb(url: c['thumbnail'] as String?, size: 48),
      title: '${c['title']}',
      subtitle: [if (subject.isNotEmpty) subject, if (levels.isNotEmpty) levels.join(', ')].join(' · '),
      pills: [
        if (inPack != null) StatusPill('${trSchool(context, 'In pack')}: $inPack', tone: Tone.good, icon: Icons.inventory_2_outlined)
        else if (_pay && c['paid'] == true) const StatusPill('Paid', tone: Tone.good, icon: Icons.check_circle),
        if (!_pay && c['paid'] == true) const StatusPill('On this term', tone: Tone.good),
        if (c['inTrial'] == true && !_trial) const StatusPill('Trial course', tone: Tone.info),
        if (c['inSyllabus'] == true) const StatusPill('Class syllabus', tone: Tone.info),
        if (c['customPrice'] == true && !_trial) const StatusPill('Special price', tone: Tone.warn),
      ],
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (!_trial)
          Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(
              fmtMoney((c['paid'] == true && c['paidPrice'] != null ? c['paidPrice'] : c['price']) as num?, widget.currency),
              style: TextStyle(fontWeight: FontWeight.w700, color: locked ? muted : AppTheme.getTextColor(context)),
            ),
            if (_perStudent && (c['paid'] != true || c['paidPerStudent'] == true))
              Text(trSchool(context, 'per student'), style: TextStyle(fontSize: 11, color: muted)),
          ]),
        Checkbox(value: on || locked, onChanged: locked ? null : (_) => _toggle(c)),
      ]),
    );
  }
}
