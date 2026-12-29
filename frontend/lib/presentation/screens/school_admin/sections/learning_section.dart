import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../config/app_theme.dart';
import '../../../../services/api/school_service.dart';
import '../../../../services/api/teacher_tools_service.dart' show saveAndOpenDocument;
import '../../../../widgets/school/school_ui.dart';
import '../school_admin_dashboard_screen.dart';

/// "Course learning": what each student did in the ECH courses this term —
/// courses started, progress, study time at school and at home (the parent's
/// phone), lessons completed, quiz average. Tap a student for each course.
class LearningSection extends StatefulWidget {
  LearningSection({super.key, required SchoolCtx c})
      : svc = c.svc,
        schoolId = c.schoolId,
        classId = null;

  /// A class teacher's view: their class only (the server checks it too).
  const LearningSection.forClass({super.key, required this.svc, required this.schoolId, required String this.classId});

  final SchoolService svc;
  final String schoolId;
  /// Set for a class teacher: the class filter is fixed.
  final String? classId;

  @override
  State<LearningSection> createState() => _LearningSectionState();
}

class _LearningSectionState extends State<LearningSection> {
  String? _termId;
  late String? _classId = widget.classId;
  int _page = 1;
  bool _exporting = false;
  final _search = TextEditingController();
  Timer? _debounce;
  Map<String, dynamic>? _data;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final d = await widget.svc.learningReport(widget.schoolId, termId: _termId, classId: _classId, search: _search.text.trim(), page: _page);
      if (!mounted) return;
      setState(() {
        _data = d;
        _termId ??= (d['term'] as Map?)?['id'] as String?;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  /// Every student of the current term/class filter as a spreadsheet (CSV).
  Future<void> _exportCsv() async {
    setState(() => _exporting = true);
    try {
      final f = await widget.svc.learningReportCsv(widget.schoolId, termId: _termId, classId: _classId, search: _search.text.trim());
      await saveAndOpenDocument(f.bytes, f.fileName);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _searchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () { _page = 1; _load(); });
  }

  @override
  Widget build(BuildContext context) {
    if (_data == null) {
      return _error != null ? ErrorRetry(message: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator());
    }
    final d = _data!;
    final terms = SchoolService.list(d['terms']);
    final classes = SchoolService.list(d['classes']);
    final students = SchoolService.list(d['students']);
    final sum = Map<String, dynamic>.from(d['summary'] as Map? ?? {});
    final totalPages = (d['totalPages'] as num?)?.toInt() ?? 1;
    final range = d['range'] as Map?;

    return SchoolPage(onRefresh: _load, children: [
      Wrap(spacing: 12, runSpacing: 12, children: [
        if (terms.isNotEmpty)
          SizedBox(
            width: 240,
            child: DropdownButtonFormField<String>(
              initialValue: _termId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Term', prefixIcon: Icon(Icons.date_range_outlined)),
              items: [for (final t in terms) DropdownMenuItem(value: '${t['id']}', child: Text('${t['label']}'))],
              onChanged: (v) { _termId = v; _page = 1; _load(); },
            ),
          ),
        if (widget.classId == null) SizedBox(
          width: 240,
          child: DropdownButtonFormField<String?>(
            initialValue: _classId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Class', prefixIcon: Icon(Icons.meeting_room_outlined)),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('All classes')),
              for (final c in classes) DropdownMenuItem<String?>(value: '${c['id']}', child: Text('${c['name']}')),
            ],
            onChanged: (v) { _classId = v; _page = 1; _load(); },
          ),
        ),
        SizedBox(
          width: 280,
          child: TextField(
            controller: _search,
            decoration: const InputDecoration(labelText: 'Search name or student code', prefixIcon: Icon(Icons.search)),
            onChanged: _searchChanged,
          ),
        ),
        OutlinedButton.icon(
          onPressed: _exporting ? null : _exportCsv,
          icon: _exporting ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.table_view_outlined),
          label: const T('Export (Excel / CSV)'),
        ),
      ]),
      if (terms.isEmpty && range != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('No terms set up yet: showing ${range['from']} to ${range['to']}.', style: TextStyle(color: AppTheme.getSecondaryTextColor(context))),
        ),
      MiniStats(items: [
        MiniStat('${sum['activeStudents'] ?? 0} / ${sum['students'] ?? 0}', 'Studied this term', tone: (sum['activeStudents'] ?? 0) > 0 ? Tone.good : Tone.warn),
        MiniStat(formatStudyTime(sum['totalSeconds']), 'Total study time'),
        MiniStat(formatStudyTime(sum['averageSecondsPerStudent']), 'Per student'),
      ]),
      Wrap(spacing: 8, runSpacing: 8, children: [
        StatusPill('At school ${formatStudyTime(sum['schoolSeconds'])}', tone: Tone.good, icon: Icons.school_outlined),
        StatusPill('At home ${formatStudyTime(sum['homeSeconds'])}', tone: Tone.info, icon: Icons.home_outlined),
      ]),
      if (_loading)
        const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
      else if (_error != null)
        ErrorRetry(message: _error!, onRetry: _load)
      else if (students.isEmpty)
        const EmptyState(icon: Icons.school_outlined, title: 'No students found')
      else
        SectionCard(
          icon: Icons.play_lesson_outlined,
          title: 'Students',
          subtitle: 'Study time is counted while a lesson is open. Tap a student for each course.',
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 8),
          child: LayoutBuilder(builder: (context, box) {
            if (box.maxWidth < 700) {
              return Column(children: [
                for (var i = 0; i < students.length; i++) ...[
                  if (i > 0) const RowDivider(),
                  EntityTile(
                    dense: true,
                    onTap: () => _openStudent(students[i]),
                    leading: InitialsAvatar('${students[i]['fullName']}', tone: _activityTone(students[i])),
                    title: '${students[i]['fullName']}',
                    subtitle: [students[i]['studentCode'], students[i]['className']].whereType<String>().join(' · '),
                    trailing: Text(formatStudyTime(students[i]['seconds']), style: const TextStyle(fontWeight: FontWeight.w700)),
                    pills: _pills(students[i]),
                  ),
                ],
              ]);
            }
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                showCheckboxColumn: false,
                headingTextStyle: TextStyle(fontWeight: FontWeight.w600, color: AppTheme.getTextColor(context)),
                columnSpacing: 20,
                columns: const [
                  DataColumn(label: Text('Student')),
                  DataColumn(label: Text('Class')),
                  DataColumn(label: Text('Courses'), numeric: true),
                  DataColumn(label: Text('Progress'), numeric: true),
                  DataColumn(label: Text('Time'), numeric: true),
                  DataColumn(label: Text('At school'), numeric: true),
                  DataColumn(label: Text('At home'), numeric: true),
                  DataColumn(label: Text('Lessons'), numeric: true),
                  DataColumn(label: Text('Quizzes'), numeric: true),
                  DataColumn(label: Text('Last studied')),
                ],
                rows: [
                  for (final s in students)
                    DataRow(
                      onSelectChanged: (_) => _openStudent(s),
                      cells: [
                        DataCell(Text('${s['fullName']}${s['studentCode'] != null ? '\n${s['studentCode']}' : ''}')),
                        DataCell(Text('${s['className'] ?? '—'}')),
                        DataCell(Text('${s['coursesStarted'] ?? 0}${(s['coursesCompleted'] ?? 0) > 0 ? ' (${s['coursesCompleted']} done)' : ''}')),
                        DataCell(Text('${s['averageProgress'] ?? 0}%')),
                        DataCell(Text(formatStudyTime(s['seconds']), style: const TextStyle(fontWeight: FontWeight.w700))),
                        DataCell(Text(formatStudyTime(s['schoolSeconds']))),
                        DataCell(Text(formatStudyTime(s['homeSeconds']))),
                        DataCell(Text('${s['lessonsCompleted'] ?? 0}')),
                        DataCell(Text(s['quizAverage'] == null ? '—' : '${(s['quizAverage'] as num).round()}%')),
                        DataCell(Text(_ago(s['lastLearningAt']))),
                      ],
                    ),
                ],
              ),
            );
          }),
        ),
      if (totalPages > 1)
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(icon: const Icon(Icons.chevron_left), onPressed: _page > 1 ? () { _page--; _load(); } : null),
          Text('Page $_page of $totalPages'),
          IconButton(icon: const Icon(Icons.chevron_right), onPressed: _page < totalPages ? () { _page++; _load(); } : null),
        ]),
    ]);
  }

  Tone _activityTone(Map<String, dynamic> s) {
    final secs = (s['seconds'] as num?) ?? 0;
    return secs <= 0 ? Tone.bad : secs < 3600 ? Tone.warn : Tone.good;
  }

  List<Widget> _pills(Map<String, dynamic> s) => [
        StatusPill('${s['coursesStarted'] ?? 0} course(s) · ${s['averageProgress'] ?? 0}%', tone: Tone.info),
        if ((s['schoolSeconds'] ?? 0) > 0) StatusPill('School ${formatStudyTime(s['schoolSeconds'])}', tone: Tone.good),
        if ((s['homeSeconds'] ?? 0) > 0) StatusPill('Home ${formatStudyTime(s['homeSeconds'])}', tone: Tone.good),
        if (s['quizAverage'] != null) StatusPill('Quizzes ${(s['quizAverage'] as num).round()}%', tone: Tone.neutral),
        if ((s['seconds'] ?? 0) == 0) const StatusPill('Not started this term', tone: Tone.bad),
      ];

  void _openStudent(Map<String, dynamic> s) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StudentLearningScreen(svc: widget.svc, schoolId: widget.schoolId, userId: '${s['id']}', name: '${s['fullName']}', termId: _termId),
    ));
  }
}

