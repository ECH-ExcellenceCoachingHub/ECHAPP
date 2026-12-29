import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../config/app_theme.dart';
import '../../../../services/api/checkout_service.dart';
import '../../../../services/api/school_service.dart';
import '../../../../widgets/payments/checkout_sheet.dart';
import '../../../../widgets/school/school_ui.dart';
import '../school_admin_dashboard_screen.dart';
import 'course_picker_screen.dart';

/// School terms (calendar) and what was paid for each.
///
/// Per-course billing (new schools): the school picks courses for a term and
/// pays a price per course (set by ECH for this school). Per-student billing
/// (older schools): student places per term. The school pays online (MoMo /
/// Airtel / card through iTechPay); ECH (super admin) can also record
/// payments made another way and sets the prices.
class BillingSection extends StatefulWidget {
  const BillingSection({super.key, required this.c});
  final SchoolCtx c;

  @override
  State<BillingSection> createState() => _BillingSectionState();
}

class _BillingSectionState extends State<BillingSection> {
  final _key = GlobalKey<AsyncBodyState<Map<String, dynamic>>>();
  final _trialKey = GlobalKey<AsyncBodyState<Map<String, dynamic>>>();

  SchoolService get _svc => widget.c.svc;
  String get _sid => widget.c.schoolId;

  Future<void> _reloadAll() async {
    _key.currentState?.reload();
    _trialKey.currentState?.reload();
    await widget.c.reloadSchool();
  }

  // ── Terms ──────────────────────────────────────────────────────────────

