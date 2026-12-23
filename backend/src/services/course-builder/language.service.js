/**
 * Course language: which language a built course is written in, and the fixed
 * words (labels) shown around its content.
 *
 * - options.language "auto" (or empty, or the legacy default "English" that
 *   was saved before a language could be chosen) → detected from the book.
 * - Any other value is the teacher's choice: a code ("fr") or a name
 *   ("Français", "Kinyarwanda", "Luganda"…). Every language works; English,
 *   French, Kinyarwanda and Swahili have built-in labels, any other language
 *   gets its labels translated by the AI once per build.
 */

const BUILT_IN = {
  en: { name: 'English', aliases: ['english', 'anglais', 'icyongereza', 'kiingereza', 'en'] },
  fr: { name: 'French', aliases: ['french', 'français', 'francais', 'igifaransa', 'kifaransa', 'fr'] },
  rw: { name: 'Kinyarwanda', aliases: ['kinyarwanda', 'ikinyarwanda', 'rw', 'kin'] },
  sw: { name: 'Swahili', aliases: ['swahili', 'kiswahili', 'igiswahili', 'sw'] },
};

const AUTO_VALUES = new Set(['', 'auto', 'automatic', 'detect', 'english']);

function slug(s) {
  return String(s || '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').trim();
}

/** "Français" → { code: 'fr', name: 'French' }; unknown names are kept as given. */
function normalizeLanguage(value) {
  const raw = String(value || '').trim();
  const s = slug(raw);
  if (!s) return null;
  for (const [code, l] of Object.entries(BUILT_IN)) {
    if (l.aliases.includes(s)) return { code, name: l.name };
  }
  return { code: s.replace(/[^a-z0-9]+/g, '-').slice(0, 30), name: raw.slice(0, 60) };
}

/**
 * The teacher's explicit choice, or null when the language should be detected.
 * The bare word "English" is the old default every job got before the picker
 * existed, so it means "detect"; the picker sends "en" for an explicit English.
 */
function explicitLanguage(options = {}) {
  const v = String(options.language || '').trim();
  if (AUTO_VALUES.has(v.toLowerCase())) return null;
  return normalizeLanguage(v);
}

// ─── Detection ───────────────────────────────────────────────────────────────

// Frequent words that are distinctive for each language.
const MARKERS = {
  en: ['the', 'and', 'of', 'is', 'are', 'that', 'this', 'with', 'for', 'which', 'from', 'be', 'it', 'was', 'were', 'have', 'has', 'not', 'they', 'their'],
  fr: ['le', 'les', 'des', 'et', 'est', 'une', 'du', 'dans', 'qui', 'pour', 'sur', 'au', 'aux', 'avec', 'ce', 'sont', 'pas', 'nous', 'vous', 'il', 'elle', 'cette', 'mais', 'leur', 'être'],
  rw: ['kandi', 'cyangwa', 'mu', 'ku', 'iyi', 'uyu', 'ibi', 'ibyo', 'kugira', 'ngo', 'kuko', 'ariko', 'buri', 'uburyo', 'isomo', 'cyane', 'neza', 'rya', 'bya', 'cya', 'byo', 'rwa', 'umwana', 'abana', 'abanyeshuri', 'umunyeshuri', 'iki', 'aho', 'bityo', 'rero', 'ibindi'],
  sw: ['katika', 'hii', 'kama', 'kuwa', 'hiyo', 'sana', 'pia', 'lakini', 'wanafunzi', 'mwanafunzi', 'ambayo', 'ambao', 'yake', 'wake', 'hizi', 'huu', 'kwamba', 'zaidi', 'baada', 'kila', 'hivyo', 'somo'],
  es: ['el', 'los', 'las', 'del', 'una', 'por', 'con', 'para', 'como', 'pero', 'muy', 'este', 'esta', 'también', 'puede', 'cuando'],
  pt: ['os', 'da', 'do', 'dos', 'das', 'não', 'uma', 'com', 'para', 'em', 'são', 'como', 'mais', 'pelo', 'pela', 'você'],
  de: ['der', 'die', 'das', 'und', 'ist', 'nicht', 'ein', 'eine', 'mit', 'für', 'zu', 'den', 'dem', 'sich', 'auch', 'auf'],
};
const DETECT_NAMES = { es: 'Spanish', pt: 'Portuguese', de: 'German' };
const MARKER_SETS = Object.fromEntries(Object.entries(MARKERS).map(([k, v]) => [k, new Set(v)]));

