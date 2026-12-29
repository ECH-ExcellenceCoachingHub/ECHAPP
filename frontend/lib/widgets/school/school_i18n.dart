import 'package:flutter/widgets.dart';

/// Kinyarwanda for the school module (students, parents, teachers, school admins).
///
/// Use [T] instead of `Text` for fixed strings, or `trSchool(context, '...')`
/// for strings passed as properties. Text in the dictionary is translated when
/// the app language is Kinyarwanda; anything else stays in English.
/// Patterns with {placeholders} cover sentences with names/numbers; captured
/// parts are translated too ("Due {x}" + "today" → "Igihe ntarengwa: uyu munsi").
///
/// Translations should be reviewed by a native speaker before wide release.

/// Tests only: render the school screens in Kinyarwanda without a locale setup.
bool debugForceKinyarwanda = false;

bool isKinyarwanda(BuildContext context) {
  if (debugForceKinyarwanda) return true;
  try {
    return Localizations.localeOf(context).languageCode == 'rw';
  } catch (_) {
    return false;
  }
}

String trSchool(BuildContext context, String en) => isKinyarwanda(context) ? _rw(en) : en;

/// A `Text` that translates its string into Kinyarwanda when the app is in Kinyarwanda.
class T extends StatelessWidget {
  const T(this.text, {super.key, this.style, this.textAlign, this.maxLines, this.overflow, this.softWrap});
  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;

  @override
  Widget build(BuildContext context) => Text(trSchool(context, text), style: style, textAlign: textAlign, maxLines: maxLines, overflow: overflow, softWrap: softWrap);
}

String _rw(String en, [int depth = 0]) {
  final s = en.trim();
  if (s.isEmpty) return en;
  final exact = _exact[s];
  if (exact != null) return exact;
  if (depth > 2) return en;
  for (final p in _compiled) {
    final m = p.regex.firstMatch(s);
    if (m == null) continue;
    var out = p.rw;
    for (var i = 0; i < p.names.length; i++) {
      out = out.replaceAll('{${p.names[i]}}', _rw(m.group(i + 1) ?? '', depth + 1));
    }
    return out;
  }
  return en;
}

class _Pattern {
  _Pattern(this.regex, this.names, this.rw);
  final RegExp regex;
  final List<String> names;
  final String rw;
}

final List<_Pattern> _compiled = [
  for (final e in _patterns.entries) _compile(e.key, e.value),
];

_Pattern _compile(String en, String rw) {
  final names = <String>[];
  final buf = StringBuffer('^');
  final re = RegExp(r'\{(\w+)\}');
  var last = 0;
  for (final m in re.allMatches(en)) {
    buf.write(RegExp.escape(en.substring(last, m.start)));
    // {n} is a number; other placeholders are short single pieces (a name, a
    // date) — never a whole sentence joined with " · " or line breaks, so a
    // pattern like "{n} days ago" cannot swallow "Jean · 4 lessons, last 2 days ago".
    buf.write(m.group(1) == 'n' ? r'(\d+)' : r'([^·|\n]{1,40}?)');
    names.add(m.group(1)!);
    last = m.end;
  }
  buf.write(RegExp.escape(en.substring(last)));
  buf.write(r'$');
  return _Pattern(RegExp(buf.toString()), names, rw);
}

