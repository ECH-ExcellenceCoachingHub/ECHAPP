import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/app_theme.dart';
import '../../../models/category.dart' as models;
import '../../../models/course.dart';
import '../../../models/course_bundle.dart';
import '../../../models/user.dart';
import '../../../services/api/course_service.dart';
import '../../../utils/learning_path.dart';
import '../../../utils/responsive_utils.dart';
import '../../../widgets/course/learning_plan_chooser.dart';
import '../../../widgets/network_image_widget.dart';
import '../../providers/auth_provider.dart';
import '../../providers/course_provider.dart';
import '../../providers/enrollment_provider.dart';
import 'course_bundles.dart' show courseBundlesProvider;
import 'courses_screen.dart';

/// /courses: a private learner with a path sees only that path; anyone else,
/// or a search/category opened from elsewhere, gets the full catalogue.
class CoursesEntry extends ConsumerWidget {
  const CoursesEntry({super.key, this.categoryId, this.categoryName, this.searchQuery, this.all = false});
  final String? categoryId;
  final String? categoryName;
  final String? searchQuery;
  /// The full catalogue, asked for on purpose ("See results from other areas").
  final bool all;

  static bool hasPath(User? u) =>
      u != null && u.role == 'student' && !u.isSchoolStudent && (u.isSchoolTrack || u.isSkillsTrack);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider.select((s) => s.user));
    if (!all && categoryId == null && hasPath(user)) {
      return PathCoursesScreen(
        key: ValueKey('${user!.learningTrack}-${user.classLevel}-${(user.interests ?? const []).join(',')}-$searchQuery'),
        initialSearch: searchQuery,
      );
    }
    return CoursesScreen(categoryId: categoryId, categoryName: categoryName, searchQuery: searchQuery);
  }
}

/// The courses of the learner's path only, in three plain sections:
/// Continue learning · Start free · All subjects. One pack banner, no carousel.
class PathCoursesScreen extends ConsumerStatefulWidget {
  const PathCoursesScreen({super.key, this.initialSearch});
  /// A search typed on the dashboard.
  final String? initialSearch;

  @override
  ConsumerState<PathCoursesScreen> createState() => _PathCoursesScreenState();
}

