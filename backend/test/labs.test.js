/**
 * Virtual labs: expression language, science models (golden values shared with
 * the Unity C# tests), scenario validation, scoring, lab-token isolation,
 * the AI builder's repair loop and the full HTTP flow
 * (session → attempt → autosave → completion → lesson progress + XP).
 *
 * No network: Firebase token checks and the AI are stubbed.
 */
const { startDb, stopDb, oid, silenceLogs } = require('./helpers/setup');
const test = require('node:test');
const assert = require('node:assert/strict');

process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret';

// protect() tries Firebase first; make that fail fast and offline.
const admin = require('../src/config/firebase');
Object.defineProperty(admin, 'auth', { configurable: true, writable: true, value: () => ({ verifyIdToken: async () => { throw new Error('not a firebase token'); } }) });

const express = require('express');
const expr = require('../src/services/labs/expression');
const catalog = require('../src/services/labs/catalog.json');
const sim = require('../src/services/labs/sim');
const { validateScenario } = require('../src/services/labs/validator');
const { scoreAttempt, gradeResult } = require('../src/services/labs/scoring.service');
const { signLabToken, verifyLabToken } = require('../src/services/labs/token.service');
const { loadSeedDefinitions } = require('../src/services/labs/seed.service');
const generator = require('../src/services/labs/generator.service');
const ai = require('../src/services/course-builder/ai.service');
const { generateToken } = require('../src/utils/jwt.utils');
const User = require('../src/models/User');
const Course = require('../src/models/Course');
const Section = require('../src/models/Section');
const Lesson = require('../src/models/Lesson');
const Enrollment = require('../src/models/Enrollment');
const LabAttempt = require('../src/models/LabAttempt');

const titration = () => JSON.parse(JSON.stringify(require('../src/services/labs/scenarios/chem-titration-hcl-naoh.json')));
const close = (a, b, eps = 1e-3) => assert.ok(Math.abs(a - b) <= eps, `${a} ≉ ${b}`);

let restoreLogs;
let server;
let base;
const originalCompleteJson = ai.completeJson;

test.before(async () => {
  restoreLogs = silenceLogs();
  await startDb();
  const app = express();
  app.use(express.json());
  app.use('/api/labs', require('../src/routes/lab.routes'));
  await new Promise((resolve) => { server = app.listen(0, resolve); });
  base = `http://127.0.0.1:${server.address().port}/api/labs`;
});

test.after(async () => {
  ai.completeJson = originalCompleteJson;
  await new Promise((r) => server.close(r));
  await stopDb();
  restoreLogs();
});

async function api(method, path, { token, body } = {}) {
  const res = await fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, body: await res.json() };
}

// ─── Expression language ──────────────────────────────────────────────────────

test('expressions: precedence, paths, functions, done()', () => {
  const scope = { burette1: { volumeMl: 49.5, filled: true }, titr: { pH: 8.4 }, record: { a: 20.1, b: 0.05 }, $done: new Set(['s1']) };
  assert.equal(expr.evaluate('1 + 2 * 3', scope), 7);
  assert.equal(expr.evaluate('(1 + 2) * 3', scope), 9);
  assert.equal(expr.evaluate('burette1.filled && burette1.volumeMl >= 49', scope), true);
  assert.equal(expr.evaluate('!burette1.filled || titr.pH < 8.2', scope), false);
  assert.equal(expr.evaluate('round(record.a - record.b, 2)', scope), 20.05);
  assert.equal(expr.evaluate('between(titr.pH, 8.2, 10)', scope), true);
  assert.equal(expr.evaluate("done('s1') && !done('s2')", scope), true);
  assert.equal(expr.evaluate('missing.value > 0', scope), false, 'unknown paths read as 0/undefined');
  assert.equal(expr.evaluate('5 / 0', scope), 0, 'no Infinity');
  assert.equal(expr.evaluate("'pink' == 'pink'", scope), true);
  assert.equal(expr.evaluate('-2 * -3', scope), 6);
});

test('expressions: rejects anything outside the grammar', () => {
  for (const bad of ['', 'a +', 'foo(1)', 'a = 1', 'a[0]', 'constructor.constructor("x")()', "done(x)", '1..2', 'a.', '"open', 'a ? b : c', 'x'.repeat(401)]) {
    assert.throws(() => expr.parse(bad), expr.ExprError, bad);
  }
  assert.deepEqual(expr.references("a.b > 1 && done('s3') || max(c.d, 2)"), { paths: ['a.b', 'c.d'], steps: ['s3'] });
  // No prototype access through paths.
  assert.equal(expr.evaluate('x.constructor', { x: {} }), undefined);
});

// ─── Science (golden values — keep identical to labs-unity Tests/SimTests.cs) ─