const Map<String, String> _patterns = {
  'Hello, {name}': 'Muraho, {name}',
  'Good morning, {name}': 'Mwaramutse, {name}',
  'Good afternoon, {name}': 'Mwiriwe, {name}',
  'Good evening, {name}': 'Mwiriwe, {name}',
  'Due {x}': 'Igihe ntarengwa: {x}',
  'Due {x} ({y})': 'Igihe ntarengwa: {x} ({y})',
  'in {n} days': 'mu minsi {n}',
  '{n} days ago': 'hashize iminsi {n}',
  '{n} students': 'abanyeshuri {n}',
  '{n} student': 'umunyeshuri {n}',
  '{n} to do': '{n} byo gukora',
  '{n} overdue': '{n} byarengeje igihe',
  '{n} missed': '{n} bitakozwe',
  '{n} handed in': '{n} byoherejwe',
  '{n} new messages': 'ubutumwa bushya {n}',
  '{n} new message': 'ubutumwa bushya {n}',
  'Average {n}': 'Impuzandengo {n}',
  'Your mark: {x}': 'Amanota yawe: {x}',
  'You handed in {x}': 'Wohereje {x}',
  'Taught {x}': 'Ryigishijwe {x}',
  'Class teacher: {x}': 'Umwarimu w\'ishuri: {x}',
  'Class teacher of {x}': 'Umwarimu w\'ishuri rya {x}',
  'Are you {name}?': 'Ni wowe {name}?',
  '{x} lessons taught': 'amasomo {x} yigishijwe',
  'last {x}': 'irya nyuma {x}',
  'Last lesson {x}': 'Isomo rya nyuma {x}',
  'Signed in with this code today ({n})': 'Binjiye bakoresheje iyi kode uyu munsi ({n})',
  'Class code · {x}': 'Kode y\'ishuri · {x}',
  'School code · {x}': 'Kode y\'ikigo · {x}',
  'Students of {x} sign in with': 'Abanyeshuri ba {x} binjira bakoresheje',
  '{n} min left': 'hasigaye iminota {n}',
  '{n} s left': 'hasigaye amasegonda {n}',
  'Homework · {x}': 'Umukoro · {x}',
  'Send to {x}': 'Ohereza kuri {x}',
  'Start {x}': 'Tangira {x}',
  'New PIN for {x}?': 'PIN nshya ya {x}?',
  'New sign-in for {x}': 'Kwinjira gushya kwa {x}',
  'Print login cards for {x}?': 'Gucapa amakarita yo kwinjira ya {x}?',
  'Remove {x}?': 'Gukuraho {x}?',
  '{x} is registered': '{x} yanditswe',
  // ── Added 2026-11-23 (redesign, exams, parents, courses) ──
  'Hello {name}': 'Muraho {name}',
  '{n} classes': 'amashuri {n}',
  '{n} class': 'ishuri {n}',
  '{n} subjects': 'amasomo {n}',
  '{n} subject': 'isomo {n}',
  '{n} parents': 'ababyeyi {n}',
  '{n} parent': 'umubyeyi {n}',
  'Year {x}': 'Umwaka {x}',
  'Out of {n}': 'Ku manota {n}',
  'Code {x}': 'Kode {x}',
  '{x} of {y} students': 'abanyeshuri {x} kuri {y}',
  'Parent: {x}': 'Umubyeyi: {x}',
  'Average {x}': 'Impuzandengo {x}',
  'Handed in {x}': 'Byoherejwe {x}',
  'Score out of {n}': 'Amanota ku {n}',
  '{n} days left': 'hasigaye iminsi {n}',
  '{x} · manage the class list': '{x} · cunga urutonde rw\'ishuri',
  '{n} subjects without teacher': 'amasomo {n} adafite mwarimu',
  '{n} subject without teacher': 'isomo {n} ridafite mwarimu',
  'Syllabus: {x}': 'Integanyanyigisho: {x}',
  '{x} of {y} lessons taught': 'amasomo {x} kuri {y} yigishijwe',
  'Choose the {x} first': 'Banza uhitemo {x}',
  'Students: {x} yes / {y} no': 'Abanyeshuri: {x} yego / {y} oya',
  '{x} lessons': 'amasomo {x}',
  'Grace period: {n} days left. Pay for the new term to keep course access.': 'Igihe cy\'inyongera: hasigaye iminsi {n}. Ishyura igihembwe gishya kugira ngo amasomo akomeze.',
  'Trial: up to {n} students. Pay for a term to unlock the ECH courses for your classes.': 'Igerageza: abanyeshuri bagera kuri {n}. Ishyura igihembwe kugira ngo amashuri yawe abone amasomo ya ECH.',
  '{n} lesson mark(s) look untaught and need your review.': 'Amasomo {n} yanditswe akemangwa ko atigishijwe; akeneye ko uyagenzura.',
  '{n} student account(s) were used on several devices this week — possible shared PINs.': 'Konti {n} z\'abanyeshuri zakoreshejwe ku bikoresho byinshi iki cyumweru — PIN zishobora kuba zisangiwe.',
  '{n} student(s) have no class.': 'Abanyeshuri {n} nta shuri bafite.',
  '{n} class subject(s) have no teacher.': 'Amasomo {n} nta mwarimu afite.',
  'Hand-in rate: {x}': 'Igipimo cy\'ibyoherejwe: {x}',
  'Use {n} selected': 'Koresha {n} byatoranyijwe',
  'Moves with the class ({x})': 'Yimukana n\'ishuri ({x})',
  'Repeats {x}': 'Asibira {x}',
  '{x}: next year': '{x}: umwaka utaha',
  '{n} selected: send to…': '{n} batoranyijwe: ohereza kuri…',
  '{a} to other classes · {b} repeat · {c} leave': '{a} mu yandi mashuri · {b} basibira · {c} bagenda',
  'They move up to {x} in this stream (e.g. S1 A → S2 C). Students from other classes sent to the same stream study together.': 'Bimukira muri {x} muri iri shuri rito (urugero: S1 A → S2 C). Abanyeshuri bo mu yandi mashuri boherejwe mu ishuri rimwe bigana.',
};