class _PathCoursesScreenState extends ConsumerState<PathCoursesScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  Future<List<Course>>? _future;
  /// Skills: null = the learner's topics, '' = every Skills course, else one category id.
  String? _topic;

  User get _user => ref.read(authProvider).user!;
  bool get _school => _user.isSchoolTrack;

  @override
  void initState() {
    super.initState();
    _search.text = widget.initialSearch?.trim() ?? '';
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _load() {
    final q = _search.text.trim();
    setState(() {
      _future = _school
          ? CourseService().getPathCourses(classLevel: _user.classLevel, search: q)
          : CourseService().getPathCourses(skills: true, search: q);
    });
  }

  Future<void> _refresh() async {
    ref.invalidate(enrolledCoursesProvider);
    ref.invalidate(courseBundlesProvider);
    _load();
    await _future;
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;
    if (user == null) return const SizedBox.shrink();
    final pad = ResponsiveBreakpoints.getPadding(context);
    final maxW = ResponsiveBreakpoints.isDesktop(context) ? 1100.0 : double.infinity;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxW),
            child: RefreshIndicator(
              color: AppTheme.primaryGreen,
              onRefresh: _refresh,
              child: FutureBuilder<List<Course>>(
                future: _future,
                builder: (context, snap) {
                  return CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(pad.left, 12, pad.right, 0),
                        sliver: SliverList(
                          delegate: SliverChildListDelegate([
                            _header(user),
                            const SizedBox(height: 12),
                            _searchField(user),
                            const SizedBox(height: 12),
                            if (_school && _search.text.trim().isEmpty) ...[
                              _PackBanner(level: user.classLevel!),
                              const SizedBox(height: 10),
                              _LabCard(level: user.classLevel!),
                            ],
                            if (!_school) _topicChips(user),
                          ]),
                        ),
                      ),
                      ..._body(snap, user, pad),
                      const SliverToBoxAdapter(child: SizedBox(height: 40)),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Header ────────────────────────────────────────────────────────────────

  Widget _header(User user) {
    final text = AppTheme.getTextColor(context);
    final muted = AppTheme.getSecondaryTextColor(context);
    final level = user.classLevel;
    final title = _school ? '$level courses' : 'Skills & Careers';
    final subtitle = _school
        ? '${LearningPath.isPrimary(level!) ? 'Primary' : 'Secondary'} · ${LearningPath.bandName(level)}'
        : 'Languages, tech, business and careers';
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: text, letterSpacing: -0.4)),
          const SizedBox(height: 2),
          Text(subtitle, style: TextStyle(fontSize: 13, color: muted)),
        ]),
      ),
      Tooltip(
        message: 'Change my learning path',
        child: ActionChip(
          key: const Key('change-path'),
          avatar: Icon(_school ? Icons.school_outlined : Icons.work_outline, size: 18, color: AppTheme.primaryGreen),
          label: Text(_school ? '$level ▾' : 'Change ▾', style: const TextStyle(fontWeight: FontWeight.w700)),
          shape: StadiumBorder(side: BorderSide(color: AppTheme.primaryGreen.withValues(alpha: 0.5))),
          backgroundColor: AppTheme.primaryGreen.withValues(alpha: 0.08),
          onPressed: () => context.push('/learning-path', extra: {'isEditMode': true}),
        ),
      ),
    ]);
  }

  Widget _searchField(User user) {
    final hint = _school ? 'Search ${user.classLevel} courses' : 'Search Skills & Careers';
    return TextField(
      controller: _search,
      onChanged: _onSearch,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _load(),
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  _search.clear();
                  _load();
                },
              ),
        filled: true,
        fillColor: AppTheme.getCardColor(context),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: AppTheme.getBorderColor(context))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: AppTheme.getBorderColor(context))),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppTheme.primaryGreen, width: 1.5)),
      ),
    );
  }

  // ── Skills topics ─────────────────────────────────────────────────────────

  /// The learner's topics as categories (matched by name).
  List<models.Category> _myTopics(User user) {
    final cats = ref.watch(backendCategoriesProvider).valueOrNull ?? const <models.Category>[];
    final names = {for (final n in user.interests ?? const <String>[]) n.toLowerCase().trim()};
    return cats.where((c) => names.contains(c.name.toLowerCase().trim())).toList();
  }

  Widget _topicChips(User user) {
    final topics = _myTopics(user);
    if (topics.isEmpty) return const SizedBox.shrink();
    Widget chip(String label, String? value) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            label: Text(label),
            selected: _topic == value,
            onSelected: (_) => setState(() => _topic = value),
            selectedColor: AppTheme.primaryGreen.withValues(alpha: 0.18),
            labelStyle: TextStyle(fontWeight: _topic == value ? FontWeight.w700 : FontWeight.w500),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          chip('My topics', null),
          for (final t in topics) chip(t.name.replaceAll(RegExp(r'\s+and\s+', caseSensitive: false), ' & '), t.id),
          chip('All Skills courses', ''),
        ]),
      ),
    );
  }

  List<Course> _applyTopic(List<Course> all, User user) {
    if (_school || _topic == '') return all;
    if (_topic != null) return all.where((c) => c.categoryId == _topic).toList();
    final ids = _myTopics(user).map((c) => c.id).toSet();
    if (ids.isEmpty) return all;
    final mine = all.where((c) => ids.contains(c.categoryId)).toList();
    return mine.isEmpty ? all : mine;
  }

  // ── Sections ──────────────────────────────────────────────────────────────

  List<Widget> _body(AsyncSnapshot<List<Course>> snap, User user, EdgeInsets pad) {
    Widget box(Widget w) => SliverPadding(padding: EdgeInsets.fromLTRB(pad.left, 8, pad.right, 0), sliver: SliverToBoxAdapter(child: w));
    if (snap.connectionState != ConnectionState.done) {
      return [box(const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator(color: AppTheme.primaryGreen))))];
    }
    if (snap.hasError) {
      return [
        box(_message(Icons.wifi_off_rounded, 'Could not load the courses', 'Check your internet and try again.', action: ('Try again', _load))),
      ];
    }
    final courses = _applyTopic(snap.data ?? const [], user);
    final q = _search.text.trim();
    final enrolledIds = {for (final c in ref.watch(enrolledCoursesProvider).valueOrNull ?? const <Course>[]) c.id};

    if (courses.isEmpty) {
      return [
        box(q.isNotEmpty
            ? _message(Icons.search_off_rounded, 'Nothing found for “$q”', _school ? 'Try another word, or search every course.' : 'Try another word.',
                action: ('Search all courses', () => context.push('/courses', extra: {'searchQuery': q, 'all': true})))
            : _message(Icons.hourglass_empty_rounded, _school ? 'No ${user.classLevel} courses yet' : 'No courses here yet', 'We are adding more soon.',
                action: ('Change my learning path', () => context.push('/learning-path', extra: {'isEditMode': true})))),
      ];
    }

    final sections = <(String, List<Course>)>[];
    if (q.isNotEmpty) {
      sections.add(('Results', courses));
    } else {
      final going = courses.where((c) => enrolledIds.contains(c.id)).toList();
      final free = courses.where((c) => !enrolledIds.contains(c.id) && courseIsFree(c)).toList();
      final rest = courses.where((c) => !enrolledIds.contains(c.id) && !courseIsFree(c)).toList();
      if (going.isNotEmpty) sections.add(('Continue learning', going));
      if (free.isNotEmpty) sections.add(('Start free', free));
      if (rest.isNotEmpty) sections.add((_school ? (going.isEmpty && free.isEmpty ? '${user.classLevel} subjects' : 'All ${user.classLevel} subjects') : 'Courses', rest));
    }

    final out = <Widget>[];
    for (final (title, list) in sections) {
      out.add(SliverPadding(
        padding: EdgeInsets.fromLTRB(pad.left, 18, pad.right, 8),
        sliver: SliverToBoxAdapter(child: _sectionTitle(title, list.length)),
      ));
      out.add(SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: pad.left),
        sliver: _grid(list, enrolledIds),
      ));
    }
    if (q.isNotEmpty) {
      out.add(box(Center(
        child: TextButton.icon(
          onPressed: () => context.push('/courses', extra: {'searchQuery': q, 'all': true}),
          icon: const Icon(Icons.travel_explore_rounded),
          label: Text('See results from other areas for “$q”'),
        ),
      )));
    }
    return out;
  }

  Widget _sectionTitle(String title, int count) => Row(children: [
        Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppTheme.getTextColor(context))),
        const SizedBox(width: 8),
        Text('$count', style: TextStyle(fontSize: 13, color: AppTheme.getSecondaryTextColor(context), fontWeight: FontWeight.w600)),
      ]);

  Widget _grid(List<Course> list, Set<String> enrolledIds) {
    final width = MediaQuery.sizeOf(context).width;
    if (width < 600) {
      return SliverList.separated(
        itemCount: list.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) => _CourseTile(course: list[i], enrolled: enrolledIds.contains(list[i].id)),
      );
    }
    final cols = width >= 1200 ? 4 : (width >= 900 ? 3 : 2);
    return SliverGrid(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 14, crossAxisSpacing: 14, childAspectRatio: 0.92),
      delegate: SliverChildBuilderDelegate(
        (_, i) => _CourseCard(course: list[i], enrolled: enrolledIds.contains(list[i].id)),
        childCount: list.length,
      ),
    );
  }

  Widget _message(IconData icon, String title, String text, {(String, VoidCallback)? action}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
        child: Column(children: [
          Icon(icon, size: 48, color: AppTheme.getSecondaryTextColor(context)),
          const SizedBox(height: 12),
          Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppTheme.getTextColor(context))),
          const SizedBox(height: 4),
          Text(text, textAlign: TextAlign.center, style: TextStyle(color: AppTheme.getSecondaryTextColor(context))),
          if (action != null) ...[
            const SizedBox(height: 14),
            OutlinedButton(onPressed: action.$2, child: Text(action.$1)),
          ],
        ]),
      );
}