test('science: acid–base titration curve', () => {
  const t = (acid, v) => sim.titration({ acid, acidConc: 0.1, acidVolumeMl: 25, baseConc: 0.125, baseAddedMl: v });
  close(t('HCl', 0).pH, 1.000);
  close(t('HCl', 10).pH, 1.447);
  close(t('HCl', 20).pH, 7.000);
  close(t('HCl', 20.1).pH, 10.443);
  close(t('HCl', 25).pH, 12.097);
  close(t('HCl', 0).equivalenceVolumeMl, 20.0);
  close(t('CH3COOH', 0).pH, 2.875);
  close(t('CH3COOH', 10).pH, 4.745); // half-equivalence: pH = pKa
  close(t('CH3COOH', 20).pH, 8.745);
  assert.equal(sim.indicatorColorIndex('phenolphthalein', 7), 0);
  assert.equal(sim.indicatorColorIndex('phenolphthalein', 11), 1);
  close(sim.indicatorColorIndex('phenolphthalein', 9.1), 0.5);
});

test('science: pendulum and circuits', () => {
  close(sim.pendulumPeriod({ lengthM: 0.8 }).theoreticalPeriodS, 1.7946);
  close(sim.pendulumPeriod({ lengthM: 0.8, amplitudeDeg: 5 }).periodS, 1.7954);
  const c = sim.seriesCircuit({ voltageV: 6, resistorsOhm: [47] });
  close(c.currentA, 0.12766);
  close(c.powerW, 0.76596);
  close(sim.parallel([100, 100]), 50);
  assert.equal(sim.seriesCircuit({ voltageV: 6, resistorsOhm: [] }).shortCircuit, true);
});

// ─── Validation ───────────────────────────────────────────────────────────────

test('all built-in labs are valid', () => {
  const defs = loadSeedDefinitions();
  assert.ok(defs.length >= 3);
  for (const d of defs) assert.equal(validateScenario(d).ok, true, d.id);
});

test('validator catches broken labs with useful messages', () => {
  const s = titration();
  s.equipment.push({ id: 'burette1', type: 'burette', slot: 'nowhere' });
  s.steps[0].expect = { intent: 'Pour', target: 'goggles1' };
  s.steps[1].until = "flask1.flavour == 'sweet'";
  s.steps[2].until = "done('conc')";
  s.hazards.push({ id: 'h', when: 'burette1.volumeMl >', message: 'x' });
  delete s.randomize;
  s.results.forEach((r) => delete r.expectedExpr);
  s.results[0].expected = 25; // wrong chemistry: the titre is 20.00 cm³
  s.scoring.safety = 30;
  const { ok, errors } = validateScenario(s);
  assert.equal(ok, false);
  const has = (re) => assert.ok(errors.some((e) => re.test(e)), `missing ${re} in\n${errors.join('\n')}`);
  has(/duplicate id "burette1"/);
  has(/slot "nowhere" does not exist/);
  has(/goggles does not support Pour/);
  has(/unknown value "flask1.flavour"/);
  has(/done\('conc'\) must refer to an earlier step/);
  has(/hazards.h: Unexpected end/);
  has(/expected 25 but the chemistry gives 20.00/);
  has(/must add up to 100/);

  // Randomized labs: a wrong formula for the expected titre is caught at the range extremes.
  const r = titration();
  r.results[0].expectedExpr = 'flask1.conc * 30 / 0.125';
  r.results[1].expectedExpr = 'flask1.nope';
  const bad = validateScenario(r).errors;
  assert.ok(bad.some((e) => /with randomized values/.test(e)), bad.join(' | '));
  assert.ok(bad.some((e) => /"flask1.nope" is not a numeric equipment setting/.test(e)));
});

// ─── Scoring ──────────────────────────────────────────────────────────────────

test('scoring: perfect run, sloppy run, unsafe run', () => {
  const def = validateScenario(titration()).value;
  const all = def.steps.map((s) => s.id);
  const perfect = scoreAttempt(def, { completedSteps: all, records: { titre: 20.0, hclConc: 0.1 }, checkpoints: [{ stepId: 'why', correct: true }] });
  assert.deepEqual(perfect.score, { accuracy: 100, procedure: 100, safety: 100, total: 100 });
  assert.equal(perfect.passed, true);

  const sloppy = scoreAttempt(def, { completedSteps: all, records: { titre: 20.5, hclConc: 0.1025 }, checkpoints: [{ stepId: 'why', correct: false }], hintsUsed: 3 });
  assert.ok(sloppy.score.accuracy < 100 && sloppy.score.accuracy > 0);
  assert.equal(sloppy.score.procedure, Math.round(((def.steps.reduce((s, x) => s + x.points, 0) - 10) / def.steps.reduce((s, x) => s + x.points, 0)) * 100) - 6);

  const unsafe = scoreAttempt(def, { completedSteps: all, records: { titre: 20.0, hclConc: 0.1 }, checkpoints: [{ stepId: 'why', correct: true }], hazardsTriggered: [{ id: 'noGoggles' }, { id: 'noGoggles' }, { id: 'overshoot' }] });
  assert.equal(unsafe.score.safety, 75, 'each hazard counts once');

  const unfinished = scoreAttempt(def, { completedSteps: all.slice(0, 3) });
  assert.equal(unfinished.passed, false);
  assert.equal(gradeResult(20.3, 20, 1.5), 100);
  assert.equal(gradeResult(21, 20, 1.5), 0);
});