/// One student's ECH courses: progress, chapters, study time and quizzes.
class StudentLearningScreen extends StatefulWidget {
  const StudentLearningScreen({super.key, required this.svc, required this.schoolId, required this.userId, required this.name, this.termId});
  final SchoolService svc;
  final String schoolId;
  final String userId;
  final String name;
  final String? termId;

  @override
  State<StudentLearningScreen> createState() => _StudentLearningScreenState();
}

class _StudentLearningScreenState extends State<StudentLearningScreen> {
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await widget.svc.studentLearning(widget.schoolId, widget.userId, termId: widget.termId);
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      body: d == null
          ? (_error != null ? ErrorRetry(message: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : _body(context, d),
    );
  }

  Widget _body(BuildContext context, Map<String, dynamic> d) {
    final st = Map<String, dynamic>.from(d['student'] as Map? ?? {});
    final totals = Map<String, dynamic>.from(d['totals'] as Map? ?? {});
    final courses = SchoolService.list(d['courses']);
    final days = SchoolService.list(d['days']);
    final term = d['term'] as Map?;
    final muted = AppTheme.getSecondaryTextColor(context);

    return SchoolPage(onRefresh: _load, children: [
      Text(
        [st['studentCode'], st['className'], term?['label']].whereType<String>().join(' · '),
        style: TextStyle(color: muted),
      ),
      MiniStats(items: [
        MiniStat(formatStudyTime(totals['seconds']), 'Study time'),
        MiniStat('${totals['lessonsCompleted'] ?? 0}', 'Lessons done'),
        MiniStat('${totals['activeDays'] ?? 0}', 'Days studied'),
      ]),
      Wrap(spacing: 8, runSpacing: 8, children: [
        StatusPill('At school ${formatStudyTime(totals['schoolSeconds'])}', tone: Tone.good, icon: Icons.school_outlined),
        StatusPill('At home ${formatStudyTime(totals['homeSeconds'])}', tone: Tone.info, icon: Icons.home_outlined),
      ]),
      if (days.isNotEmpty)
        SectionCard(
          icon: Icons.bar_chart_rounded,
          title: 'Study time per day',
          child: _DayBars(days: days),
        ),
      if (courses.isEmpty)
        const EmptyState(icon: Icons.play_lesson_outlined, title: 'No courses started yet', message: 'Courses appear here once the student opens a lesson.')
      else
        for (final c in courses)
          SectionCard(
            icon: Icons.menu_book_outlined,
            title: '${c['title']}',
            subtitle: '${c['completedLessons']} of ${c['totalLessons']} lessons'
                '${c['lastStudiedAt'] != null ? ' · last studied ${_ago(c['lastStudiedAt'])}' : ''}',
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ProgressLine(percent: (c['progress'] as num?)?.round(), label: 'Course progress'),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                StatusPill('Time ${formatStudyTime(c['seconds'])}', tone: Tone.info),
                StatusPill('School ${formatStudyTime(c['schoolSeconds'])}', tone: Tone.neutral),
                StatusPill('Home ${formatStudyTime(c['homeSeconds'])}', tone: Tone.neutral),
                if (c['quizAverage'] != null) StatusPill('Quizzes ${(c['quizAverage'] as num).round()}% (${c['quizCount']})', tone: Tone.good),
              ]),
              if (SchoolService.list(c['chapters']).isNotEmpty) ...[
                const SizedBox(height: 12),
                for (final ch in SchoolService.list(c['chapters']))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ProgressLine(percent: (ch['progress'] as num?)?.round(), label: '${ch['title']} (${ch['completedLessons']}/${ch['totalLessons']})'),
                  ),
              ],
            ]),
          ),
    ]);
  }
}