/// The one pack banner, told from the learner's class: "Unlock all P6 courses
/// + Virtual Lab · from RWF 2,500 / month", or the pack the learner has.
class _PackBanner extends ConsumerWidget {
  const _PackBanner({required this.level});
  final String level;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final packs = ref.watch(courseBundlesProvider(null)).valueOrNull ?? const <CourseBundle>[];
    final pack = LearningPath.packFor(packs, level);
    if (pack == null) return const SizedBox.shrink();
    final pass = pack.myPass;
    final text = AppTheme.getTextColor(context);
    final muted = AppTheme.getSecondaryTextColor(context);
    final headline = PackWording.headline(context, pack, level);

    if (pass != null && pass.active) {
      return Container(
        key: const Key('pack-active'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: AppTheme.primaryGreen.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Icon(Icons.verified_rounded, color: AppTheme.primaryGreen),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                pass.endsAt == null
                    ? tr(context, 'Your pack is active: $headline', 'Ipaki yawe irakora: amasomo yose ya ${PackWording.focus(pack, level)}')
                    : tr(context, 'Your pack is active until ${shortDate(pass.endsAt!)}', 'Ipaki yawe irakora kugeza ${shortDate(pass.endsAt!)}'),
                style: TextStyle(fontWeight: FontWeight.w700, color: text),
              ),
              const SizedBox(height: 2),
              Text('${PackWording.countLine(context, pack, level)} + Virtual Lab', style: TextStyle(fontSize: 12.5, color: muted)),
            ]),
          ),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 44)),
            onPressed: () => _open(context, ref, pack),
            child: Text(tr(context, 'Extend', 'Ongera igihe')),
          ),
        ]),
      );
    }

    final cheapest = (pack.activePlans..sort((a, b) => a.price.compareTo(b.price))).first;
    final per = cheapest.durationValue == 1 && cheapest.durationUnit == 'months' ? ' ${tr(context, '/ month', 'ku kwezi')}' : ' · ${planPeriodText(context, cheapest)}';
    return Material(
      key: const Key('pack-banner'),
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(context, ref, pack),
        child: Ink(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [AppTheme.primaryGreen.withValues(alpha: 0.16), AppTheme.primaryGreen.withValues(alpha: 0.05)]),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppTheme.primaryGreen.withValues(alpha: 0.4)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.star_rounded, color: Color(0xFFF59E0B), size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(PackWording.focus(pack, level) == null ? tr(context, 'Unlock $headline', 'Fungura $headline') : tr(context, 'Unlock all ${PackWording.focus(pack, level)} courses', 'Fungura amasomo yose ya ${PackWording.focus(pack, level)}'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: text)),
                  const SizedBox(height: 2),
                  Text(PackWording.countLine(context, pack, level), style: TextStyle(color: muted, fontSize: 12.5)),
                  const SizedBox(height: 2),
                  Text('${tr(context, 'From', 'Guhera kuri')} ${rwf(cheapest.price)}$per', style: TextStyle(color: text, fontSize: 13, fontWeight: FontWeight.w700)),
                ]),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('pack-see-plans'),
                style: FilledButton.styleFrom(backgroundColor: AppTheme.primaryGreen, minimumSize: const Size(48, 44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                onPressed: () => _open(context, ref, pack),
                child: Text(tr(context, 'See plans', 'Reba ibiciro')),
              ),
            ]),
            const SizedBox(height: 10),
            const PackIncludes(dense: true),
          ]),
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context, WidgetRef ref, CourseBundle pack) async {
    final r = await chooseAndPayPlan(context, ref, pack: pack, level: level);
    ref.invalidate(courseBundlesProvider);
    if (r?.paid == true) {
      ref.invalidate(enrolledCoursesProvider);
      if (context.mounted) showPaidSnack(context, pack: r!.pack);
    }
  }
}