  Future<void> _termDialog({Map<String, dynamic>? term}) async {
    final year = TextEditingController(text: term?['academicYear'] ?? '${DateTime.now().year}');
    int number = (term?['term'] as num?)?.toInt() ?? 1;
    DateTime? start = parseDate(term?['startDate']);
    DateTime? end = parseDate(term?['endDate']);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        Future<void> pick(bool isStart) async {
          final d = await showDatePicker(context: ctx, firstDate: DateTime(2020), lastDate: DateTime(2100), initialDate: (isStart ? start : end) ?? DateTime.now());
          if (d != null) set(() => isStart ? start = d : end = d);
        }
        return AlertDialog(
          title: T(term == null ? 'Add term' : 'Edit term dates'),
          content: SizedBox(
            width: 400,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(child: TextField(controller: year, enabled: term == null, decoration: const InputDecoration(labelText: 'Academic year'))),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: number,
                    decoration: const InputDecoration(labelText: 'Term'),
                    items: const [DropdownMenuItem(value: 1, child: T('Term 1')), DropdownMenuItem(value: 2, child: T('Term 2')), DropdownMenuItem(value: 3, child: T('Term 3'))],
                    onChanged: term == null ? (v) => set(() => number = v ?? 1) : null,
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: () => pick(true), child: Text(start == null ? trSchool(ctx, 'Start date') : '${trSchool(ctx, 'Starts')} ${fmtDate(start)}'))),
                const SizedBox(width: 12),
                Expanded(child: OutlinedButton(onPressed: () => pick(false), child: Text(end == null ? trSchool(ctx, 'End date') : '${trSchool(ctx, 'Ends')} ${fmtDate(end)}'))),
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
            FilledButton(onPressed: start != null && end != null ? () => Navigator.pop(ctx, true) : null, child: const T('Save')),
          ],
        );
      }),
    );
    if (ok != true) return;
    try {
      final body = {'academicYear': year.text.trim(), 'term': number, 'startDate': start!.toIso8601String(), 'endDate': end!.toIso8601String()};
      if (term == null) {
        await _svc.createTerm(_sid, body);
      } else {
        await _svc.updateTerm(_sid, '${term['id']}', {'startDate': body['startDate'], 'endDate': body['endDate']});
      }
      _key.currentState?.reload();
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  /// A term the school can still pay for: not ended, not waived by ECH.
  bool _payable(Map<String, dynamic> t) {
    final st = (t['billing'] as Map?)?['status'];
    final end = parseDate(t['endDate']);
    return st != 'waived' && (end == null || !end.isBefore(DateTime.now()));
  }

  bool _perCourse(Map<String, dynamic> t) => (t['model'] ?? (t['billing'] as Map?)?['model']) == 'per_course';

  List<Map<String, dynamic>> _termCourses(Map<String, dynamic> t) => SchoolService.list((t['billing'] as Map?)?['courses']);
  List<Map<String, dynamic>> _termPacks(Map<String, dynamic> t) => SchoolService.list((t['billing'] as Map?)?['bundles']);

  // ── Per-course: school admin chooses and pays ──────────────────────────

  Future<void> _payCourses(Map<String, dynamic> term) async {
    Map<String, dynamic> options;
    try {
      options = await _svc.termCourseOptions(_sid, '${term['id']}');
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
      return;
    }
    if (!mounted) return;
    final topUp = _termCourses(term).isNotEmpty || _termPacks(term).isNotEmpty;
    final pick = await CoursePickerScreen.open(
      context,
      title: topUp ? 'Add courses or students — ${term['label']}' : 'Choose courses — ${term['label']}',
      data: options,
      // First payment of a term: tick the class syllabus courses for the admin.
      initial: topUp ? const {} : ((options['suggestedCourseIds'] as List?) ?? const []).map((e) => '$e').toSet(),
    );
    if (pick == null || (pick.courseIds.isEmpty && pick.students == null) || !mounted) return;
    if (pick.total <= 0) {
      showSnack(context, 'ECH has not set a price for your school yet. Please contact ECH.', error: true);
      return;
    }
    final admin = widget.c.school['admin'];
    final result = await showCheckoutSheet(
      context,
      item: CheckoutItem.schoolTermCourses(termId: '${term['id']}', courseIds: pick.courseIds, students: pick.students, schoolId: _sid, bundleIds: pick.bundleIds),
      title: '${term['label']}',
      subtitle: [
        '${widget.c.school['name'] ?? 'School'}',
        if (pick.bundleIds.isNotEmpty) plural(pick.bundleIds.length, 'course pack'),
        if (pick.courseIds.isNotEmpty) plural(pick.courseIds.length, 'course'),
        if (pick.students != null) plural(pick.students, 'student'),
      ].join(' · '),
      amount: pick.total,
      defaultPhone: (admin is Map ? admin['phone'] : null)?.toString() ?? widget.c.school['phone']?.toString(),
      defaultEmail: (admin is Map ? admin['email'] : null)?.toString() ?? widget.c.school['email']?.toString(),
    );
    if (!mounted) return;
    _key.currentState?.reload();
    if (result?.isPaid == true) {
      await widget.c.reloadSchool();
      if (mounted) {
        showSnack(context, pick.students != null
            ? 'Payment received. Choose the students in the plan (Students → Students in the plan).'
            : 'Payment received. Your students can open the courses now.');
      }
    }
  }

  // ── Per-course: ECH records a term by hand ─────────────────────────────

  Future<void> _recordCourses(Map<String, dynamic> term) async {
    Map<String, dynamic> options;
    try {
      options = await _svc.termCourseOptions(_sid, '${term['id']}');
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
      return;
    }
    if (!mounted) return;
    final current = ((options['paidCourseIds'] as List?) ?? const []).map((e) => '$e').toSet();
    final pick = await CoursePickerScreen.open(context, title: 'Courses on ${term['label']}', data: options, mode: CoursePickMode.record, initial: current);
    if (pick == null || !mounted) return;

    final b = Map<String, dynamic>.from(term['billing'] as Map? ?? {});
    final reference = TextEditingController(text: '${b['reference'] ?? ''}');
    final notes = TextEditingController(text: '${b['notes'] ?? ''}');
    String status = (b['status'] as String?) == 'unpaid' || b['status'] == null ? 'paid' : b['status'] as String;
    String method = ['bank', 'mobile_money', 'cash', 'other'].contains(b['method']) ? b['method'] as String : 'bank';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
        title: T('Payment — ${term['label']}'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text([
                plural(pick.courseIds.length, trSchool(ctx, 'course')),
                if (pick.students != null) plural(pick.students, trSchool(ctx, 'student')),
                fmtMoney(status == 'waived' ? 0 : pick.total),
              ].join(' · '), style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              T('New courses use this school\'s prices; courses already on the term keep the price they were paid at.', style: TextStyle(fontSize: 12.5, color: AppTheme.getSecondaryTextColor(ctx))),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: status,
                decoration: const InputDecoration(labelText: 'Status'),
                items: const [
                  DropdownMenuItem(value: 'unpaid', child: T('Unpaid')),
                  DropdownMenuItem(value: 'pending', child: T('Pending confirmation')),
                  DropdownMenuItem(value: 'paid', child: T('Paid')),
                  DropdownMenuItem(value: 'waived', child: T('Free (waived)')),
                ],
                onChanged: (v) => set(() => status = v ?? 'paid'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: method,
                decoration: const InputDecoration(labelText: 'Method'),
                items: const [
                  DropdownMenuItem(value: 'bank', child: T('Bank transfer')),
                  DropdownMenuItem(value: 'mobile_money', child: T('Mobile money')),
                  DropdownMenuItem(value: 'cash', child: T('Cash')),
                  DropdownMenuItem(value: 'other', child: T('Other')),
                ],
                onChanged: (v) => method = v ?? 'other',
              ),
              const SizedBox(height: 12),
              TextField(controller: reference, decoration: const InputDecoration(labelText: 'Reference / receipt number')),
              const SizedBox(height: 12),
              TextField(controller: notes, decoration: const InputDecoration(labelText: 'Notes')),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const T('Save payment')),
        ],
      )),
    );
    if (ok != true) return;
    try {
      await _svc.updateTerm(_sid, '${term['id']}', {
        'billing': {'courseIds': pick.courseIds, if (pick.students != null) 'studentsPaid': pick.students, 'status': status, 'method': method, 'reference': reference.text.trim(), 'notes': notes.text.trim()},
      });
      await _reloadAll();
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  Future<void> _showTermCourses(Map<String, dynamic> term) async {
    final courses = _termCourses(term);
    final packs = _termPacks(term);
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
            Text('${term['label']} · ${plural(courses.length, trSchool(ctx, 'course'))}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            if (courses.isEmpty && packs.isEmpty) T('No course yet.', style: TextStyle(color: AppTheme.getSecondaryTextColor(ctx))),
            for (final p in packs)
              EntityTile(
                dense: true,
                leading: const Icon(Icons.inventory_2_outlined),
                title: '${p['title'] ?? 'Course pack'}',
                subtitle: '${trSchool(ctx, 'Course pack')} · ${fmtMoney(p['price'] as num?)} ${trSchool(ctx, 'per student')} · ${fmtDate(p['addedAt'])}',
                pills: [if (p['source'] == 'waived') const StatusPill('Free', tone: Tone.good) else if (p['source'] == 'manual') const StatusPill('Recorded by ECH')],
              ),
            for (final c in courses)
              EntityTile(
                dense: true,
                leading: const Icon(Icons.menu_book_outlined),
                title: '${c['title'] ?? 'Course'}',
                subtitle: '${fmtMoney(c['price'] as num?)} · ${fmtDate(c['addedAt'])}',
                pills: [if (c['source'] == 'waived') const StatusPill('Free', tone: Tone.good) else if (c['source'] == 'manual') const StatusPill('Recorded by ECH')],
              ),
          ]),
        ),
      ),
    );
  }

  // ── Per-student (legacy) ───────────────────────────────────────────────

  Future<void> _paymentDialog(Map<String, dynamic> term, num defaultPrice) async {
    final b = Map<String, dynamic>.from(term['billing'] as Map? ?? {});
    final students = TextEditingController(text: '${b['studentsPaid'] ?? 0}');
    final price = TextEditingController(text: '${(b['pricePerStudent'] ?? 0) == 0 ? defaultPrice : b['pricePerStudent']}');
    final reference = TextEditingController(text: '${b['reference'] ?? ''}');
    final notes = TextEditingController(text: '${b['notes'] ?? ''}');
    String status = (b['status'] as String?) ?? 'unpaid';
    String method = (b['method'] as String?)?.isNotEmpty == true ? b['method'] as String : 'bank';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final total = (int.tryParse(students.text) ?? 0) * (num.tryParse(price.text) ?? 0);
        return AlertDialog(
          title: T('Payment — ${term['label']}'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Expanded(child: TextField(controller: students, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Students paid for'), onChanged: (_) => set(() {}))),
                  const SizedBox(width: 12),
                  Expanded(child: TextField(controller: price, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Price per student'), onChanged: (_) => set(() {}))),
                ]),
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerLeft, child: T('Total: ${fmtMoney(total)}', style: const TextStyle(fontWeight: FontWeight.w600))),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: status,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: const [
                    DropdownMenuItem(value: 'unpaid', child: T('Unpaid')),
                    DropdownMenuItem(value: 'pending', child: T('Pending confirmation')),
                    DropdownMenuItem(value: 'paid', child: T('Paid')),
                    DropdownMenuItem(value: 'waived', child: T('Free (waived)')),
                  ],
                  onChanged: (v) => set(() => status = v ?? 'unpaid'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: ['bank', 'mobile_money', 'cash', 'other'].contains(method) ? method : 'other',
                  decoration: const InputDecoration(labelText: 'Method'),
                  items: const [
                    DropdownMenuItem(value: 'bank', child: T('Bank transfer')),
                    DropdownMenuItem(value: 'mobile_money', child: T('Mobile money')),
                    DropdownMenuItem(value: 'cash', child: T('Cash')),
                    DropdownMenuItem(value: 'other', child: T('Other')),
                  ],
                  onChanged: (v) => method = v ?? 'other',
                ),
                const SizedBox(height: 12),
                TextField(controller: reference, decoration: const InputDecoration(labelText: 'Reference / receipt number')),
                const SizedBox(height: 12),
                TextField(controller: notes, decoration: const InputDecoration(labelText: 'Notes')),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const T('Save payment')),
          ],
        );
      }),
    );
    if (ok != true) return;
    try {
      await _svc.updateTerm(_sid, '${term['id']}', {
        'billing': {
          'studentsPaid': int.tryParse(students.text.trim()) ?? 0,
          'pricePerStudent': num.tryParse(price.text.trim()) ?? 0,
          'status': status,
          'method': method,
          'reference': reference.text.trim(),
          'notes': notes.text.trim(),
        },
      });
      await _reloadAll();
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  /// The school admin pays for student places with mobile money or card (per-student terms).
  Future<void> _payOnline(Map<String, dynamic> term, num price) async {
    if (price <= 0) {
      showSnack(context, 'ECH has not set a price for your school yet. Please contact ECH.', error: true);
      return;
    }
    final b = Map<String, dynamic>.from(term['billing'] as Map? ?? {});
    final topUp = b['status'] == 'paid';
    final paidSeats = (b['studentsPaid'] as num?)?.toInt() ?? 0;
    final enrolled = (widget.c.school['studentCount'] as num?)?.toInt() ?? 0;
    final suggested = topUp ? (enrolled - paidSeats).clamp(1, 100000) : (enrolled < 1 ? 1 : enrolled);
    final students = TextEditingController(text: '$suggested');

    final n = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final count = int.tryParse(students.text.trim()) ?? 0;
        return AlertDialog(
          title: T(topUp ? 'Add students — ${term['label']}' : 'Pay for ${term['label']}'),
          content: SizedBox(
            width: 380,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              T(topUp
                  ? 'You already paid for $paidSeats students this term. You have $enrolled students registered.'
                  : 'You have $enrolled students registered. Pay for every student who will use ECH this term.'),
              const SizedBox(height: 12),
              TextField(
                controller: students,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: trSchool(ctx, topUp ? 'Extra students' : 'Number of students')),
                onChanged: (_) => set(() {}),
              ),
              const SizedBox(height: 12),
              Text('${fmtMoney(price)} × $count = ${fmtMoney(price * count)}', style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const T('Cancel')),
            FilledButton(onPressed: count >= 1 ? () => Navigator.pop(ctx, count) : null, child: const T('Continue to payment')),
          ],
        );
      }),
    );
    if (n == null || !mounted) return;

    final admin = widget.c.school['admin'];
    final result = await showCheckoutSheet(
      context,
      item: CheckoutItem.schoolTerm(termId: '${term['id']}', students: n, schoolId: _sid),
      title: '${term['label']}',
      subtitle: '${widget.c.school['name'] ?? 'School'} · $n students',
      amount: price * n,
      defaultPhone: (admin is Map ? admin['phone'] : null)?.toString() ?? widget.c.school['phone']?.toString(),
      defaultEmail: (admin is Map ? admin['email'] : null)?.toString() ?? widget.c.school['email']?.toString(),
    );
    if (!mounted) return;
    _key.currentState?.reload();
    if (result?.isPaid == true) {
      await widget.c.reloadSchool();
      if (mounted) showSnack(context, 'Payment received. ${term['label']} is paid.');
    }
  }

  // ── Trial (per-course) ─────────────────────────────────────────────────

  Future<void> _chooseTrial(Map<String, dynamic> d) async {
    final trial = Map<String, dynamic>.from(d['trial'] as Map? ?? {});
    final chosen = ((trial['courseIds'] as List?) ?? const []).map((e) => '$e').toSet();
    final limit = (trial['courseLimit'] as num?)?.toInt() ?? 2;
    final pick = await CoursePickerScreen.open(
      context,
      title: 'Free trial courses',
      data: d,
      mode: CoursePickMode.trial,
      limit: widget.c.superAdmin ? null : limit,
      initial: chosen,
      // A school admin cannot swap a trial course once chosen; ECH can.
      locked: widget.c.superAdmin ? const {} : chosen,
    );
    if (pick == null || !mounted) return;
    try {
      await _svc.setTrialCourses(_sid, pick.courseIds);
      await _reloadAll();
      if (mounted) showSnack(context, 'Trial courses saved. Your students can open them now.');
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  Widget _trialCard() {
    return AsyncBody<Map<String, dynamic>>(
      key: _trialKey,
      load: () => _svc.trial(_sid),
      builder: (context, d, reload) {
        final t = Map<String, dynamic>.from(d['trial'] as Map? ?? {});
        if (d['status'] != 'trial') return const SizedBox.shrink();
        final active = t['active'] == true;
        final ids = ((t['courseIds'] as List?) ?? const []).map((e) => '$e').toSet();
        final limit = (t['courseLimit'] as num?)?.toInt() ?? 0;
        final titles = SchoolService.list(d['courses']).where((c) => ids.contains(c['id'])).map((c) => '${c['title']}').toList();
        final canPick = widget.c.superAdmin || (active && ids.length < limit);
        if (limit == 0 && !widget.c.superAdmin) return const SizedBox.shrink();
        return SectionCard(
          icon: Icons.card_giftcard_outlined,
          tone: active ? Tone.good : Tone.bad,
          title: active ? 'Free trial' : 'Free trial ended',
          subtitle: active
              ? '${plural(limit, 'free course')} until ${fmtDate(t['endsAt'])}'
              : 'Pay for a term to keep using ECH courses.',
          trailing: canPick
              ? FilledButton.tonalIcon(
                  onPressed: () => _chooseTrial(d),
                  icon: const Icon(Icons.add),
                  label: T(ids.isEmpty ? 'Choose trial courses' : widget.c.superAdmin ? 'Change trial courses' : 'Add a trial course'),
                )
              : null,
          child: titles.isEmpty
              ? T(active ? 'Choose the courses your students will try for free.' : 'No trial course was chosen.', style: TextStyle(color: AppTheme.getSecondaryTextColor(context)))
              : Wrap(spacing: 6, runSpacing: 6, children: [for (final x in titles) StatusPill(x, tone: active ? Tone.good : Tone.neutral, icon: Icons.menu_book_outlined)]),
        );
      },
    );
  }

  // ── Super admin settings ───────────────────────────────────────────────

  Future<void> _settings() async {
    final s = widget.c.school;
    String model = '${s['billingModel'] ?? 'per_course'}';
    final coursePrice = TextEditingController(text: '${s['pricePerCoursePerTerm'] ?? 0}');
    final studentPrice = TextEditingController(text: '${s['pricePerStudentPerTerm'] ?? 0}');
    final grace = TextEditingController(text: '${s['graceDays'] ?? 21}');
    final trialStudents = TextEditingController(text: '${s['trialStudentLimit'] ?? 30}');
    final maxStudents = TextEditingController(text: '${s['maxStudents'] ?? 0}');
    final trial = Map<String, dynamic>.from(s['trial'] as Map? ?? {});
    final trialCourses = TextEditingController(text: '${trial['courseLimit'] ?? 2}');
    final trialDays = TextEditingController(text: '${trial['days'] ?? 30}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
        title: const T('Billing settings'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: model,
                decoration: const InputDecoration(labelText: 'How this school pays'),
                items: const [
                  DropdownMenuItem(value: 'per_course', child: T('Per course per term')),
                  DropdownMenuItem(value: 'per_student', child: T('Per student per term (old)')),
                ],
                onChanged: (v) => set(() => model = v ?? 'per_course'),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: T('Applies to new terms. Terms already created keep their way of paying.', style: TextStyle(fontSize: 12, color: AppTheme.getSecondaryTextColor(ctx))),
              ),
              const SizedBox(height: 12),
              if (model == 'per_course') ...[
                TextField(controller: coursePrice, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Price of one course per student per term (RWF)')),
                const SizedBox(height: 12),
                TextField(controller: maxStudents, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Most students (0 = no limit)')),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: TextField(controller: trialCourses, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Free trial courses'))),
                  const SizedBox(width: 12),
                  Expanded(child: TextField(controller: trialDays, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Trial days'))),
                ]),
              ] else ...[
                TextField(controller: studentPrice, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Price per student per term (RWF)')),
                const SizedBox(height: 12),
                TextField(controller: trialStudents, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Trial students (before any payment)')),
              ],
              const SizedBox(height: 12),
              TextField(controller: grace, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Grace days after a term ends')),
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const T('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const T('Save'))],
      )),
    );
    if (ok != true) return;
    try {
      await _svc.updateSchool(_sid, {
        'billingModel': model,
        'graceDays': int.tryParse(grace.text) ?? 21,
        if (model == 'per_course') ...{
          'pricePerCoursePerTerm': num.tryParse(coursePrice.text) ?? 0,
          'maxStudents': int.tryParse(maxStudents.text) ?? 0,
          'trial': {'courseLimit': int.tryParse(trialCourses.text) ?? 2, 'days': int.tryParse(trialDays.text) ?? 30},
        } else ...{
          'pricePerStudentPerTerm': num.tryParse(studentPrice.text) ?? 0,
          'trialStudentLimit': int.tryParse(trialStudents.text) ?? 30,
        },
      });
      await _reloadAll();
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    }
  }

  Future<void> _coursePrices() async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => SchoolCoursePricesScreen(c: widget.c)));
    if (changed == true) await _reloadAll();
  }

  // ── Page ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return AsyncBody<Map<String, dynamic>>(
      key: _key,
      load: () => _svc.terms(_sid),
      builder: (context, d, reload) {
        final terms = SchoolService.list(d['terms']);
        final sub = Map<String, dynamic>.from(d['subscription'] as Map? ?? {});
        final perCourse = d['billingModel'] == 'per_course';
        final studentPrice = (d['pricePerStudentPerTerm'] as num?) ?? 0;
        final coursePrice = (d['pricePerCoursePerTerm'] as num?) ?? 0;
        final muted = AppTheme.getSecondaryTextColor(context);
        final status = sub['status'] as String?;
        final limit = sub['studentLimit'] as num?;
        final studentCount = (widget.c.school['studentCount'] as num?)?.toInt() ?? 0;
        final due = _dueTerm(terms);
        final graceDays = widget.c.school['graceDays'] ?? 21;

        return SchoolPage(onRefresh: () async => _reloadAll(), children: [
          StatGrid(children: [
            StatTile(
              label: 'Subscription',
              value: trSchool(context, switch (status) { 'active' => 'Active', 'grace' => 'Grace', 'trial' => 'Trial', 'expired' => 'Expired', 'inactive' => 'Inactive', _ => '—' }),
              icon: Icons.verified_outlined,
              tone: switch (status) { 'active' => Tone.good, 'grace' => Tone.warn, 'trial' => Tone.info, _ => Tone.bad },
              caption: (sub['daysLeft'] ?? 0) > 0 ? '${sub['daysLeft']} ${trSchool(context, 'days left')}' : null,
            ),
            if (perCourse) ...[
              StatTile(label: 'Courses this term', value: '${sub['paidCourseCount'] ?? 0}', icon: Icons.menu_book_outlined),
              StatTile(
                label: '${d['currency'] ?? 'RWF'} per course / student / term',
                value: NumberFormat.decimalPattern().format(coursePrice),
                icon: Icons.payments_outlined,
                tone: Tone.neutral,
                caption: (d['customPriceCount'] ?? 0) > 0 ? plural(d['customPriceCount'] as num?, trSchool(context, 'special price')) : null,
              ),
              StatTile(label: 'Students', value: limit == null ? '$studentCount' : '$studentCount / $limit', icon: Icons.groups_outlined, tone: Tone.neutral, caption: limit == null ? trSchool(context, 'No limit') : null),
            ] else ...[
              StatTile(label: 'Paid student places', value: '${limit ?? 0}', icon: Icons.event_seat_outlined),
              StatTile(label: 'Price per student / term', value: fmtMoney(studentPrice), icon: Icons.payments_outlined, tone: Tone.neutral),
            ],
          ]),
          SectionCard(
            icon: Icons.info_outline,
            title: 'How billing works',
            trailing: widget.c.superAdmin
                ? Wrap(spacing: 4, children: [
                    if (perCourse) TextButton.icon(onPressed: _coursePrices, icon: const Icon(Icons.sell_outlined), label: const T('Course prices')),
                    TextButton.icon(onPressed: _settings, icon: const Icon(Icons.tune), label: const T('Settings')),
                  ])
                : null,
            child: Text(
              perCourse
                  ? '${trSchool(context, 'Your school chooses the ECH courses it wants for each term and how many students get them. Each course costs its price per student, so the total depends on the number of students. You then choose which students are in the plan; they get the chosen courses made for their class level, and your teachers get all of them. You can add courses or students during the term.')} '
                      '${trSchool(context, 'After a term ends, courses stay open for')} $graceDays ${trSchool(context, 'days (school holidays).')}'
                      '${widget.c.superAdmin ? '' : ' ${trSchool(context, 'Pay with MTN MoMo, Airtel Money or card: courses open as soon as the payment arrives.')}'}'
                  : '${trSchool(context, 'Your school pays ECH per student for each term. While a paid term is running, your students get the ECH courses meant for their class for free, and you can register up to the number of students paid for.')} '
                      '${trSchool(context, 'After a term ends, courses stay open for')} $graceDays ${trSchool(context, 'days (school holidays).')}'
                      '${widget.c.superAdmin ? '' : ' ${trSchool(context, 'Pay for a term here with MTN MoMo, Airtel Money or card: it is unlocked as soon as the payment arrives.')}'}',
              style: TextStyle(color: muted, height: 1.45),
            ),
          ),
          if (perCourse && status == 'trial') _trialCard(),
          if (perCourse && coursePrice <= 0 && (d['customPriceCount'] ?? 0) == 0)
            InfoBanner(
              tone: Tone.warn,
              icon: Icons.sell_outlined,
              text: widget.c.superAdmin
                  ? 'Set the price of one course for this school (Settings) so it can pay online.'
                  : 'ECH has not set the price per course for your school yet. Please contact ECH.',
            ),
          if (!widget.c.superAdmin && due != null)
            Builder(builder: (context) {
              final paid = (due['billing'] as Map?)?['status'] == 'paid';
              if (_perCourse(due)) {
                final has = _termCourses(due).isNotEmpty || _termPacks(due).isNotEmpty;
                return FilledButton.icon(
                  onPressed: () => _payCourses(due),
                  icon: Icon(has ? Icons.playlist_add : Icons.shopping_cart_checkout),
                  label: T(has ? 'Add courses or students — ${due['label']}' : 'Choose courses for ${due['label']}'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                );
              }
              return FilledButton.icon(
                onPressed: () => _payOnline(due, studentPrice),
                icon: Icon(paid ? Icons.group_add_outlined : Icons.payments_outlined),
                label: T(paid ? 'Pay for more students — ${due['label']}' : 'Pay for ${due['label']}'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              );
            }),
          SectionCard(
            icon: Icons.event_note_outlined,
            title: 'Terms',
            trailing: FilledButton.tonalIcon(onPressed: () => _termDialog(), icon: const Icon(Icons.add), label: const T('Add term')),
            child: terms.isEmpty
                ? T('Add your school terms (e.g. 2026 Term 1, 2 and 3 with their dates). They are used for billing, homework and lesson reports.', style: TextStyle(color: muted))
                : Column(children: [
                    for (var i = 0; i < terms.length; i++) ...[if (i > 0) const RowDivider(), _termTile(terms[i], studentPrice)],
                  ]),
          ),
        ]);
      },
    );
  }

  /// The term to offer payment for: the current one, else the next unpaid one.
  Map<String, dynamic>? _dueTerm(List<Map<String, dynamic>> terms) {
    final now = DateTime.now();
    final payable = terms.where(_payable).toList()
      ..sort((a, b) => (parseDate(a['startDate']) ?? now).compareTo(parseDate(b['startDate']) ?? now));
    for (final t in payable) {
      final s = parseDate(t['startDate']);
      if (s != null && !s.isAfter(now)) return t; // running now
    }
    for (final t in payable) {
      if ((t['billing'] as Map?)?['status'] != 'paid') return t;
    }
    return null;
  }

  Widget _termTile(Map<String, dynamic> t, num studentPrice) {
    final b = Map<String, dynamic>.from(t['billing'] as Map? ?? {});
    final st = b['status'] as String? ?? 'unpaid';
    final now = DateTime.now();
    final s = parseDate(t['startDate']);
    final e = parseDate(t['endDate']);
    final current = s != null && e != null && !now.isBefore(s) && !now.isAfter(e);
    final c = current ? AppTheme.primary : AppTheme.getSecondaryTextColor(context);
    final perCourse = _perCourse(t);
    final courses = _termCourses(t);
    final packs = _termPacks(t);
    final what = perCourse
        ? (courses.isNotEmpty || packs.isNotEmpty
            ? ' · ${[if (packs.isNotEmpty) plural(packs.length, trSchool(context, 'pack')), if (courses.isNotEmpty) plural(courses.length, trSchool(context, 'course'))].join(' + ')} · ${fmtMoney(b['amount'] as num?)}'
            : '')
        : ((b['studentsPaid'] ?? 0) > 0 ? ' · ${b['studentsPaid']} ${trSchool(context, 'students')} · ${fmtMoney(b['amount'] as num?)}' : '');
    return EntityTile(
      onTap: perCourse && (courses.isNotEmpty || packs.isNotEmpty) ? () => _showTermCourses(t) : null,
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
        child: Icon(current ? Icons.play_circle_outline : Icons.event_outlined, color: c, size: 21),
      ),
      title: '${t['label']}',
      subtitle: '${fmtDate(t['startDate'])} – ${fmtDate(t['endDate'])}$what'
          '${b['reference'] != null && '${b['reference']}'.isNotEmpty ? ' · ref ${b['reference']}' : ''}',
      pills: [
        StatusPill(switch (st) { 'paid' => 'Paid', 'waived' => 'Free', 'pending' => 'Pending', _ => 'Unpaid' }, tone: switch (st) { 'paid' || 'waived' => Tone.good, 'pending' => Tone.warn, _ => Tone.bad }),
        if (current) const StatusPill('Current', tone: Tone.info),
        if (!perCourse) const StatusPill('Per student'),
      ],
      trailing: PopupMenuButton<String>(
        onSelected: (v) async {
          if (v == 'pay') perCourse ? _recordCourses(t) : _paymentDialog(t, studentPrice);
          if (v == 'online') perCourse ? _payCourses(t) : _payOnline(t, studentPrice);
          if (v == 'courses') _showTermCourses(t);
          if (v == 'dates') _termDialog(term: t);
          if (v == 'delete') {
            if (!await confirm(context, title: 'Remove ${t['label']}?', message: 'This removes the term dates.', confirmLabel: 'Remove', destructive: true)) return;
            try {
              await _svc.deleteTerm(_sid, '${t['id']}');
              _key.currentState?.reload();
            } catch (e) {
              if (mounted) showSnack(context, e.toString(), error: true);
            }
          }
        },
        itemBuilder: (_) => [
          if (widget.c.superAdmin) const PopupMenuItem(value: 'pay', child: T('Record payment')),
          if (!widget.c.superAdmin && _payable(t))
            PopupMenuItem(
              value: 'online',
              child: T(perCourse
                  ? (courses.isNotEmpty || packs.isNotEmpty ? 'Add courses or students' : 'Choose courses and pay')
                  : (t['billing'] as Map?)?['status'] == 'paid' ? 'Pay for more students' : 'Pay online'),
            ),
          if (perCourse && (courses.isNotEmpty || packs.isNotEmpty)) const PopupMenuItem(value: 'courses', child: T('See courses')),
          const PopupMenuItem(value: 'dates', child: T('Change dates')),
          const PopupMenuItem(value: 'delete', child: T('Remove term')),
        ],
      ),
    );
  }
}