/// Simple bars: one per day with study, school part darker than home part.
class _DayBars extends StatelessWidget {
  const _DayBars({required this.days});
  final List<Map<String, dynamic>> days;

  @override
  Widget build(BuildContext context) {
    final maxSecs = days.map((d) => (d['seconds'] as num?) ?? 0).fold<num>(1, (a, b) => b > a ? b : a);
    final school = toneColor(context, Tone.good);
    final home = toneColor(context, Tone.info);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: 120,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: true,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final d in days)
              Tooltip(
                message: '${d['day']}: ${formatStudyTime(d['seconds'])}',
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Container(width: 14, height: 110 * (((d['home'] as num?) ?? 0) / maxSecs), color: home),
                    Container(width: 14, height: 110 * (((d['school'] as num?) ?? 0) / maxSecs), color: school),
                  ]),
                ),
              ),
          ]),
        ),
      ),
      const SizedBox(height: 8),
      Row(children: [
        Container(width: 10, height: 10, color: school),
        const SizedBox(width: 4),
        const Text('At school'),
        const SizedBox(width: 14),
        Container(width: 10, height: 10, color: home),
        const SizedBox(width: 4),
        const Text('At home'),
      ]),
    ]);
  }
}

/// "2h 05m", "12 min", "0 min" (short enough for the summary tiles on phones).
String formatStudyTime(dynamic seconds) {
  final s = (seconds as num?)?.toInt() ?? 0;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
  return '$m min';
}

String _ago(dynamic iso) {
  if (iso == null) return '—';
  final t = DateTime.tryParse('$iso');
  if (t == null) return '—';
  final diff = DateTime.now().difference(t.toLocal());
  if (diff.inMinutes < 60) return 'just now';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  if (diff.inDays < 30) return '${diff.inDays} d ago';
  return '${t.day}/${t.month}/${t.year}';
}