// ─── Tokens ───────────────────────────────────────────────────────────────────

test('new values every try: variants are picked in range, applied and tamper-proof', () => {
  const { pickVariant, applyVariant } = require('../src/services/labs/variant');
  const def = loadSeedDefinitions().find((d) => d.id === 'phys-ohms-law-two-readings');
  const seen = new Set();
  for (let i = 0; i < 40; i++) {
    const v = pickVariant(def);
    assert.ok([47, 68, 100, 150, 220].includes(v.r1.ohms));
    seen.add(v.r1.ohms);
    const applied = applyVariant(def, v);
    assert.equal(applied.equipment.find((e) => e.id === 'r1').label, `Resistor ${v.r1.ohms} Ω`);
    assert.equal(applied.results.find((r) => r.key === 'resistance').expected, v.r1.ohms);
    assert.equal(validateScenario(applied).ok, true, 'applied definitions stay valid');
  }
  assert.ok(seen.size >= 3, 'values really change between tries');
  // Values outside the declared rules are ignored (defaults used).
  const hacked = applyVariant(def, { r1: { ohms: 5 }, psu: { maxVoltage: 99 } });
  assert.equal(hacked.equipment.find((e) => e.id === 'r1').init.ohms, 100);
  assert.equal(hacked.equipment.find((e) => e.id === 'psu').init.maxVoltage, 12);
  // Re-applying keeps working (templates are preserved).
  assert.equal(applyVariant(applyVariant(def, { r1: { ohms: 47 } }), { r1: { ohms: 220 } }).equipment.find((e) => e.id === 'r1').label, 'Resistor 220 Ω');
  // Randomized ranges are science-checked at both extremes.
  const tooMuch = { ...loadSeedDefinitions().find((d) => d.id === 'chem-titration-hcl-naoh') };
  tooMuch.randomize = [{ path: 'flask1.conc', min: 0.1, max: 0.4 }];
  assert.ok(validateScenario(tooMuch).errors.some((e) => /burette only holds/.test(e)));
});

test('lab tokens are not account logins (and vice versa)', () => {
  const lab = signLabToken({ userId: oid() });
  assert.equal(verifyLabToken(lab).scope, 'lab');
  const { verifyToken } = require('../src/utils/jwt.utils');
  assert.throws(() => verifyToken(lab), 'protect() must reject lab tokens');
  assert.throws(() => verifyLabToken(generateToken({ id: String(oid()) })));
});

// ─── AI builder ───────────────────────────────────────────────────────────────

test('AI builder: subject routing and repair loop', async () => {
  assert.equal(generator.labSubjectFor('Titration of hydrochloric acid with sodium hydroxide in chemistry'), 'chemistry');
  assert.equal(generator.labSubjectFor('Configuring firewall rules against phishing'), 'cybersecurity');
  assert.equal(generator.labSubjectFor('Subnetting an IP address'), 'networking');
  assert.equal(generator.labSubjectFor('The history of Rwanda'), null);

  const good = titration();
  const broken = { ...titration(), scoring: { accuracy: 50, procedure: 50, safety: 50 } };
  const prompts = [];
  ai.completeJson = async (prompt) => { prompts.push(prompt); return prompts.length === 1 ? broken : good; };
  const out = await generator.generateScenario({ title: 'Titration', notes: 'Chemistry titration of HCl with NaOH using a burette.' });
  assert.equal(out.ok, true, out.errors.join('\n'));
  assert.equal(out.rounds, 2);
  assert.match(prompts[1], /PREVIOUS ANSWER WAS INVALID[\s\S]*must add up to 100/);

  const none = await generator.generateScenario({ title: 'Poetry', notes: 'Rhymes and metre' });
  assert.equal(none.ok, false);
});

// ─── HTTP flow ────────────────────────────────────────────────────────────────