/// After a payment: what opened, with a shortcut to the Virtual Lab when a pack was bought.
void showPaidSnack(BuildContext context, {required bool pack}) {
  final router = GoRouter.of(context);
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    backgroundColor: Colors.green,
    duration: const Duration(seconds: 6),
    content: Text(pack
        ? tr(context, 'Payment received. All the pack courses and the Virtual Lab are open.', 'Ubwishyu bwakiriwe. Amasomo yose y\'ipaki na Virtual Lab birafunguye.')
        : tr(context, 'Payment received. Your course is open.', 'Ubwishyu bwakiriwe. Isomo ryawe rirafunguye.')),
    action: pack ? SnackBarAction(label: 'Virtual Lab', textColor: Colors.white, onPressed: () => router.push('/labs')) : null,
  ));
}

/// The way into the Virtual Lab from the courses page, so learners who paid find it.
class _LabCard extends ConsumerWidget {
  const _LabCard({required this.level});
  final String level;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final packs = ref.watch(courseBundlesProvider(null)).valueOrNull ?? const <CourseBundle>[];
    final pass = LearningPath.packFor(packs, level)?.myPass;
    final paid = (pass != null && pass.active) || (ref.watch(enrolledCoursesProvider).valueOrNull ?? const <Course>[]).any((c) => !courseIsFree(c));
    const purple = Color(0xFF7C3AED);
    final text = AppTheme.getTextColor(context);
    return Material(
      key: const Key('lab-card'),
      color: purple.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.push('/labs'),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: purple.withValues(alpha: 0.35))),
          child: Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: purple.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.science_rounded, color: purple),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Virtual Lab', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: text)),
                const SizedBox(height: 2),
                Text(
                  paid
                      ? tr(context, 'Included in your plan: do science experiments in 3D', 'Iri mu byo wishyuye: kora igerageza rya siyansi muri 3D')
                      : tr(context, 'Science experiments in 3D · included in the pack', 'Igerageza rya siyansi muri 3D · riri mu ipaki'),
                  style: TextStyle(fontSize: 12.5, color: AppTheme.getSecondaryTextColor(context)),
                ),
              ]),
            ),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: purple, minimumSize: const Size(48, 44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
              onPressed: () => context.push('/labs'),
              child: Text(tr(context, 'Open', 'Fungura')),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The one label a course card shows: Enrolled · Free · price.
Widget _statusLabel(BuildContext context, Course c, bool enrolled) {
  final (String text, Color color) = enrolled
      ? ('Enrolled', const Color(0xFF2563EB))
      : courseIsFree(c)
          ? ('Free', AppTheme.primaryGreen)
          : (coursePriceLabel(c), const Color(0xFFEA580C));
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
    child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
  );
}