/** The main language of a text, or null when unsure. */
function detectLanguage(text) {
  const words = String(text || '').toLowerCase().match(/[a-zàâäçéèêëîïôöûùüÿñœæáíóú']+/g) || [];
  if (words.length < 40) return null;
  const sample = words.length > 20000 ? words.filter((_, i) => i % Math.ceil(words.length / 20000) === 0) : words;
  const scores = Object.fromEntries(Object.keys(MARKERS).map(k => [k, 0]));
  for (const raw of sample) {
    // Kinyarwanda/French elisions: n'abana, l'école, y'igihugu
    for (const w of raw.split("'")) {
      if (!w) continue;
      for (const k in MARKER_SETS) if (MARKER_SETS[k].has(w)) scores[k]++;
    }
  }
  const ranked = Object.entries(scores).sort((a, b) => b[1] - a[1]);
  const [best, top] = ranked[0];
  const second = ranked[1][1];
  if (top / sample.length < 0.04 || top < second * 1.4) return null;
  return BUILT_IN[best] ? { code: best, name: BUILT_IN[best].name } : { code: best, name: DETECT_NAMES[best] };
}

function detectFromPages(pages) {
  const text = (pages || []).slice(0, 400).map(p => p.text || '').join('\n');
  return detectLanguage(text.length > 300000 ? text.slice(0, 300000) : text);
}

/**
 * The language a job writes in: the one stored with its outline, else the
 * teacher's choice, else detected from these pages, else English.
 */
function languageFor(job, pages) {
  const stored = job?.outline?.language;
  if (stored && stored.name) return { code: stored.code, name: stored.name };
  return explicitLanguage(job?.options) || detectFromPages(pages) || { code: 'en', name: 'English' };
}

/** The rule every generation request carries. */
function languageRule(lang) {
  const name = lang?.name || 'English';
  if (!lang || lang.code === 'en') {
    return 'LANGUAGE: Write every text value in clear English.';
  }
  return `LANGUAGE — MOST IMPORTANT RULE: this course is in ${name}.
- Write EVERY text value a learner or teacher will read entirely in ${name}: titles, headings, summaries, notes, explanations, illustrations, examples, key points, terms and definitions, formulas' explanations, flashcards, activities, questions, options, answers, explanations, captions, tips and teaching steps.
- Never switch to English, never mix English sentences or English headings in, and never add English translations — not even for explanations of grammar or difficult words.
- If the book teaches a language (e.g. a ${name} language course), the grammar rules, vocabulary, explanations and examples are also explained in ${name}.
- Keep words and quotations taken from the book exactly as written in the book.
- Only JSON keys, "type" values, and image "query" search words stay in English.`;
}

// ─── Labels ──────────────────────────────────────────────────────────────────

const LABELS = {
  en: {
    tabNotes: 'Notes', tabVisuals: 'Visuals', tabKeyPoints: 'Key points', tabPractice: 'Practice', tabKeyTerms: 'Key terms',
    tabFormulas: 'Formulas', tabExamples: 'Examples', tabExamTips: 'Exam tips', tabFlashcards: 'Flashcards',
    whatYouWillLearn: 'What you will learn', lessonNotes: 'Lesson notes', keyPointsToRemember: 'Key points to remember',
    practiceWhatYouLearned: 'Practice what you learned', keyTerms: 'Key terms', workedExamples: 'Worked examples',
    examTips: 'Exam tips', commonMistakes: 'Common mistakes', flashcards: 'Flashcards', cardsCount: '{n} cards',
    revisionSheet: 'Revision sheet', studyGuide: 'Study guide', minRead: '{n} min read',
    bookPages: 'Book pages {range}', bookParts: 'Book parts {range}', pageAbbr: 'p.', partAbbr: 'Part',
    explainMore: 'Explain more', fromPage: 'From {page}', walkMeThrough: 'Walk me through it',
    askExplainTerm: 'Explain "{term}" in simple words with an everyday example.',
    askWalkThrough: 'Walk me through this example step by step:',
    answerCaps: 'ANSWER', questionCaps: 'QUESTION', tapToSeeQuestion: 'Tap to see the question', tapToReveal: 'Tap to reveal',
    knownCount: '{n} known', iKnowThis: 'I know this',
    visualProcess: 'Process', visualCycle: 'Cycle', visualComparison: 'Comparison', visualTimeline: 'Timeline',
    visualConceptMap: 'Concept map', visualChart: 'Chart', visual: 'Visual', cycleRepeats: 'Then the cycle repeats',
    actMatch: 'Match', actMatchHint: 'Drag each answer onto the term it belongs to.',
    actOrder: 'Order', actOrderHint: 'Drag the cards (or use the arrows) into the right order.',
    actSort: 'Sort', actSortHint: 'Drag every card into the right group.',
    actFill: 'Fill the gaps', actFillHint: 'Drag the words into the gaps.', activity: 'Activity',
    allPlacedCheck: 'All placed — press Check', allCorrect: 'Excellent — all {total} correct!',
    someCorrect: '{n} of {total} correct. Fix the red ones and check again.', readyToCheck: 'Ready to check',
    placedCount: '{n} of {total} placed', reset: 'Reset', check: 'Check', dropHere: 'Drop the answer here',
    allGapsRight: 'Excellent — every gap is right!', someGapsRight: '{n} of {total} gaps correct. Try again.',
    gapsFilled: '{n} of {total} gaps filled', allWordsUsed: 'All words used', moveUp: 'Move up', moveDown: 'Move down',
    perfectOrder: 'Perfect order!', inRightPlace: '{n} of {total} in the right place.', showAnswer: 'Show answer',
    matchPairs: 'Match the pairs', putInOrder: 'Put these in order', sortGroups: 'Sort into groups', fillBlanks: 'Fill in the blanks',
    true: 'True', false: 'False',
    examPreparation: 'Exam Preparation', quiz: 'Quiz', mockExam: 'Mock Exam', revisionNotes: 'Revision Notes',
    chapterTest: 'Chapter Test', course: 'Course',
    mockInstructions: 'Answer all questions under exam conditions. Explanations and book references are shown after you submit.',
    quizInstructions: 'Answer every question. Explanations and book references are shown after you submit.',
    mockDescription: 'Full mock exam — {n} questions across the course.', chapterTestDescription: 'Chapter test — {n} questions.',
    practiceQuestions: '{n} practice questions.',
    source: 'Source', page: 'page', learningObjectives: 'Learning objectives', keyPoints: 'Key points', formulas: 'Formulas',
    formula: 'Formula', example: 'Example', image: 'Image', sourcePages: 'Source pages',
    definition: 'Definition', illustration: 'Illustration', continued: 'continued',
  },
  fr: {
    tabNotes: 'Notes', tabVisuals: 'Schémas', tabKeyPoints: 'Points clés', tabPractice: 'Exercices', tabKeyTerms: 'Mots clés',
    tabFormulas: 'Formules', tabExamples: 'Exemples', tabExamTips: 'Conseils', tabFlashcards: 'Cartes mémoire',
    whatYouWillLearn: 'Ce que vous allez apprendre', lessonNotes: 'Notes de la leçon', keyPointsToRemember: 'Points clés à retenir',
    practiceWhatYouLearned: 'Exercez-vous sur ce que vous avez appris', keyTerms: 'Mots clés', workedExamples: 'Exemples résolus',
    examTips: "Conseils pour l'examen", commonMistakes: 'Erreurs fréquentes', flashcards: 'Cartes mémoire', cardsCount: '{n} cartes',
    revisionSheet: 'Fiche de révision', studyGuide: "Guide d'étude", minRead: '{n} min de lecture',
    bookPages: 'Pages du livre {range}', bookParts: 'Parties du livre {range}', pageAbbr: 'p.', partAbbr: 'Partie',
    explainMore: 'Expliquer davantage', fromPage: 'Tiré de {page}', walkMeThrough: 'Explique-moi étape par étape',
    askExplainTerm: 'Explique « {term} » avec des mots simples et un exemple de la vie quotidienne. Réponds en français.',
    askWalkThrough: 'Explique-moi cet exemple étape par étape (réponds en français) :',
    answerCaps: 'RÉPONSE', questionCaps: 'QUESTION', tapToSeeQuestion: 'Touchez pour voir la question', tapToReveal: 'Touchez pour voir la réponse',
    knownCount: '{n} connues', iKnowThis: 'Je connais',
    visualProcess: 'Processus', visualCycle: 'Cycle', visualComparison: 'Comparaison', visualTimeline: 'Chronologie',
    visualConceptMap: 'Carte conceptuelle', visualChart: 'Graphique', visual: 'Schéma', cycleRepeats: 'Puis le cycle recommence',
    actMatch: 'Associer', actMatchHint: 'Faites glisser chaque réponse sur le terme qui lui correspond.',
    actOrder: 'Ordonner', actOrderHint: 'Faites glisser les cartes (ou utilisez les flèches) dans le bon ordre.',
    actSort: 'Classer', actSortHint: 'Faites glisser chaque carte dans le bon groupe.',
    actFill: 'Compléter', actFillHint: 'Faites glisser les mots dans les espaces vides.', activity: 'Activité',
    allPlacedCheck: 'Tout est placé — appuyez sur Vérifier', allCorrect: 'Excellent — les {total} réponses sont justes !',
    someCorrect: '{n} sur {total} justes. Corrigez celles en rouge et vérifiez à nouveau.', readyToCheck: 'Prêt à vérifier',
    placedCount: '{n} sur {total} placées', reset: 'Recommencer', check: 'Vérifier', dropHere: 'Déposez la réponse ici',
    allGapsRight: 'Excellent — tous les espaces sont justes !', someGapsRight: '{n} espaces justes sur {total}. Réessayez.',
    gapsFilled: '{n} espaces remplis sur {total}', allWordsUsed: 'Tous les mots sont utilisés', moveUp: 'Monter', moveDown: 'Descendre',
    perfectOrder: 'Ordre parfait !', inRightPlace: '{n} sur {total} à la bonne place.', showAnswer: 'Voir la réponse',
    matchPairs: 'Associez les paires', putInOrder: 'Remettez dans l’ordre', sortGroups: 'Classez par groupes', fillBlanks: 'Complétez les phrases',
    true: 'Vrai', false: 'Faux',
    examPreparation: "Préparation à l'examen", quiz: 'Quiz', mockExam: 'Examen blanc', revisionNotes: 'Fiche de révision',
    chapterTest: 'Test du chapitre', course: 'Cours',
    mockInstructions: "Répondez à toutes les questions dans les conditions de l'examen. Les explications et les références au livre s'affichent après l'envoi.",
    quizInstructions: "Répondez à chaque question. Les explications et les références au livre s'affichent après l'envoi.",
    mockDescription: 'Examen blanc complet — {n} questions sur tout le cours.', chapterTestDescription: 'Test du chapitre — {n} questions.',
    practiceQuestions: "{n} questions d'entraînement.",
    source: 'Source', page: 'page', learningObjectives: "Objectifs d'apprentissage", keyPoints: 'Points clés', formulas: 'Formules',
    formula: 'Formule', example: 'Exemple', image: 'Image', sourcePages: 'Pages sources',
    definition: 'Définition', illustration: 'Illustration', continued: 'suite',
  },
  rw: {
    tabNotes: 'Inyandiko', tabVisuals: 'Ibishushanyo', tabKeyPoints: "Ingingo z'ingenzi", tabPractice: 'Imyitozo', tabKeyTerms: "Amagambo y'ingenzi",
    tabFormulas: 'Formula', tabExamples: 'Ingero', tabExamTips: 'Inama', tabFlashcards: 'Amakarita',
    whatYouWillLearn: 'Ibyo uziga', lessonNotes: "Inyandiko z'isomo", keyPointsToRemember: "Ingingo z'ingenzi zo kwibuka",
    practiceWhatYouLearned: 'Itoze ku byo wize', keyTerms: "Amagambo y'ingenzi", workedExamples: 'Ingero zakemuwe',
    examTips: 'Inama ku kizamini', commonMistakes: 'Amakosa akunze gukorwa', flashcards: 'Amakarita yo kwiga', cardsCount: 'Amakarita {n}',
    revisionSheet: 'Incamake yo gusubiramo', studyGuide: 'Imfashanyigisho', minRead: 'Iminota {n} yo gusoma',
    bookPages: "Impapuro z'igitabo {range}", bookParts: "Ibice by'igitabo {range}", pageAbbr: 'urup.', partAbbr: 'Igice',
    explainMore: 'Sobanura birambuye', fromPage: 'Bivuye kuri {page}', walkMeThrough: 'Bisobanure intambwe ku yindi',
    askExplainTerm: 'Sobanura "{term}" mu magambo yoroshye, utange urugero rwo mu buzima bwa buri munsi. Subiza mu Kinyarwanda.',
    askWalkThrough: 'Nsobanurira uru rugero intambwe ku yindi (subiza mu Kinyarwanda):',
    answerCaps: 'IGISUBIZO', questionCaps: 'IKIBAZO', tapToSeeQuestion: 'Kanda urebe ikibazo', tapToReveal: 'Kanda urebe igisubizo',
    knownCount: 'Uzi {n}', iKnowThis: 'Ndabizi',
    visualProcess: 'Inzira', visualCycle: 'Uruziga', visualComparison: 'Igereranya', visualTimeline: "Urutonde rw'ibihe",
    visualConceptMap: "Ikarita y'ibitekerezo", visualChart: "Igishushanyo cy'imibare", visual: 'Igishushanyo', cycleRepeats: 'Hanyuma uruziga rukongera gutangira',
    actMatch: 'Huza', actMatchHint: 'Kurura buri gisubizo ugishyire ku ijambo gihuye na ryo.',
    actOrder: 'Tondeka', actOrderHint: 'Kurura amakarita (cyangwa ukoreshe imyambi) uyatondeke uko bikwiye.',
    actSort: 'Shyira mu matsinda', actSortHint: 'Kurura buri karita uyishyire mu itsinda ryayo.',
    actFill: 'Uzuza ahabuze', actFillHint: 'Kurura amagambo uyashyire ahabuze.', activity: 'Umwitozo',
    allPlacedCheck: 'Byose byashyizwe — kanda Genzura', allCorrect: 'Ni byiza cyane — byose uko ari {total} ni byo!',
    someCorrect: '{n} kuri {total} ni byo. Kosora ibiri mu mutuku wongere ugenzure.', readyToCheck: 'Witeguye kugenzura',
    placedCount: '{n} kuri {total} byashyizwe', reset: 'Tangira bushya', check: 'Genzura', dropHere: 'Shyira igisubizo hano',
    allGapsRight: 'Ni byiza cyane — ahabuze hose huzuye neza!', someGapsRight: '{n} kuri {total} byuzuye neza. Ongera ugerageze.',
    gapsFilled: '{n} kuri {total} byuzujwe', allWordsUsed: 'Amagambo yose yakoreshejwe', moveUp: 'Zamura', moveDown: 'Manura',
    perfectOrder: 'Bitondetse neza!', inRightPlace: '{n} kuri {total} biri aho bikwiye.', showAnswer: 'Erekana igisubizo',
    matchPairs: 'Huza ibijyanye', putInOrder: 'Tondeka ibi uko bikurikirana', sortGroups: 'Shyira mu matsinda', fillBlanks: 'Uzuza ahabuze',
    true: 'Ni byo', false: 'Si byo',
    examPreparation: 'Kwitegura ikizamini', quiz: 'Isuzumabumenyi', mockExam: "Ikizamini cy'igerageza", revisionNotes: 'Inyandiko zo gusubiramo',
    chapterTest: "Isuzuma ry'umutwe", course: 'Isomo',
    mockInstructions: "Subiza ibibazo byose nk'uri mu kizamini. Ibisobanuro n'aho byavuye mu gitabo bigaragara umaze kohereza.",
    quizInstructions: "Subiza buri kibazo. Ibisobanuro n'aho byavuye mu gitabo bigaragara umaze kohereza.",
    mockDescription: "Ikizamini cy'igerageza cyuzuye — ibibazo {n} ku isomo ryose.", chapterTestDescription: "Isuzuma ry'umutwe — ibibazo {n}.",
    practiceQuestions: "Ibibazo {n} by'imyitozo.",
    source: 'Inkomoko', page: 'urupapuro', learningObjectives: "Intego z'isomo", keyPoints: "Ingingo z'ingenzi", formulas: 'Formula',
    formula: 'Formula', example: 'Urugero', image: 'Ifoto', sourcePages: 'Impapuro byavuyemo',
    definition: 'Igisobanuro', illustration: 'Urugero rworoshye', continued: 'bikomeje',
  },
  sw: {
    tabNotes: 'Maelezo', tabVisuals: 'Michoro', tabKeyPoints: 'Mambo muhimu', tabPractice: 'Mazoezi', tabKeyTerms: 'Istilahi muhimu',
    tabFormulas: 'Fomula', tabExamples: 'Mifano', tabExamTips: 'Vidokezo', tabFlashcards: 'Kadi za kujifunza',
    whatYouWillLearn: 'Utakachojifunza', lessonNotes: 'Maelezo ya somo', keyPointsToRemember: 'Mambo muhimu ya kukumbuka',
    practiceWhatYouLearned: 'Fanya mazoezi ya ulichojifunza', keyTerms: 'Istilahi muhimu', workedExamples: 'Mifano iliyotatuliwa',
    examTips: 'Vidokezo vya mtihani', commonMistakes: 'Makosa ya kawaida', flashcards: 'Kadi za kujifunza', cardsCount: 'Kadi {n}',
    revisionSheet: 'Muhtasari wa marudio', studyGuide: 'Mwongozo wa kujifunza', minRead: 'Dakika {n} za kusoma',
    bookPages: 'Kurasa za kitabu {range}', bookParts: 'Sehemu za kitabu {range}', pageAbbr: 'uk.', partAbbr: 'Sehemu',
    explainMore: 'Eleza zaidi', fromPage: 'Kutoka {page}', walkMeThrough: 'Nieleze hatua kwa hatua',
    askExplainTerm: 'Eleza "{term}" kwa maneno rahisi na mfano wa maisha ya kila siku. Jibu kwa Kiswahili.',
    askWalkThrough: 'Nieleze mfano huu hatua kwa hatua (jibu kwa Kiswahili):',
    answerCaps: 'JIBU', questionCaps: 'SWALI', tapToSeeQuestion: 'Gusa uone swali', tapToReveal: 'Gusa uone jibu',
    knownCount: 'Unazijua {n}', iKnowThis: 'Ninajua hili',
    visualProcess: 'Mchakato', visualCycle: 'Mzunguko', visualComparison: 'Ulinganisho', visualTimeline: 'Mfuatano wa matukio',
    visualConceptMap: 'Ramani ya dhana', visualChart: 'Chati', visual: 'Mchoro', cycleRepeats: 'Kisha mzunguko unajirudia',
    actMatch: 'Oanisha', actMatchHint: 'Buruta kila jibu kwenye istilahi inayolingana nalo.',
    actOrder: 'Panga', actOrderHint: 'Buruta kadi (au tumia mishale) kwa mpangilio sahihi.',
    actSort: 'Weka katika makundi', actSortHint: 'Buruta kila kadi kwenye kundi lake sahihi.',
    actFill: 'Jaza nafasi', actFillHint: 'Buruta maneno kwenye nafasi zilizo wazi.', activity: 'Zoezi',
    allPlacedCheck: 'Yote yamewekwa — bonyeza Hakiki', allCorrect: 'Hongera — yote {total} ni sahihi!',
    someCorrect: '{n} kati ya {total} ni sahihi. Rekebisha yaliyo mekundu kisha hakiki tena.', readyToCheck: 'Tayari kuhakiki',
    placedCount: '{n} kati ya {total} yamewekwa', reset: 'Anza upya', check: 'Hakiki', dropHere: 'Weka jibu hapa',
    allGapsRight: 'Hongera — nafasi zote ziko sahihi!', someGapsRight: 'Nafasi {n} kati ya {total} ni sahihi. Jaribu tena.',
    gapsFilled: 'Nafasi {n} kati ya {total} zimejazwa', allWordsUsed: 'Maneno yote yametumika', moveUp: 'Panda juu', moveDown: 'Shuka chini',
    perfectOrder: 'Mpangilio kamili!', inRightPlace: '{n} kati ya {total} ziko mahali sahihi.', showAnswer: 'Onyesha jibu',
    matchPairs: 'Oanisha jozi', putInOrder: 'Panga kwa mpangilio sahihi', sortGroups: 'Weka katika makundi', fillBlanks: 'Jaza nafasi zilizo wazi',
    true: 'Kweli', false: 'Si kweli',
    examPreparation: 'Maandalizi ya mtihani', quiz: 'Jaribio', mockExam: 'Mtihani wa majaribio', revisionNotes: 'Maelezo ya marudio',
    chapterTest: 'Jaribio la sura', course: 'Kozi',
    mockInstructions: 'Jibu maswali yote kama uko kwenye mtihani. Maelezo na marejeo ya kitabu yataonyeshwa baada ya kuwasilisha.',
    quizInstructions: 'Jibu kila swali. Maelezo na marejeo ya kitabu yataonyeshwa baada ya kuwasilisha.',
    mockDescription: 'Mtihani kamili wa majaribio — maswali {n} ya kozi nzima.', chapterTestDescription: 'Jaribio la sura — maswali {n}.',
    practiceQuestions: 'Maswali {n} ya mazoezi.',
    source: 'Chanzo', page: 'ukurasa', learningObjectives: 'Malengo ya kujifunza', keyPoints: 'Mambo muhimu', formulas: 'Fomula',
    formula: 'Fomula', example: 'Mfano', image: 'Picha', sourcePages: 'Kurasa za chanzo',
    definition: 'Ufafanuzi', illustration: 'Mfano rahisi', continued: 'inaendelea',
  },
};

const LABEL_KEYS = Object.keys(LABELS.en);
const PLACEHOLDER = /\{[a-z]+\}/g;

function placeholdersOf(s) {
  return (String(s).match(PLACEHOLDER) || []).sort().join(',');
}

/** Built-in labels, or null when this language has none. */
function builtInLabels(lang) {
  return LABELS[lang?.code] ? { ...LABELS[lang.code] } : null;
}

/** Labels for any language: built-in, else translated by the AI (English for any key it gets wrong). */
async function translateLabels(lang, completeJson) {
  const builtIn = builtInLabels(lang);
  if (builtIn) return builtIn;
  const raw = await completeJson(`Translate the user-interface labels below from English into ${lang.name}. They label parts of an online lesson (notes, flashcards, quizzes, drag-and-drop activities) for school students.
- Keep every key exactly as it is; translate only the values.
- Keep placeholders such as {n}, {total}, {range}, {page}, {term} exactly as they are.
- Short, natural words a teacher in that language would use. "true"/"false" are the two answers of a True/False question.

Return JSON with the same keys:
${JSON.stringify(LABELS.en, null, 1)}`, { maxTokens: 6000, temperature: 0.1, language: lang });
  const out = { ...LABELS.en };
  for (const k of LABEL_KEYS) {
    const v = raw?.[k];
    if (typeof v === 'string' && v.trim() && placeholdersOf(v) === placeholdersOf(LABELS.en[k])) out[k] = v.trim();
  }
  return out;
}

/** Labels for a job, without calling the AI (English for a language whose labels are not stored yet). */
function labelsFor(job, pages) {
  const lang = languageFor(job, pages);
  const stored = job?.outline?.labels;
  if (stored && typeof stored === 'object' && Object.keys(stored).length) return { ...LABELS.en, ...stored };
  return builtInLabels(lang) || { ...LABELS.en };
}

/** "{n} questions" + { n: 5 } → "5 questions" */
function fill(template, vars = {}) {
  return String(template || '').replace(PLACEHOLDER, m => {
    const k = m.slice(1, -1);
    return vars[k] != null ? String(vars[k]) : m;
  });
}

module.exports = {
  BUILT_IN,
  LABELS,
  normalizeLanguage,
  explicitLanguage,
  detectLanguage,
  detectFromPages,
  languageFor,
  languageRule,
  builtInLabels,
  translateLabels,
  labelsFor,
  fill,
};