test('HTTP: student plays a lab from a lesson; teacher authoring is protected', async () => {
  const student = await User.create({ fullName: 'Aline Student', email: 'aline@test.rw', password: 'secret123', role: 'student', isActive: true });
  const teacher = await User.create({ fullName: 'Teacher', email: 't@test.rw', password: 'secret123', role: 'instructor', isActive: true });
  const sTok = generateToken({ id: String(student._id) });
  const tTok = generateToken({ id: String(teacher._id) });
  const course = await Course.create({ title: 'Chemistry S4', description: 'Chem', createdBy: teacher._id, price: 0, duration: 10, level: 'beginner' });
  const section = await Section.create({ courseId: course._id, title: 'Acids', order: 0 });
  const lesson = await Lesson.create({ courseId: course._id, sectionId: section._id, title: 'Titration', order: 0 });
  await Lesson.create({ courseId: course._id, sectionId: section._id, title: 'Salts', order: 1 });
  await Enrollment.create({ userId: student._id, courseId: course._id });

  // Catalog is public, scenarios need a login and get seeded on first list.
  assert.equal((await api('GET', '/catalog')).status, 200);
  assert.equal((await api('GET', '/scenarios')).status, 401);
  const list = await api('GET', '/scenarios', { token: sTok });
  assert.equal(list.status, 200);
  const card = list.body.data.find((s) => s.slug === 'chem-titration-hcl-naoh');
  assert.ok(card && card.stepCount === 13);

  // Students cannot author; teachers attach the lab to the lesson.
  assert.equal((await api('PUT', `/lessons/${lesson._id}/lab`, { token: sTok, body: { scenarioId: card.id } })).status, 403);
  assert.equal((await api('PUT', `/lessons/${lesson._id}/lab`, { token: tTok, body: { scenarioId: card.slug, required: true } })).status, 200);

  // Without a hosted web build there is no web link (never a dead URL).
  delete process.env.LAB_WEB_URL;
  const noWeb = await api('POST', '/session', { token: sTok, body: { scenarioId: card.id } });
  assert.equal(noWeb.body.data.webUrl, null);
  process.env.LAB_WEB_URL = 'https://ech-labs.web.app/';

  // Flutter asks for a session → lab token for Unity.
  const session = await api('POST', '/session', { token: sTok, body: { scenarioId: card.id, lessonId: String(lesson._id) } });
  assert.equal(session.status, 200);
  const labTok = session.body.data.labToken;
  assert.match(session.body.data.webUrl, /^https:\/\/ech-labs\.web\.app\/index\.html#token=/);
  // ".../lab#..." would open the main web app (login screen): the link always names the page.
  for (const [base, page] of [['https://app.example.com/lab', 'https://app.example.com/lab/index.html#'], ['https://app.example.com/lab/index.html', 'https://app.example.com/lab/index.html#']]) {
    process.env.LAB_WEB_URL = base;
    const s = await api('POST', '/session', { token: sTok, body: { scenarioId: card.id } });
    assert.ok(s.body.data.webUrl.startsWith(page), `${base} → ${s.body.data.webUrl}`);
  }
  process.env.LAB_WEB_URL = 'https://ech-labs.web.app/';
  assert.equal((await api('POST', '/session', { token: labTok, body: { scenarioId: card.id } })).status, 401, 'lab token cannot mint sessions');

  // Unity downloads the definition and starts an attempt with the lab token.
  const scenario = await api('GET', `/scenarios/${card.slug}`, { token: labTok });
  assert.equal(scenario.body.data.definition.steps[0].id, 'ppe1');
  // New values every try: this session's unknown acid concentration is baked into the definition.
  const served = scenario.body.data.definition;
  assert.equal(served.variantApplied, true);
  const conc = served.equipment.find((e) => e.id === 'flask1').init.conc;
  assert.ok(conc >= 0.08 && conc <= 0.12);
  const exp = Object.fromEntries(served.results.map((r) => [r.key, r.expected]));
  assert.ok(Math.abs(exp.titre - conc * 25 / 0.125) < 1e-6 && exp.hclConc === conc);
  const clientId = '8a6f1c2e-1111-4222-8333-123456789abc';
  const started = await api('POST', '/attempts', { token: labTok, body: { clientId, platform: 'android', mode: 'cardboard', qualityTier: 'low' } });
  assert.equal(started.status, 201);
  assert.equal(started.body.data.lessonId, String(lesson._id));
  assert.equal((await api('POST', '/attempts', { token: labTok, body: { clientId } })).status, 200, 'idempotent for offline retries');

  // Autosave with junk mixed in: unknown steps/records/hazards are dropped; correctness is decided server-side.
  const steps = scenario.body.data.definition.steps.map((s) => s.id);
  const saved = await api('PATCH', `/attempts/${clientId}`, { token: labTok, body: { completedSteps: [...steps.slice(0, 4), 'hacked'], records: { titre: 20.0, evil: 1 }, checkpoints: [{ stepId: 'why', choice: 2, correct: true }], hazardsTriggered: [{ id: 'nope' }] } });
  assert.equal(saved.status, 200);
  assert.deepEqual(saved.body.data.attempt.completedSteps, steps.slice(0, 4));
  assert.deepEqual(saved.body.data.attempt.records, { titre: 20.0 });
  assert.equal(saved.body.data.attempt.checkpoints[0].correct, false, 'client claim of correct is ignored');

  // Finish the lab.
  const done = await api('PATCH', `/attempts/${clientId}`, { token: labTok, body: { completedSteps: steps, records: { initialReading: 0.5, finalReading: 0.5 + exp.titre, titre: exp.titre, hclConc: exp.hclConc }, checkpoints: [{ stepId: 'why', choice: 0 }], durationSec: 900, complete: true } });
  assert.equal(done.status, 200);
  const outcome = done.body.data.outcome;
  assert.equal(outcome.passed, true);
  assert.equal(outcome.score.total, 100);
  assert.equal(outcome.xpAwarded, 150);
  assert.ok(outcome.newBadges.includes('first-experiment') && outcome.newBadges.includes('safety-champion'));
  assert.equal(outcome.lesson.updated, true);
  assert.equal(outcome.lesson.progress, 50);

  const enrollment = await Enrollment.findOne({ userId: student._id, courseId: course._id });
  assert.deepEqual(enrollment.completedLessons.map(String), [String(lesson._id)]);

  // A second pass gives no extra XP.
  const clientId2 = '8a6f1c2e-2222-4222-8333-123456789abc';
  await api('POST', '/attempts', { token: labTok, body: { clientId: clientId2 } });
  const again = await api('PATCH', `/attempts/${clientId2}`, { token: labTok, body: { completedSteps: steps, records: { titre: exp.titre, hclConc: exp.hclConc }, checkpoints: [{ stepId: 'why', choice: 0 }], complete: true } });
  assert.equal(again.body.data.outcome.xpAwarded, 0);
  assert.equal(again.body.data.outcome.score.accuracy, 100, 'graded against the values this attempt got');
  assert.deepEqual((await LabAttempt.findOne({ clientId: clientId2 })).variant, { flask1: { conc } });

  const summary = await api('GET', '/me/summary', { token: sTok });
  assert.equal(summary.body.data.xp, 150);
  assert.deepEqual(summary.body.data.scenarios[card.id], { best: 100, passed: true, attempts: 2 });

  // Rooms list their activities from Beginner to Expert, with hint counts for the UI.
  const room = await api('GET', '/scenarios?environment=ChemLab', { token: sTok });
  const levels = room.body.data.map((s) => s.difficulty);
  assert.deepEqual(levels, [...levels].sort((a, b) => a - b));
  assert.ok(levels[0] === 1 && levels[levels.length - 1] === 5);
  assert.ok(room.body.data.every((s) => s.environment === 'ChemLab' && s.hintCount >= 0 && Array.isArray(s.objectives)));
  assert.equal(summary.body.data.bySubject.chemistry.passed, 1);
  assert.equal(await LabAttempt.countDocuments({ userId: student._id }), 2);
});

test('HTTP: headset pairing hands over a lab token exactly once', async () => {
  const student = await User.create({ fullName: 'VR Student', email: 'vr@test.rw', password: 'secret123', role: 'student', isActive: true });
  const sTok = generateToken({ id: String(student._id) });
  const start = await api('POST', '/pair/start', { body: { deviceName: 'Meta Quest 3' } });
  assert.equal(start.status, 201);
  assert.match(start.body.data.code, /^\d{6}$/);
  const secret = start.body.data.deviceSecret;
  assert.equal((await api('POST', '/pair/poll', { body: { deviceSecret: secret } })).body.data.status, 'pending');
  assert.equal((await api('POST', '/pair/confirm', { token: sTok, body: { code: '000000x' } })).status, 404);
  assert.equal((await api('POST', '/pair/confirm', { token: sTok, body: { code: start.body.data.code, scenarioId: 'phys-pendulum' } })).status, 200);
  const paired = await api('POST', '/pair/poll', { body: { deviceSecret: secret } });
  assert.equal(paired.body.data.status, 'paired');
  assert.equal(verifyLabToken(paired.body.data.labToken).sub, String(student._id));
  assert.equal((await api('POST', '/pair/poll', { body: { deviceSecret: secret } })).status, 410);
});

// ─── Student "My experiments" ─────────────────────────────────────────────────

const projects = require('../src/services/labs/project.service');

const circuitProject = () => ({
  title: 'Does a bigger resistor mean less current?',
  environment: 'PhysicsLab',
  aim: 'Find how resistance affects current',
  hypothesis: 'More resistance, less current',
  equipment: [
    { id: 'psu', type: 'power_supply', init: { maxVoltage: 12 } }, { id: 'board', type: 'breadboard' },
    { id: 'r1', type: 'resistor', init: { ohms: 100 } }, { id: 'amm', type: 'ammeter' },
  ],
  steps: [
    { kind: 'action', target: 'r1', action: 'connect', into: 'board' },
    { kind: 'action', target: 'amm', action: 'connect', into: 'board' },
    { kind: 'action', target: 'psu', action: 'on' },
    { kind: 'action', target: 'psu', action: 'volts', value: 9 },
    { kind: 'measure', label: 'Current', unit: 'A', reading: { item: 'amm', key: 'reading' } },
    { kind: 'calc', label: 'Resistance', unit: 'Ω', a: 9, op: '/', b: 'r5' },
    { kind: 'checkpoint', prompt: 'Was your hypothesis right?', choices: ['Yes', 'No'], answerIndex: 0 },
  ],
});

test('projects: student specs compile into valid labs; every built-in lab can be remixed', () => {
  const out = projects.compileProject(circuitProject());
  assert.ok(out.ok, JSON.stringify(out.errors));
  const def = out.scenario;
  assert.equal(def.xp, 0);
  assert.deepEqual(Object.keys(def.variables), ['circ']);
  assert.ok(def.hazards.some((h) => h.id === 'short'));
  const volts = def.steps[3];
  assert.deepEqual(volts.expect, { intent: 'Rotate', target: 'psu', value: { min: 8.9, max: 9.1 } });
  assert.equal(volts.until, 'between(psu.voltageV, 8.9, 9.1)');
  assert.equal(def.steps[5].record.truth, '9 / record.r5');
  // A bench slot holds one large item, or up to 4 small ones (resistor + ammeter share here).
  const bySlot = {};
  for (const e of def.equipment) (bySlot[e.slot] = bySlot[e.slot] || []).push(e.type);
  for (const types of Object.values(bySlot)) {
    assert.ok(types.length <= 4);
    if (types.length > 1) assert.ok(types.every((t) => catalog.equipment[t].small), types.join(','));
  }

  // Code projects: each line becomes a terminal button; quotes are handled.
  const code = projects.compileProject({ title: 'Hello', environment: 'CodingBench', equipment: [{ id: 'ws', type: 'workstation' }], steps: [{ kind: 'action', target: 'ws', action: 'cmd', command: "print('hi')", output: 'hi' }] });
  assert.ok(code.ok, JSON.stringify(code.errors));
  assert.equal(code.scenario.steps[0].until, 'ws.lastCommand == "print(\'hi\')"');
  assert.deepEqual(code.scenario.equipment[0].init.commands, ["print('hi')"]);

  // Friendly errors, not crashes.
  const bad = projects.compileProject({ title: 'x', environment: 'PhysicsLab', equipment: [{ type: 'microscope' }], steps: [{ kind: 'calc', label: 'R', a: 'nope', op: '/', b: 2 }] });
  assert.equal(bad.ok, false);
  assert.ok(bad.errors.some((e) => /title/.test(e)) && bad.errors.some((e) => /not available/.test(e)) && bad.errors.some((e) => /calculation/.test(e)));

  for (const d of loadSeedDefinitions()) {
    const r = projects.compileProject(projects.specFromScenario(d));
    assert.ok(r.ok, `${d.id}: ${(r.errors || []).join('; ')}`);
    assert.equal(r.scenario.steps.length, d.steps.length, d.id);
  }
});

test('inventory: every stocked item is in the catalog, usable in the builder and in open labs', () => {
  const inventory = require('../src/services/labs/inventory');
  const project = require('../src/services/labs/project.service');
  for (const env of ['ChemLab', 'BioLab', 'PhysicsLab', 'NursingLab']) {
    const room = catalog.environments[env];
    assert.ok(room.slots.includes('store.cupboard'), `${env} has a store cupboard`);
    assert.ok(room.store.length >= 90, `${env} stocks ${room.store.length} items`);
    for (const type of room.store) {
      const def = catalog.equipment[type];
      assert.ok(def && def.title && def.section && def.desc, `${type} is described`);
      const kit = project.KIT[type];
      assert.ok(kit && kit.actions.length, `${type} has actions`);
      for (const a of kit.actions) assert.ok(def.intents.includes(a.intent), `${type}: ${a.intent}`);
    }
    const open = project.openLab(env);
    assert.ok(open.ok, JSON.stringify(open.errors));
    assert.equal(open.scenario.mode, 'free');
    assert.equal(open.scenario.steps.length, 0);
  }
  assert.ok(inventory.ITEMS.length >= 250);
  assert.equal(catalog.environments.NursingLab.subjects[0], 'nursing');
  // A guided nursing project with readings from the patient compiles.
  const r = project.compileProject({
    title: 'Observations on a septic patient', environment: 'NursingLab',
    equipment: [{ type: 'patient_manikin', init: { condition: 'sepsis' } }, { type: 'pulse_oximeter' }, { type: 'hand_rub' }],
    steps: [
      { kind: 'action', target: 'handrub1', action: 'use' },
      { kind: 'action', target: 'pulseoximeter1', action: 'use', into: 'patientmanikin1' },
      { kind: 'measure', label: 'SpO2', unit: '%', reading: { item: 'pulseoximeter1', key: 'reading' } },
      { kind: 'measure', label: 'NEWS2', reading: { item: 'patientmanikin1', key: 'news2' } },
    ],
  });
  assert.ok(r.ok, JSON.stringify(r.errors));
  assert.ok(r.scenario.equipment.some((e) => e.type === 'store_cupboard' && e.slot === 'store.cupboard'));
  // Free mode without steps is valid; guided without steps is not.
  assert.equal(validateScenario({ ...r.scenario, steps: [] }).ok, false);
  assert.equal(validateScenario({ ...r.scenario, mode: 'free', steps: [] }).ok, true);
});

test('HTTP: open lab — walk in, take from the cupboard, keep a notebook, finish', async () => {
  const st = await User.create({ fullName: 'Nurse', email: 'nurse@test.rw', password: 'secret123', role: 'student', isActive: true });
  const tok = generateToken({ id: String(st._id) });
  assert.equal((await api('POST', '/projects/open', { token: tok, body: { environment: 'CyberSOC' } })).status, 400);
  const opened = await api('POST', '/projects/open', { token: tok, body: { environment: 'NursingLab' } });
  assert.equal(opened.status, 200, JSON.stringify(opened.body));
  const again = await api('POST', '/projects/open', { token: tok, body: { environment: 'NursingLab' } });
  assert.equal(again.body.data.id, opened.body.data.id, 'one open lab per room');
  assert.equal((await api('GET', '/projects', { token: tok })).body.data.length, 0, 'open labs are not listed as experiments');

  const session = await api('POST', '/session', { token: tok, body: { scenarioId: opened.body.data.id } });
  assert.equal(session.status, 200);
  const labTok = session.body.data.labToken;
  const def = (await api('GET', `/scenarios/${opened.body.data.id}`, { token: labTok })).body.data.definition;
  assert.equal(def.mode, 'free');
  const clientId = '9b6f1c2e-3333-4333-8333-123456789abc';
  assert.equal((await api('POST', '/attempts', { token: labTok, body: { clientId } })).status, 201);
  const notebook = {
    taken: [{ id: 'patient_manikin1', type: 'patient_manikin', t: 3 }, { id: 'pulse_oximeter1', type: 'pulse_oximeter', t: 9 }],
    readings: [{ label: 'SpO2', unit: '%', value: 91, truth: 91, ok: true, item: 'pulse_oximeter1', key: 'reading', t: 30 }, { label: 'HR', unit: '/min', value: 80, truth: 118, ok: false, t: 40 }],
    notes: [{ text: 'Patient is warm and flushed. <script>', t: 50 }],
    safety: [{ id: 'handHygiene', message: 'Clean your hands before touching the patient.', t: 8 }],
    conclusion: 'NEWS2 is high — escalate to the doctor now.',
    junk: { a: 1 },
  };
  const done = await api('PATCH', `/attempts/${clientId}`, { token: labTok, body: { notebook, complete: true } });
  assert.equal(done.status, 200, JSON.stringify(done.body));
  const saved = await LabAttempt.findOne({ clientId });
  assert.equal(saved.notebook.readings.length, 2);
  assert.equal(saved.notebook.junk, undefined);
  const sc = done.body.data.outcome.score;
  assert.equal(sc.accuracy, 50);
  assert.equal(sc.procedure, 100);
  assert.equal(sc.safety, 85);
});

test('HTTP: a student builds, runs, shares and deletes their own experiment', async () => {
  const s1 = await User.create({ fullName: 'Inventor', email: 'inv@test.rw', password: 'secret123', role: 'student', isActive: true });
  const s2 = await User.create({ fullName: 'Other', email: 'other@test.rw', password: 'secret123', role: 'student', isActive: true });
  const adm = await User.create({ fullName: 'Admin', email: 'adm@test.rw', password: 'secret123', role: 'admin', isActive: true });
  const t1 = generateToken({ id: String(s1._id) });
  const t2 = generateToken({ id: String(s2._id) });
  const tA = generateToken({ id: String(adm._id) });

  const kit = await api('GET', '/projects/kit', { token: t1 });
  assert.equal(kit.status, 200);
  assert.ok(kit.body.data.rooms.ChemLab.items.some((i) => i.type === 'burette' && i.readings.length));
  assert.equal(kit.body.data.rooms.PhysicsLab.items[0].actions[0].until, undefined, 'expressions stay on the server');

  const bad = await api('POST', '/projects', { token: t1, body: { spec: { title: 'x', environment: 'PhysicsLab', equipment: [], steps: [] } } });
  assert.equal(bad.status, 422);
  const created = await api('POST', '/projects', { token: t1, body: { spec: circuitProject() } });
  assert.equal(created.status, 201, JSON.stringify(created.body));
  const id = created.body.data.id;

  // Private: not in the public list, not visible to another student, but the author can run it.
  const pub = await api('GET', '/scenarios', { token: t2 });
  assert.ok(!pub.body.data.some((s) => s.id === id));
  assert.equal((await api('POST', '/session', { token: t2, body: { scenarioId: id } })).status, 404);
  assert.equal((await api('GET', `/projects/${id}`, { token: t2 })).status, 403);
  const session = await api('POST', '/session', { token: t1, body: { scenarioId: id } });
  assert.equal(session.status, 200);
  const labTok = session.body.data.labToken;
  const def = (await api('GET', `/scenarios/${id}`, { token: labTok })).body.data.definition;
  const clientId = '9b6f1c2e-2222-4222-8333-123456789abc';
  assert.equal((await api('POST', '/attempts', { token: labTok, body: { clientId } })).status, 201);
  const done = await api('PATCH', `/attempts/${clientId}`, { token: labTok, body: { completedSteps: def.steps.map((s) => s.id), records: { r5: 0.09, r6: 100 }, checkpoints: [{ stepId: 's7', choice: 0 }], complete: true } });
  assert.equal(done.status, 200);
  assert.equal(done.body.data.outcome.passed, true);
  assert.equal(done.body.data.outcome.xpAwarded, 0, 'no XP farming with your own labs');
  assert.deepEqual(done.body.data.outcome.newBadges, ['lab-inventor']);

  // Edit (recompiles, same slug), list with best score, conclusion.
  const spec = { ...circuitProject(), title: 'Resistance vs current (v2)' };
  const upd = await api('PUT', `/projects/${id}`, { token: t1, body: { spec } });
  assert.equal(upd.status, 200);
  assert.equal(upd.body.data.version, 2);
  assert.equal((await api('PATCH', `/projects/${id}/conclusion`, { token: t1, body: { conclusion: 'Current fell as R rose.' } })).status, 200);
  const mine = await api('GET', '/projects', { token: t1 });
  assert.equal(mine.body.data.length, 1);
  assert.equal(mine.body.data[0].best.passed, true);
  assert.equal(mine.body.data[0].conclusion, 'Current fell as R rose.');
  assert.equal((await api('GET', '/projects', { token: t2 })).body.data.length, 0);

  // Share → teacher review → published for everyone (with XP for others).
  assert.equal((await api('POST', `/projects/${id}/share`, { token: t1 })).body.data.status, 'review');
  assert.equal((await api('POST', `/scenarios/${id}/status`, { token: tA, body: { status: 'published' } })).status, 200);
  const pub2 = await api('GET', '/scenarios', { token: t2 });
  const card = pub2.body.data.find((s) => s.id === id);
  assert.ok(card && card.xp === 60 && card.source === 'student');

  // Remix a built-in lab into a new project.
  const remix = await api('GET', '/projects/remix/phys-ohms-law', { token: t2 });
  assert.equal(remix.status, 200);
  const copy = await api('POST', '/projects', { token: t2, body: { spec: remix.body.data.spec, remixOf: remix.body.data.remixOf } });
  assert.equal(copy.status, 201, JSON.stringify(copy.body));
  assert.match(copy.body.data.slug, /^my-my-version-of-ohm/);

  // Delete = archive; it leaves the list.
  assert.equal((await api('DELETE', `/projects/${copy.body.data.id}`, { token: t1 })).status, 403);
  assert.equal((await api('DELETE', `/projects/${copy.body.data.id}`, { token: t2 })).status, 200);
  assert.equal((await api('GET', '/projects', { token: t2 })).body.data.length, 0);
});

test('builder: glassware goes into other containers, pours reach store glassware and burettes, and can be emptied', () => {
  const projects = require('../src/services/labs/project.service');
  const out = projects.compileProject({
    title: 'Warming a tube in hot water', environment: 'ChemLab',
    equipment: [
      { id: 'b', type: 'beaker', init: { solution: 'water', volume: 150, temperature: 80 } }, { id: 't', type: 'test_tube', init: { solution: 'water', volume: 10 } },
      { id: 'b2', type: 'beaker_100' }, { id: 'bur', type: 'burette' }, { id: 'jar', type: 'solid_jar' },
    ],
    steps: [
      { kind: 'action', target: 't', action: 'place', into: 'b' },
      { kind: 'action', target: 'b', action: 'pour', into: 'b2' },
      { kind: 'action', target: 'b2', action: 'pour', into: 'bur' },
      { kind: 'action', target: 'jar', action: 'add', into: 'b2' },
      { kind: 'action', target: 'b2', action: 'empty' },
    ],
  });
  assert.ok(out.ok, JSON.stringify(out.errors));
  assert.deepEqual(out.scenario.steps[0].expect, { intent: 'Grab', target: 't', into: 'b' });
  assert.deepEqual(out.scenario.steps[4].expect, { intent: 'Empty', target: 'b2' });
  assert.equal(out.scenario.steps[4].until, 'b2.volumeMl == 0');
  assert.ok(catalog.intents.includes('Move') && catalog.intents.includes('Empty'));
});