Widget _thumb(Course c, {double? width, double? height, BorderRadius? radius}) {
  final fallback = Container(
    width: width,
    height: height,
    decoration: BoxDecoration(color: AppTheme.primaryGreen.withValues(alpha: 0.12), borderRadius: radius),
    child: const Icon(Icons.menu_book_rounded, color: AppTheme.primaryGreen),
  );
  final url = c.thumbnail;
  if (url == null || url.isEmpty) return fallback;
  return NetworkImageWidget(imageUrl: url, width: width, height: height, borderRadius: radius, fit: BoxFit.cover, errorWidget: fallback, placeholder: fallback);
}

String _subtitle(Course c) {
  final parts = <String>[
    if (c.classLevels.isNotEmpty) c.classLevels.join(', '),
    if ((c.instructorName ?? '').isNotEmpty) c.instructorName!,
  ];
  return parts.join(' · ');
}

class _CourseTile extends StatelessWidget {
  const _CourseTile({required this.course, required this.enrolled});
  final Course course;
  final bool enrolled;

  @override
  Widget build(BuildContext context) {
    final sub = _subtitle(course);
    return Material(
      color: AppTheme.getCardColor(context),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.push('/course/${course.id}'),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.getBorderColor(context))),
          child: Row(children: [
            _thumb(course, width: 92, height: 70, radius: BorderRadius.circular(12)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(course.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppTheme.getTextColor(context))),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AppTheme.getSecondaryTextColor(context))),
                ],
                const SizedBox(height: 6),
                _statusLabel(context, course, enrolled),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: AppTheme.getSecondaryTextColor(context)),
          ]),
        ),
      ),
    );
  }
}

class _CourseCard extends StatelessWidget {
  const _CourseCard({required this.course, required this.enrolled});
  final Course course;
  final bool enrolled;

  @override
  Widget build(BuildContext context) {
    final sub = _subtitle(course);
    return Material(
      color: AppTheme.getCardColor(context),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/course/${course.id}'),
        child: Container(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: AppTheme.getBorderColor(context))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 5, child: _thumb(course)),
            Expanded(
              flex: 4,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(course.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppTheme.getTextColor(context))),
                  if (sub.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AppTheme.getSecondaryTextColor(context))),
                  ],
                  const Spacer(),
                  _statusLabel(context, course, enrolled),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