const Map<String, String> _exact = {
  // ── General ──
  'Cancel': 'Reka', 'Save': 'Bika', 'Done': 'Ndangije', 'OK': 'Sawa', 'Yes': 'Yego', 'No': 'Oya', 'Close': 'Funga',
  'Open': 'Fungura', 'Add': 'Ongeraho', 'Edit details': 'Hindura amakuru', 'Remove': 'Kuraho', 'Delete': 'Siba',
  'Refresh': 'Vugurura', 'Try again': 'Ongera ugerageze', 'Could not load': 'Ntibyashobotse gufungura', 'Copy': 'Koporora',
  'Copy all': 'Koporora byose', 'Copied': 'Byakoporowe', 'Search': 'Shakisha', 'All': 'Byose', 'None': 'Nta na kimwe',
  'Back': 'Subira inyuma', 'Next': 'Ibikurikira', 'Start': 'Tangira', 'Sign out': 'Sohoka', 'Notifications': 'Imenyesha',
  'today': 'uyu munsi', 'tomorrow': 'ejo', 'yesterday': 'ejo hashize', 'never': 'nta na rimwe', 'Nobody yet.': 'Nta muntu urinjira.',
  // ── Roles and things ──
  'Student': 'Umunyeshuri', 'Students': 'Abanyeshuri', 'Young pupil': 'Umwana muto', 'Parent': 'Umubyeyi', 'Parents': 'Ababyeyi',
  'Teacher': 'Mwarimu', 'Teachers': 'Abarimu', 'Class': 'Ishuri', 'Classes': 'Amashuri', 'School': 'Ikigo', 'Subject': 'Isomo',
  'Subjects': 'Amasomo', 'Homework': 'Umukoro', 'Quiz': 'Isuzuma rito', 'Exam': 'Ikizamini',
  // ── Sign-in ──
  'Sign in': 'Injira', 'Sign in with your school': 'Injira ukoresheje ikigo cyawe', 'School code & PIN': 'Kode y\'ikigo na PIN',
  'Student code': 'Kode y\'umunyeshuri', 'PIN': 'PIN', 'Phone number': 'Nimero ya telefone', 'Class code': 'Kode y\'ishuri',
  'Use the student code and PIN your school gave you.': 'Koresha kode y\'umunyeshuri na PIN wahawe n\'ikigo.',
  'Type the class code your teacher shows, then tap your name.': 'Andika kode y\'ishuri mwarimu akwereka, hanyuma ukande izina ryawe.',
  'Use the phone number you gave the school and your PIN.': 'Koresha nimero ya telefone wahaye ikigo na PIN yawe.',
  'My teacher gave a class code': 'Mwarimu yampaye kode y\'ishuri',
  'Open my class': 'Fungura ishuri ryanjye', 'Tap your name': 'Kanda izina ryawe',
  'Wrong class? Enter the code again': 'Si ishuri ryawe? Ongera wandike kode',
  'Only tap your own name. Your teacher can see who signed in.': 'Kanda izina ryawe gusa. Mwarimu abona abinjiye.',
  'Yes, it is me': 'Yego, ni njye',
  'Forgot your PIN? Ask the school office for a new one.': 'Wibagiwe PIN? Saba ubunyamabanga bw\'ikigo indi nshya.',
  'Forgot your PIN? Ask your class teacher. Only one device can use a student account at a time.':
      'Wibagiwe PIN? Baza mwarimu w\'ishuri ryawe. Konti y\'umunyeshuri ikoreshwa ku gikoresho kimwe gusa icyarimwe.',
  'Your school asks for the class code. Ask your teacher for the code shown in class.':
      'Ikigo cyawe gisaba kode y\'ishuri. Saba mwarimu kode yerekanwa mu ishuri.',
  'Change my PIN': 'Hindura PIN yanjye', 'Current PIN': 'PIN usanzwe ukoresha', 'New PIN': 'PIN nshya', 'New PIN again': 'Ongera wandike PIN nshya',
  'PIN changed': 'PIN yahinduwe', 'Change PIN': 'Hindura PIN', 'PINs do not match': 'PIN ntizihura',
  'The PIN has 6 digits': 'PIN igizwe n\'imibare 6',
  '6 digits shown by your teacher': 'Imibare 6 mwarimu akwereka', 'Enter your phone number': 'Andika nimero ya telefone yawe',
  'Enter your student code': "Andika kode yawe y'umunyeshuri", '6 digits': 'Imibare 6', 'Password': 'Ijambobanga',
  '6 digits, not all the same or in a row': 'Imibare 6, itari imwe yose cyangwa ikurikiranye',
  // ── Student / parent home ──
  'My school': 'Ikigo cyanjye', 'My children': 'Abana banjye', 'Child': 'Umwana', 'Academic year': 'Umwaka w\'amashuri',
  'Class teacher': 'Umwarimu w\'ishuri', 'Not in a class yet': 'Ntaraba mu ishuri', 'No teacher yet': 'Nta mwarimu uragenwa',
  'To do': 'Ibyo gukora', 'Overdue': 'Byarengeje igihe', 'Missed': 'Bitakozwe', 'Handed in': 'Byoherejwe',
  'Homework & work to do': 'Umukoro n\'imirimo yo gukora', 'Homework to do': 'Umukoro wo gukora',
  'Tap one to read it and hand it in.': 'Kanda kuri umwe kugira ngo uwusome kandi uwohereze.',
  'Nothing due. Well done!': 'Nta kintu kigutegereje. Wakoze neza!',
  'Class groups': 'Amatsinda y\'ishuri', 'Discuss with your teachers and classmates.': 'Ganira n\'abarimu na bagenzi bawe.',
  'No groups yet. Your teachers can add you to one.': 'Nta tsinda rirabaho. Abarimu bashobora kugushyira mu itsinda.',
  'Was this lesson taught?': 'Iri somo ryarigishijwe?', 'Your answer is private and helps the school.': 'Igisubizo cyawe ni ibanga kandi gifasha ikigo.',
  'My subjects': 'Amasomo yanjye', 'Recent work and marks': 'Imirimo iheruka n\'amanota',
  'All ECH courses are free for you': 'Amasomo yose ya ECH ni ubuntu kuri wowe', 'Your school pays for them this term.': 'Ikigo cyawe ni cyo kiyishyura iki gihembwe.',
  'Browse': 'Reba', 'ECH courses': 'Amasomo ya ECH', 'No children linked': 'Nta mwana uhujwe na konti yawe',
  'Late — hand in now': 'Byatinze — ohereza ubu',
  // ── Homework (student) ──
  'Your work': 'Umukoro wawe', 'Your answer': 'Igisubizo cyawe', 'Comment (optional)': 'Igitekerezo (si ngombwa)',
  'Add a photo of your work': 'Ongeraho ifoto y\'umukoro wawe', 'Add another photo': 'Ongeraho indi foto',
  'Hand in': 'Ohereza', 'Hand in late': 'Ohereza utinze', 'Hand in again (replaces)': 'Ongera wohereze (bisimbura ibya mbere)',
  'Handed in late': 'Byoherejwe bitinze', 'This homework is closed.': 'Uyu mukoro wafunzwe.',
  'This is done on eexams': 'Ibi bikorerwa kuri eexams', 'Open on eexams': 'Fungura kuri eexams',
  'No comment from the teacher.': 'Mwarimu nta gitekerezo yatanze.',
  'Take a photo': 'Fata ifoto', 'Choose from gallery': 'Hitamo mu mafoto',
  // ── Groups ──
  'New group': 'Itsinda rishya', 'New class group': 'Itsinda rishya ry\'ishuri', 'Create group': 'Kora itsinda',
  'Group name': 'Izina ry\'itsinda', 'Members': 'Abanyamuryango', 'Whole class': 'Ishuri ryose', 'Choose students': 'Hitamo abanyeshuri',
  'Announcements only': 'Amatangazo gusa', 'Only teachers can post; students read and get notified.': 'Abarimu bonyine ni bo bandika; abanyeshuri barasoma kandi bakamenyeshwa.',
  'Only teachers can post in this group.': 'Abarimu bonyine ni bo bandika muri iri tsinda.',
  'Write a message': 'Andika ubutumwa', 'No messages yet': 'Nta butumwa buraba', 'Start the discussion.': 'Tangiza ikiganiro.',
  'Your teacher will post here.': 'Mwarimu azandika hano.', 'Reply': 'Subiza', 'Pin for everyone': 'Shyira hejuru ku bose', 'Unpin': 'Kuraho hejuru',
  'Message deleted': 'Ubutumwa bwasibwe', 'Older messages': 'Ubutumwa bwa kera', 'Close group': 'Funga itsinda',
  'Add a teacher to moderate': 'Ongeramo undi mwarimu ugenzura',
  // ── Class code screen ──
  'Sign-in code': 'Kode yo kwinjira', 'this code, then tap their name': 'iyi kode, hanyuma bakande izina ryabo',
  'student code + PIN + this code': 'kode y\'umunyeshuri + PIN + iyi kode',
  'Any student of the school signs in with': 'Umunyeshuri wese w\'ikigo yinjira akoresheje',
  'Check that everyone here is really in the room.': 'Genzura ko buri wese uri hano ari mu ishuri koko.',
  'changing…': 'irahinduka…',
  // ── Teacher ──
  'My classes': 'Amashuri yanjye', 'Lab code': 'Kode ya laboratwari', 'Groups': 'Amatsinda',
  'Mark lessons you taught, give homework, mark hand-ins.': 'Andika amasomo wigishije, tanga umukoro, ukosore ibyoherejwe.',
  'Lessons taught': 'Amasomo yigishijwe', 'Mark a lesson': 'Andika isomo', 'Mark taught': 'Byigishijwe', 'Give homework': 'Tanga umukoro',
  'Marked as taught': 'Ryanditswe ko ryigishijwe', 'Undo': 'Kuraho', 'Class list': 'Urutonde rw\'ishuri',
  'Register student': 'Andika umunyeshuri', 'Add existing student': 'Ongeramo umunyeshuri usanzwe', 'Import a list': 'Injiza urutonde',
  'Print login cards': 'Capa amakarita yo kwinjira', 'Create cards': 'Kora amakarita',
  'Not handed in': 'Ntibyoherejwe', 'To mark': 'Byo gukosora', 'Save mark': 'Bika amanota', 'Feedback for the student': 'Inama ku munyeshuri',
  // ── School admin navigation ──
  'Overview': 'Incamake', 'Teachers & staff': 'Abarimu n\'abakozi', 'Lesson progress': 'Aho amasomo agereye', 'Results': 'Amanota',
  'Student sign-in': 'Kwinjira kw\'abanyeshuri', 'Sign-in activity': 'Abinjiye', 'Terms & billing': 'Ibihembwe n\'ubwishyu',
  'School profile': 'Umwirondoro w\'ikigo', 'Get your school ready': 'Tegura ikigo cyawe', 'Needs attention': 'Bikeneye kwitabwaho',
  'This week': 'Iki cyumweru', 'Year-end promotion': 'Kwimuka mu mwaka mushya', 'Add classes': 'Ongeraho amashuri',
  'Add teacher': 'Ongeraho mwarimu', 'Add school admin': 'Ongeraho umuyobozi', 'Flagged lessons': 'Amasomo akemangwa',
  'Lessons marked taught': 'Amasomo yanditswe ko yigishijwe', 'Homework given': 'Imikoro yatanzwe', 'Hand-ins': 'Ibyoherejwe',
  'Save rules': 'Bika amategeko', 'Where can students sign in?': 'Abanyeshuri binjirira he?', 'Anywhere': 'Ahantu hose',
  'School day': 'Umunsi w\'ishuri', 'School internet': 'Interineti y\'ikigo',
  // ── Added 2026-11-23 (redesign, exams, parents, courses, addresses) ──
  'province': 'intara',
  'district': 'akarere',
  'sector': 'umurenge',
  'cell': 'akagari',
  'Province': 'Intara',
  'District': 'Akarere',
  'Sector': 'Umurenge',
  'Cell': 'Akagari',
  'Village': 'Umudugudu',
  'Homework and exams': 'Imikoro n\'ibizamini',
  'Homework and exams to do': 'Imikoro n\'ibizamini byo gukora',
  'Tap one to help your child read it and hand it in.': 'Kanda kuri kimwe ufashe umwana wawe kugisoma no kucyohereza.',
  'My courses': 'Amasomo yanjye',
  'Free for your class. Your school pays for them this term.': 'Ni ubuntu ku ishuri ryawe. Ikigo cyawe ni cyo kiyishyura iki gihembwe.',
  'Your school has not paid this term yet. Ask your school to open them.': 'Ikigo cyawe ntikirishyura iki gihembwe. Saba ikigo cyawe kuyafungura.',
  'Your school has not paid this term yet.': 'Ikigo cyawe ntikirishyura iki gihembwe.',
  'See all': 'Reba byose',
  'Yes, taught': 'Yego, ryigishijwe',
  'Join': 'Injira',
  'Join exam': 'Injira mu kizamini',
  'Exam closed': 'Ikizamini cyafunzwe',
  'This exam is done on eexams': 'Iki kizamini gikorerwa kuri eexams',
  'It opens signed in as your child. The mark comes back here.': 'Gifunguka winjiye nk\'umwana wawe. Amanota agaruka hano.',
  'The mark comes back here when it is marked.': 'Amanota agaruka hano iyo gikosowe.',
  'You are helping your child. Work you hand in here goes to the teacher, marked "from parent account".': 'Urimo gufasha umwana wawe. Ibyo wohereje hano bigera kuri mwarimu, byanditseho "byoherejwe n\'umubyeyi".',
  'From parent account': 'Byoherejwe n\'umubyeyi',
  'Handed in from the parent account': 'Byoherejwe n\'umubyeyi',
  'The work': 'Umukoro',
  'Mark': 'Amanota',
  'How your children are doing at school. You can help with homework from here.': 'Uko abana bawe bitwara ku ishuri. Ushobora kubafasha mu mikoro uhereye hano.',
  'See homework and help': 'Reba imikoro kandi ufashe',
  'Levels': 'Ibyiciro',
  'Need teachers': 'Bikeneye abarimu',
  'No class teacher': 'Nta mwarimu w\'ishuri',
  'More': 'Ibindi',
  'Actions': 'Ibikorwa',
  'Go to': 'Jya kuri',
  'Term paid': 'Igihembwe cyishyuwe',
  'Grace period': 'Igihe cy\'inyongera',
  'Trial': 'Igerageza',
  'Expired': 'Byarangiye',
  'Paid places': 'Imyanya yishyuwe',
  'Class average': 'Impuzandengo y\'ishuri',
  'Below 50%': 'Munsi ya 50%',
  'Subject averages': 'Impuzandengo z\'amasomo',
  'Homework and class exams': 'Imikoro n\'ibizamini by\'ishuri',
  'Students below 50%': 'Abanyeshuri bari munsi ya 50%',
  'Talk to their parents and teachers early.': 'Vugana n\'ababyeyi babo n\'abarimu hakiri kare.',
  'Instructions': 'Amabwiriza',
  'No instructions.': 'Nta mabwiriza.',
  'Missing': 'Ntibyoherejwe',
  'Score': 'Amanota',
  'Nobody here.': 'Nta muntu uhari.',
  'Late': 'Byatinze',
  'You are the class teacher': 'Ni wowe mwarimu w\'ishuri',
  'Search by name or code': 'Shakisha ukoresheje izina cyangwa kode',
  'No students in this class yet': 'Nta munyeshuri uri muri iri shuri',
  'Register students one by one, or import the whole class list at once.': 'Andika abanyeshuri umwe umwe, cyangwa winjize urutonde rw\'ishuri rwose icyarimwe.',
  'Add subject': 'Ongeraho isomo',
  'No teacher assigned': 'Nta mwarimu wagenwe',
  'You teach this': 'Ni wowe urigisha',
  'Only the class teacher or the school office can add students to this class.': 'Umwarimu w\'ishuri cyangwa ubunyamabanga bw\'ikigo bonyine ni bo bashobora kongeramo abanyeshuri.',
  'Type this code, then tap your name': 'Andika iyi kode, hanyuma ukande izina ryawe',
  'Student code + PIN + this code': 'Kode y\'umunyeshuri + PIN + iyi kode',
  'The code changes every 60 minutes. Do not share it outside the classroom.': 'Kode ihinduka buri minota 60. Ntuyisangize abari hanze y\'ishuri.',
  'Send': 'Ohereza',
  'How student accounts are protected': 'Uko konti z\'abanyeshuri zirindwa',
  'Flagged': 'Bikemangwa',
  'All sign-ins': 'Abinjiye bose',
  'Nothing suspicious': 'Nta kintu gikemangwa',
  'No sign-ins yet': 'Nta winjiye',
  'Search parent name or phone': 'Shakisha izina ry\'umubyeyi cyangwa telefone',
  'No parent accounts yet': 'Nta konti z\'ababyeyi zirabaho',
  'no class': 'nta shuri',
  'Name or student code': 'Izina cyangwa kode y\'umunyeshuri',
  'All classes': 'Amashuri yose',
  'Active': 'Bakora',
  'No class': 'Nta shuri',
  'Removed': 'Bavanywemo',
  'Courses for schools': 'Amasomo y\'ibigo by\'amashuri',
  'Free for school students': 'Ni ubuntu ku banyeshuri b\'ibigo',
  'Not offered to schools': 'Ntahabwa ibigo',
  'Free for schools': 'Ni ubuntu ku bigo',
  'Class levels': 'Ibyiciro by\'amashuri',
  'Marked only': 'Ibyatoranyijwe gusa',
  'Choose at least one class level.': 'Hitamo nibura icyiciro kimwe.',
  'To review': 'Byo kugenzura',
  'Syllabus coverage': 'Aho integanyanyigisho igeze',
  'All lessons': 'Amasomo yose',
  'It was taught': 'Ryarigishijwe',
  'Not taught': 'Ntiryigishijwe',
  'Terms': 'Ibihembwe',
  'How billing works': 'Uko kwishyura bikorwa',
  'Paid': 'Byishyuwe',
  'Unpaid': 'Ntibirishyurwa',
  'Current': 'Ikiriho',
  'Add term': 'Ongeraho igihembwe',
  'Free': 'Ubuntu',
  'Pending': 'Bitegereje',
  'Recorded as not taught by the school': 'Ikigo cyanditse ko ritigishijwe',
  'Checked by the school': 'Byagenzuwe n\'ikigo',
  'Help': 'Ubufasha',
  'Subscription expired: students have no course access. Contact ECH to pay for this term.': 'Ubwishyu bwarangiye: abanyeshuri ntibabona amasomo. Vugana na ECH wishyure iki gihembwe.',
  // ── Combinations / trades ──
  'New REB streams': 'Amashami mashya ya REB',
  'Upper secondary (S4–S6), new curriculum': 'Ayisumbuye (S4–S6), integanyanyigisho nshya',
  'Previous combinations: sciences': 'Amashami ya kera: siyansi',
  'Previous combinations: humanities & languages': 'Amashami ya kera: ubumenyamuntu n\'indimi',
  'Old A-level curriculum': 'Integanyanyigisho ya kera',
  'Level 3–5 trades': 'Imyuga y\'urwego rwa 3–5',
  'TVET: ICT & multimedia': 'TVET: ikoranabuhanga n\'itangazamakuru',
  'TVET: electricity, electronics & energy': 'TVET: amashanyarazi, elegitoroniki n\'ingufu',
  'TVET: construction & building': 'TVET: ubwubatsi',
  'TVET: mechanical, automotive & mining': 'TVET: ubukanishi, imodoka n\'ubucukuzi',
  'TVET: hospitality & tourism': 'TVET: amahoteli n\'ubukerarugendo',
  'TVET: agriculture & food': 'TVET: ubuhinzi n\'ibiribwa',
  'TVET: business, arts & services': 'TVET: ubucuruzi, ubugeni na serivisi',
  'Mathematics & Sciences: Pure Sciences': 'Imibare na Siyansi: Siyansi nyayo',
  'Mathematics & Sciences: Applied Sciences': 'Imibare na Siyansi: Siyansi ngiro',
  'Arts & Humanities': 'Ubugeni n\'Ubumenyamuntu',
  'Languages': 'Indimi',
  'Combinations and trades': 'Amashami n\'imyuga',
  'Combinations and trades you offer': 'Amashami n\'imyuga mwigisha',
  'Choose a combination or trade': 'Hitamo ishami cyangwa umwuga',
  'Choose combination or trade': 'Hitamo ishami cyangwa umwuga',
  'Choose combinations and trades': 'Hitamo amashami n\'imyuga',
  'Combination or trade (optional)': 'Ishami cyangwa umwuga (si ngombwa)',
  'None (no combination)': 'Nta shami',
  'Other (type a code)': 'Ikindi (andika kode)',
  'Other combination or trade': 'Irindi shami cyangwa umwuga',
  'Added by your school': 'Byongewe n\'ikigo cyawe',
  'Change': 'Hindura',
  'Upper secondary streams (new REB curriculum and previous combinations) and TVET trades your school offers.': 'Amashami y\'ayisumbuye (integanyanyigisho nshya ya REB n\'iya kera) n\'imyuga ya TVET ikigo cyanyu cyigisha.',
  // ── Promotion regrouping ──
  'Students next year': 'Abanyeshuri umwaka utaha',
  'Class next year': 'Ishuri ry\'umwaka utaha',
  'Combination or trade': 'Ishami cyangwa umwuga',
  'Another combination or stream…': 'Irindi shami cyangwa irindi shuri…',
  'Leaves the school': 'Ava mu kigo',
  'Graduates': 'Arangije',
  'Stays': 'Agumaho',
  'No stream': 'Nta shuri rito',
  'Clear': 'Siba guhitamo',
  'Other…': 'Ikindi…',
  'Stream name': 'Izina ry\'ishuri rito',
  'e.g. J or 2': 'urugero: J cyangwa 2',
  // ── School internet detection ──
  'Detecting your connection…': 'Turimo kureba interineti ukoresha…',
  'Could not detect your connection': 'Ntibyashobotse kumenya interineti ukoresha',
  'This connection is a school internet': 'Iyi interineti ni iy\'ikigo',
  'Your connection now': 'Interineti ukoresha ubu',
  'Detect again': 'Ongera urebe',
  'Use this connection as school internet': 'Koresha iyi interineti nk\'iy\'ikigo',
  'Connect this phone or computer to the school Wi-Fi or lab network (not mobile data).': 'Huza iyi telefone cyangwa mudasobwa na Wi-Fi y\'ikigo cyangwa iya laboratwari (si interineti ya telefone).',
  'Tap "Detect again" if you just changed network, then "Use this connection".': 'Kanda "Ongera urebe" niba uhinduye interineti, hanyuma "Koresha iyi interineti".',
  'Repeat on each school network (lab, staff room Wi-Fi…).': 'Bisubiremo kuri buri interineti y\'ikigo (laboratwari, Wi-Fi y\'abarimu…).',
  'Saved school connections': 'Interineti z\'ikigo zabitswe',
  'No school internet saved yet.': 'Nta interineti y\'ikigo irabikwa.',
  'The connection you are using now': 'Interineti ukoresha ubu',
  'IPv6 network': 'Urusobe rwa IPv6',
  'Internet address': 'Aderesi ya interineti',
  'Enter an address by hand': 'Andika aderesi ubwawe',
  'Are you at school now?': 'Uri ku kigo ubu?',
  'Yes, use it': 'Yego, yikoreshe',
  'This connection is now a school internet': 'Iyi interineti ubu ni iy\'ikigo',
  'Students and parents of a school': "Abanyeshuri n'ababyeyi b'ikigo",
  // ── Student tools (labs, library…) ──
  'Explore and learn': 'Shakisha kandi wige',
  'Your learning tools in one place.': 'Ibikoresho byawe byo kwiga ahantu hamwe.',
  'Virtual laboratory': "Laboratwari y'ikoranabuhanga",
  'Do real science experiments in 3D and VR — safely, at your own level.': 'Kora ubushakashatsi bwa siyansi muri 3D na VR — nta byago, ku rwego rwawe.',
  'Open the lab': 'Fungura laboratwari',
  'Library': 'Isomero',
  'Read books and study materials for your class.': "Soma ibitabo n'imfashanyigisho z'ishuri ryawe.",
  'Open the library': 'Fungura isomero',
  'Books': 'Ibitabo',
  'More tools': 'Ibindi bikoresho',
  'Live classes': 'Amasomo ya live',
  'Messages': 'Ubutumwa',
  'Downloads': 'Ibyabitswe',
  'Certificates': 'Impamyabumenyi',
  'All courses': 'Amasomo yose',
  'Chat with your class': "Ganira n'ishuri ryawe",
  'Join online lessons': 'Jya mu masomo yo kuri murandasi',
  'Talk to your teachers': "Vugana n'abarimu bawe",
  'News for you': 'Amakuru akureba',
  'Study offline': 'Iga nta murandasi',
  'Your awards': 'Ibihembo byawe',
  'Learn more topics': 'Iga izindi ngingo',
  'Get support': 'Bona ubufasha',
  'Homework, marks and subjects': "Imikoro, amanota n'amasomo",
  '3D and VR experiments': 'Ubushakashatsi muri 3D na VR',
  'Books and study materials': "Ibitabo n'imfashanyigisho",
  'Class and messages': "Ishuri n'ubutumwa",
  'My progress': "Aho ngeze",
  // ── Students in the plan, login cards, per-student prices (2026-12; review with a native speaker) ──
  'Leave without saving?': 'Usohoka utabitse?',
  'Your changes to the students in the plan are not saved.': "Ibyo wahinduye ku banyeshuri bari muri gahunda ntibirabikwa.",
  'Leave': 'Sohoka',
  'Students in the plan': 'Abanyeshuri bari muri gahunda',
  'In the plan': 'Bari muri gahunda',
  'Places left': 'Imyanya isigaye',
  'Only in plan': 'Abari muri gahunda gusa',
  'No students found': 'Nta munyeshuri wabonetse',
  'Import into which class?': 'Ushyira abanyeshuri mu yihe shuri?',
  'Put students in a class first: cards are printed per class.': "Banza ushyire abanyeshuri mu ishuri: amakarita acapwa kuri buri shuri.",
  'Put the student in a class first: cards are printed per class.': "Banza ushyire umunyeshuri mu ishuri: amakarita acapwa kuri buri shuri.",
  'Print login cards for': 'Capa amakarita yo kwinjira ya',
  'Print cards': 'Capa amakarita',
  'Print login card': 'Capa ikarita yo kwinjira',
  'No students to print cards for.': "Nta banyeshuri bo gucapira amakarita.",
  'Only the students you tick get new cards': "Abanyeshuri uhisemo gusa ni bo bahabwa amakarita mashya",
  'Every student of the class gets a new card': "Buri munyeshuri wo mu ishuri ahabwa ikarita nshya",
  'Create new PIN': 'Kora PIN nshya',
  'The old PIN stops working and the student is signed out everywhere.': "PIN ya kera ntiba igikora kandi umunyeshuri asohorwa aho yari yinjiye hose.",
  'The old PIN stops working and the student is signed out on every device.': "PIN ya kera ntiba igikora kandi umunyeshuri asohorwa ku bikoresho byose.",
  'Change class': 'Hindura ishuri',
  'Move to another class': 'Mwimurire mu rindi shuri',
  'Remove from school': 'Mukure mu kigo',
  'School report (PDF)': "Raporo y'ikigo (PDF)",
  'Class report (PDF)': "Raporo y'ishuri (PDF)",
  'Students who get the courses': 'Abanyeshuri bahabwa amasomo',
  'All registered': 'Abanditswe bose',
  'Registered students': 'Abanyeshuri banditswe',
  'Already paid for': 'Byamaze kwishyurwa',
  'per student': 'ku munyeshuri',
  'students': 'abanyeshuri',
  'student': 'umunyeshuri',
  'course': 'isomo',
  'No limit': 'Nta mupaka',
  'No courses yet': 'Nta masomo arahari',
  'No course matches': 'Nta somo rihuye',
  'No course yet.': 'Nta somo rirahari.',
  'Nothing found': 'Nta cyabonetse',
  'Show courses for other levels': "Erekana amasomo y'izindi nzego",
  'Continue to payment': 'Komeza wishyure',
  'Free trial courses': "Amasomo y'igerageza y'ubuntu",
  'Trial courses saved. Your students can open them now.': "Amasomo y'igerageza yabitswe. Abanyeshuri bawe bashobora kuyafungura ubu.",
  'Pay with MTN MoMo, Airtel Money or card: courses open as soon as the payment arrives.': "Ishyura ukoresheje MTN MoMo, Airtel Money cyangwa ikarita: amasomo arafunguka ako kanya ubwishyu bugeze.",
  'Course prices': "Ibiciro by'amasomo",
  'Save prices': 'Bika ibiciro',
  'Settings': 'Igenamiterere',
  'Billing settings': "Igenamiterere ry'ubwishyu",
  'Per course per term': "Ku isomo, ku gihembwe",
  'Per student per term (old)': "Ku munyeshuri, ku gihembwe (bya kera)",
  'Record payment': 'Andika ubwishyu',
  'Save payment': 'Bika ubwishyu',
  'Pending confirmation': 'Bitegereje kwemezwa',
  'Free (waived)': 'Ubuntu (byakuweho)',
  'Bank transfer': 'Kohereza muri banki',
  'Mobile money': 'Mobile money',
  'Cash': 'Amafaranga mu ntoki',
  'Other': 'Ikindi',
  'See courses': 'Reba amasomo',
  'Change dates': 'Hindura amatariki',
  'Remove term': 'Siba igihembwe',
  'This removes the term dates.': "Ibi bisiba amatariki y'igihembwe.",
  'Term 1': 'Igihembwe cya 1',
  'Term 2': 'Igihembwe cya 2',
  'Term 3': 'Igihembwe cya 3',
  'Start date': 'Itariki yo gutangira',
  'End date': 'Itariki yo kurangiza',
  'Starts': 'Gitangira',
  'Ends': 'Kirangira',
  'days left': 'iminsi isigaye',
  'special price': 'igiciro cyihariye',
  'View details': 'Reba ibisobanuro',
  'Change teacher': 'Hindura umwarimu',
  'Change class teacher': "Hindura umwarimu w'ishuri",
  'Remove class': 'Siba ishuri',
  'Remove subject': 'Siba isomo',
  'Add a subject': 'Ongeraho isomo',
  'No subjects yet': 'Nta masomo arahari',
  'Add an existing student': 'Ongeraho umunyeshuri usanzwe ahari',
  'Tick at least one student': 'Hitamo nibura umunyeshuri umwe',
  'Edit name': 'Hindura izina',
  'Upload a file': 'Shyiraho dosiye',
  'Paste copied list': 'Shyiraho urutonde wakoporoye',
  'Check list': 'Genzura urutonde',
  'Sign-in sheet': "Urupapuro rwo kwinjira",
  'Copy sign-in sheet': "Koporora urupapuro rwo kwinjira",
  'Course learning': "Imyigire y'amasomo",
  'Export (Excel / CSV)': 'Kuramo (Excel / CSV)',
  'Course packs': "Amapaki y'amasomo",
  'Course pack': "Ipaki y'amasomo",
  'course pack': "ipaki y'amasomo",
  'pack': 'ipaki',
  'In pack': 'Mu ipaki',
  'Other levels': 'Izindi nzego',
  'Many courses at one price per student. Courses added to a pack later are included.': "Amasomo menshi ku giciro kimwe ku munyeshuri. Amasomo yongerwa mu ipaki nyuma nayo arimo.",
};