/// Super admin: special per-course prices for one school (else the school's price per course).
class SchoolCoursePricesScreen extends StatefulWidget {
  const SchoolCoursePricesScreen({super.key, required this.c});
  final SchoolCtx c;

  @override
  State<SchoolCoursePricesScreen> createState() => _SchoolCoursePricesScreenState();
}

class _SchoolCoursePricesScreenState extends State<SchoolCoursePricesScreen> {
  final _controllers = <String, TextEditingController>{};
  final _search = TextEditingController();
  List<Map<String, dynamic>> _courses = [];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  num get _default => (widget.c.school['pricePerCoursePerTerm'] as num?) ?? 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await widget.c.svc.trial(widget.c.schoolId);
      final custom = {
        for (final p in SchoolService.list(widget.c.school['coursePrices'])) '${p['courseId']}': p['price'],
      };
      setState(() {
        _courses = SchoolService.list(d['courses']);
        for (final c in _courses) {
          final id = '${c['id']}';
          _controllers[id] = TextEditingController(text: custom[id] == null ? '' : '${custom[id]}');
        }
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final list = <Map<String, dynamic>>[];
      _controllers.forEach((id, c) {
        final v = num.tryParse(c.text.trim());
        if (c.text.trim().isNotEmpty && v != null && v >= 0) list.add({'courseId': id, 'price': v});
      });
      await widget.c.svc.updateSchool(widget.c.schoolId, {'coursePrices': list});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showSnack(context, e.toString(), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final visible = _courses.where((c) => q.isEmpty || '${c['title']} ${c['subject']}'.toLowerCase().contains(q)).toList();
    return Scaffold(
      backgroundColor: AppTheme.getBackgroundColor(context),
      appBar: AppBar(title: const T('Course prices')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            onPressed: _saving || _loading ? null : _save,
            icon: const Icon(Icons.check),
            label: const T('Save prices'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? ErrorRetry(message: _error!, onRetry: () { setState(() { _loading = true; _error = null; }); _load(); })
              : SchoolPage(maxWidth: 760, children: [
                  InfoBanner(
                    text: '${trSchool(context, 'Every course costs')} ${fmtMoney(_default)} ${trSchool(context, 'per term for')} ${widget.c.school['name']}. '
                        '${trSchool(context, 'Type a price only for the courses that cost something different for this school. Leave empty to use the normal price.')}',
                  ),
                  TextField(controller: _search, decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search courses'), onChanged: (_) => setState(() {})),
                  SectionCard(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Column(children: [
                      for (var i = 0; i < visible.length; i++) ...[
                        if (i > 0) const RowDivider(),
                        EntityTile(
                          leading: CourseThumb(url: visible[i]['thumbnail'] as String?, size: 44),
                          title: '${visible[i]['title']}',
                          subtitle: ((visible[i]['levels'] as List?) ?? const []).join(', '),
                          trailing: SizedBox(
                            width: 120,
                            child: TextField(
                              controller: _controllers['${visible[i]['id']}'],
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.end,
                              decoration: InputDecoration(isDense: true, hintText: fmtMoney(_default), suffixText: 'RWF'),
                            ),
                          ),
                        ),
                      ],
                    ]),
                  ),
                ]),
    );
  }
}
