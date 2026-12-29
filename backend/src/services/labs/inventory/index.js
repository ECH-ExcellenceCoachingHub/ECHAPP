/**
 * The lab inventory: everything stocked in the store cupboards of the science
 * and nursing labs, as plain data (see dsl.js).
 *
 *  - ITEMS        every new item (by type)
 *  - EXISTING     cupboard placement of the original equipment (logic in Unity already)
 *  - catalogEntry(item)   the catalog.json equipment entry for an item
 *  - kitEntry(item)       guided-builder entry (place, params, actions, readings)
 *  - storeFor(env)        types stocked in a room's cupboard, in shelf order
 *
 * tools/labs/gen-catalog.js writes catalog.json from this module.
 */
const { ARCH, num, sel } = require('./dsl');
const general = require('./general');
const { EMPTY, SOLUTIONS } = require('./chemicals');

const { C, B, P, N } = general;
const LISTS = [general.ITEMS, require('./chemistry').ITEMS, require('./biology').ITEMS, require('./physics').ITEMS, require('./nursing').ITEMS];
const ITEMS = LISTS.flat();
const BY_TYPE = new Map();
for (const it of ITEMS) {
  if (BY_TYPE.has(it.type)) throw new Error(`inventory: duplicate type ${it.type}`);
  if (general.EXISTING[it.type]) throw new Error(`inventory: ${it.type} already exists`);
  if (!ARCH[it.arch]) throw new Error(`inventory: ${it.type} has unknown archetype ${it.arch}`);
  BY_TYPE.set(it.type, it);
}

/** Rooms with a store cupboard, and their shelf order. */
const STORE_ROOMS = [C, B, P, N];
const SECTION_ORDER = [
  'Safety & PPE', 'Infection control', 'Patient care', 'Vital signs', 'Medication', 'Injections & IV', 'Wound care', 'Respiratory', 'Emergency', 'Diagnostics', 'Mobility',
  'Glassware', 'Measuring', 'Solutions', 'Solids', 'Indicators & test reagents', 'Heating', 'Separation', 'Gas & reactions', 'Electrochemistry', 'Analysis', 'Clamps & supports',
  'Microscopy', 'Microbiology', 'Plants', 'Physiology', 'Ecology', 'Specimens & dissection', 'Molecular biology',
  'Electricity', 'Components', 'Meters', 'Mechanics & forces', 'Waves & sound', 'Light & optics', 'Magnetism', 'Thermal physics', 'Gases & pressure', 'Electrostatics', 'Radioactivity',
  'Safety equipment',
];
const sectionRank = (s) => { const i = SECTION_ORDER.indexOf(s); return i === -1 ? SECTION_ORDER.length : i; };

// ─── Catalog entries ─────────────────────────────────────────────────────────

const isVessel = (it) => it.arch === 'vessel';
/** Default settings for a container: what it holds, how much (≤ its capacity), how warm. */
function vesselParams(it) {
  const cap = it.capacityMl || 250;
  const def = it.init && it.init.volume != null ? it.init.volume : Math.round(cap * 0.4);
  return [
    sel('solution', 'Contains', [EMPTY, ...SOLUTIONS], (it.init && it.init.solution) || 'empty'),
    num('conc', 'Concentration', 'mol/dm³', 0.01, 2, 0.1, 0.01),
    num('volume', 'Volume', 'mL', 0, cap, Math.min(def, cap), cap <= 25 ? 0.5 : 1),
    num('temperature', 'Starting temperature', '°C', 0, 90, 20, 1),
  ];
}
function paramsOf(it) {
  if (it.params) return it.params;
  if (isVessel(it) && !(it.sim && (it.sim.filter || it.sim.membrane))) return vesselParams(it);
  return [];
}

const uniq = (xs) => [...new Set(xs)];
function stateOf(it) {
  const a = ARCH[it.arch];
  const extra = [];
  if (isVessel(it) && it.sim && (it.sim.graduated || it.sim.mark)) extra.push('reading');
  if (it.sim && it.sim.eureka) extra.push('overflowMl');
  return uniq([...(it.state || a.state), ...extra]);
}

function catalogEntry(it) {
  const params = paramsOf(it);
  const entry = {
    title: it.title,
    category: it.section,
    intents: it.intents || ARCH[it.arch].intents,
    state: stateOf(it),
    init: uniq([...ARCH[it.arch].init, ...params.map((p) => p.key), ...Object.keys(it.init || {})]),
    arch: it.arch,
    section: it.section,
    labs: it.labs,
    desc: it.desc,
    params,
    model: it.model,
    place: placeOf(it),
  };
  if (it.small) entry.small = true;
  if (it.sim) entry.sim = it.sim;
  if (it.init) entry.defaults = it.init;
  if (it.capacityMl) entry.capacityMl = it.capacityMl;
  if (it.massG) entry.massG = it.massG;
  return entry;
}

// ─── Guided-builder kit (actions and readings by archetype) ─────────────────

const typesOf = (pred) => ITEMS.filter(pred).map((i) => i.type);
const LEGACY_VESSELS = ['beaker', 'test_tube', 'conical_flask', 'measuring_cylinder', 'evaporating_dish'];
const VESSELS = [...LEGACY_VESSELS, ...typesOf((i) => isVessel(i))];
const HEAT = ['hot_plate', 'bunsen_burner', 'water_bath', 'balance', 'white_tile', ...typesOf((i) => ['heater', 'bath', 'balance'].includes(i.arch) || (i.arch === 'support' && i.labs.some((l) => l !== N)))];
const PATIENTS = typesOf((i) => i.arch === 'patient');
const DISPOSAL = typesOf((i) => i.arch === 'disposal');
const PUMPS = typesOf((i) => i.sim && (i.sim.kind === 'pump' || i.sim.kind === 'syringe_driver'));
const SYRINGES = typesOf((i) => i.arch === 'syringe');
const BOARDS = ['breadboard'];
/** Where glassware can go: on a heater, bath, balance or support, or into another container (a tube in a beaker of hot water). */
const PLACE_VESSEL = [...HEAT, ...VESSELS];
/** Tip the contents into the sink and rinse (Labs 1.7.8+). */
const EMPTY_ACTION = { key: 'empty', label: 'Empty & rinse', intent: 'Empty', until: '{id}.volumeMl == 0', text: 'Empty the {label} into the sink and rinse it.' };
const SUPPORTS = ['retort_stand', ...typesOf((i) => i.arch === 'support' || i.arch === 'bath' || i.arch === 'device')];

const DEC_TOL = (d) => (d == null ? 0.5 : Math.max(Math.pow(10, -d), 0.5 * Math.pow(10, -d + 1) / 5));
const reading = (key, label, unit, truth, tolerance) => ({ key, label, unit, truth, tolerance });

/** Units and tolerances of the patient's observations. */
const VITALS = [
  ['hr', 'Heart rate', '/min', 2], ['sbp', 'Systolic BP', 'mmHg', 4], ['dbp', 'Diastolic BP', 'mmHg', 4], ['rr', 'Respiratory rate', '/min', 1],
  ['spo2', 'Oxygen saturation', '%', 1], ['tempC', 'Temperature', '°C', 0.2], ['glucose', 'Blood glucose', 'mmol/L', 0.3], ['news2', 'NEWS2 score', '', 0],
];
/** What a clinical tool reads off the patient. */
const CLINICAL_READ = {
  temperature: ['Temperature', '°C', 0.2], spo2: ['SpO₂', '%', 1], bp: ['Blood pressure (systolic)', 'mmHg', 4], rr: ['Respiratory rate', '/min', 1],
  glucose: ['Blood glucose', 'mmol/L', 0.3], ecg: ['Heart rate (ECG)', '/min', 2], peak_flow: ['Peak flow', 'L/min', 20], weight: ['Weight', 'kg', 0.2],
  height: ['Height', 'cm', 0.5], muac: ['MUAC', 'cm', 0.3], pain: ['Pain score', '', 0], news2: ['NEWS2 score', '', 0], wound_measure: ['Wound length', 'cm', 0.2],
};

function placeOf(it) {
  if (it.arch === 'wearable') return 'ppe';
  if (it.arch === 'patient') return 'bed';
  if (!it.small && it.model && it.model.attach && it.model.attach[1] >= 0.8) return 'floor';
  return 'bench';
}

function kitEntry(it) {
  const label = it.title.replace(/\s*\(.*\)$/, '');
  const look = { key: 'look', label: 'Observe', intent: 'Inspect', text: 'Look closely at the {label} and note what you see.' };
  const placeOn = (into) => ({ key: 'place', label: 'Place in / on…', intent: 'Grab', into, until: '{id}.placedIn == {intoQ}', text: 'Place the {label} in/on the {intoLabel}.' });
  const on = { key: 'on', label: 'Switch on', intent: 'Toggle', until: '{id}.on', text: 'Switch on the {label}.' };
  const off = { key: 'off', label: 'Switch off', intent: 'Toggle', until: '!{id}.on', text: 'Switch off the {label}.' };
  const range = it.sim && it.sim.range;
  const setValue = range && { key: 'set', label: `Set the ${range.label.toLowerCase()}`, intent: 'Rotate', value: { label: range.label, unit: range.unit, min: range.min, max: range.max, step: range.step, default: range.default, spread: range.step / 2 || 0.5 }, until: 'between({id}.setting, {lo}, {hi})', text: `Set the {label} to {v} ${range.unit}.` };
  const actions = [];
  const readings = [];
  const unit = (it.sim && it.sim.unit) || '';
  const tol = DEC_TOL(it.sim && it.sim.decimals);
  switch (it.arch) {
    case 'vessel':
      actions.push({ key: 'pour', label: 'Pour into…', intent: 'Pour', into: [...VESSELS, 'burette'], text: 'Pour some of the {label} into the {intoLabel}.' },
        placeOn(PLACE_VESSEL), { key: 'stir', label: 'Stir / swirl', intent: 'Rotate', text: 'Stir the {label}.' }, EMPTY_ACTION, look);
      if (it.sim && (it.sim.graduated || it.sim.mark)) readings.push(reading('volume', 'Volume (scale)', 'mL', '{id}.reading', it.sim.resolution || 0.5));
      readings.push(reading('temp', 'Temperature of the contents', '°C', '{id}.temperatureC', 0.5));
      break;
    case 'heater':
      actions.push(on, off, { key: 'power', label: 'Set the power', intent: 'Rotate', value: { label: 'Power', unit: 'W', min: 0, max: (it.sim && it.sim.maxW) || 400, step: 10, default: Math.round(((it.sim && it.sim.maxW) || 400) / 2), spread: 5 }, until: 'between({id}.powerW, {lo}, {hi})', text: 'Set the {label} to {v} W.' });
      readings.push(reading('energy', 'Energy supplied', 'J', '{id}.energyJ', 300));
      break;
    case 'bath':
      actions.push(on, { key: 'set', label: 'Set the temperature', intent: 'Rotate', value: { label: 'Temperature', unit: '°C', min: (it.sim && it.sim.min) ?? 5, max: (it.sim && it.sim.max) ?? 100, step: 1, default: 37, spread: 0.5 }, until: 'between({id}.setpointC, {lo}, {hi})', text: 'Set the {label} to {v} °C.' });
      readings.push(reading('temp', 'Temperature', '°C', '{id}.reading', 0.5));
      break;
    case 'sensor':
      actions.push({ key: 'dip', label: 'Put into / attach to…', intent: 'Connect', into: [...VESSELS, ...SUPPORTS], until: '{id}.in == {intoQ}', text: 'Put the {label} into the {intoLabel}.' });
      readings.push(reading('reading', label, unit, '{id}.reading', tol));
      break;
    case 'meter':
      actions.push({ key: 'connect', label: 'Connect to…', intent: 'Connect', into: BOARDS, until: '{id}.connected', text: 'Connect the {label} to the {intoLabel}.' }, { key: 'mode', label: 'Change the range', intent: 'Toggle', text: 'Switch the {label} to the right range.' });
      readings.push(reading('reading', label, unit, '{id}.reading', tol));
      break;
    case 'component':
      actions.push({ key: 'connect', label: 'Connect to…', intent: 'Connect', into: BOARDS, until: '{id}.connected', text: 'Connect the {label} into the circuit.' }, look);
      readings.push(reading('current', 'Current through it', 'A', '{id}.currentA', 0.005), reading('voltage', 'Voltage across it', 'V', '{id}.voltageV', 0.05));
      break;
    case 'device':
    case 'clinical':
      if (it.arch === 'clinical') actions.push({ key: 'use', label: 'Use on…', intent: 'Connect', into: PATIENTS.length ? PATIENTS : VESSELS, until: '{id}.in == {intoQ}', text: 'Use the {label} on the {intoLabel}.' });
      actions.push(on);
      if (setValue) actions.push(setValue);
      if (it.arch === 'device' && PATIENTS.length && it.labs.includes(N)) actions.push({ key: 'attach', label: 'Attach to…', intent: 'Connect', into: [...PATIENTS, ...typesOf((i) => i.arch === 'infusion')], until: '{id}.in == {intoQ}', text: 'Attach the {label} to the {intoLabel}.' });
      actions.push(look);
      if (it.arch === 'clinical' && CLINICAL_READ[it.sim && it.sim.kind]) { const [l, u, t] = CLINICAL_READ[it.sim.kind]; readings.push(reading('reading', l, u, '{id}.reading', t)); }
      else readings.push(reading('reading', `${label} reading`, unit, '{id}.reading', tol));
      break;
    case 'balance':
      actions.push({ key: 'tare', label: 'Zero (tare)', intent: 'Toggle', text: 'Press TARE to zero the {label}.' });
      readings.push(reading('mass', 'Mass', 'g', '{id}.reading', 0.0005));
      break;
    case 'wearable':
      actions.push({ key: 'wear', label: 'Put on', intent: 'Grab', until: '{id}.worn', text: 'Put on the {label}.' });
      break;
    case 'culture':
      actions.push(placeOn(SUPPORTS), look);
      readings.push(reading('colonies', 'Number of colonies', '', '{id}.colonies', 2), reading('zone', 'Zone of inhibition', 'mm', '{id}.zoneMm', 1));
      break;
    case 'optics':
      actions.push({ key: 'angle', label: 'Turn to an angle', intent: 'Rotate', value: { label: 'Angle', unit: '°', min: 0, max: 80, step: 1, default: 30, spread: 1 }, until: 'between({id}.angleDeg, {lo}, {hi})', text: 'Turn the {label} to {v}°.' }, look);
      readings.push(reading('reading', `${label} reading`, unit || '°', '{id}.reading', 1));
      break;
    case 'patient':
      actions.push(look, { key: 'sit', label: 'Raise the head of the bed', intent: 'Rotate', value: { label: 'Head of bed', unit: '°', min: 0, max: 90, step: 5, default: 45, spread: 5 }, until: 'between({id}.headUpDeg, {lo}, {hi})', text: 'Sit the patient up to {v}°.' });
      for (const [k, l, u, t] of VITALS) readings.push(reading(k, l, u, `{id}.${k}`, t));
      break;
    case 'syringe':
      actions.push({ key: 'give', label: 'Give to…', intent: 'Connect', into: [...PATIENTS, ...PUMPS], until: '{id}.given', text: 'Check the 5 rights, then give the dose from the {label}.' }, { key: 'dispose', label: 'Dispose in…', intent: 'Grab', into: DISPOSAL, until: '{id}.placedIn == {intoQ}', text: 'Put the {label} in the {intoLabel}.' });
      readings.push(reading('dose', 'Volume drawn up', 'mL', '{id}.volumeMl', 0.1));
      break;
    case 'medicine':
      actions.push({ key: 'draw', label: 'Draw up into…', intent: 'Pour', into: SYRINGES, text: 'Draw up the dose from the {label} into the {intoLabel}.' }, look);
      break;
    case 'infusion':
      actions.push({ key: 'connect', label: 'Connect to…', intent: 'Connect', into: [...PATIENTS, ...PUMPS], until: '{id}.connected', text: 'Prime the line and connect the {label} to the {intoLabel}.' },
        { key: 'rate', label: 'Set the drip rate', intent: 'Rotate', value: { label: 'Rate', unit: 'mL/h', min: 10, max: 999, step: 1, default: 125, spread: 5 }, until: 'between({id}.rateMlH, {lo}, {hi})', text: 'Set the {label} to run at {v} mL/h.' });
      readings.push(reading('drops', 'Drip rate', 'drops/min', '{id}.dropsPerMin', 1), reading('infused', 'Volume infused', 'mL', '{id}.infusedMl', 5));
      break;
    case 'hygiene':
      actions.push({ key: 'use', label: 'Use it', intent: 'Grab', until: '{id}.uses > 0', text: 'Clean your hands / the surface with the {label}.' });
      break;
    case 'disposal':
      actions.push(look);
      break;
    case 'specimen':
      actions.push(placeOn(SUPPORTS), look);
      readings.push(reading('mass', 'Mass', 'g', '{id}.massG', 0.5));
      break;
    default: // tool, support
      actions.push(placeOn([...VESSELS, ...SUPPORTS]), look);
  }
  // Keep only what this item supports (some items override the archetype's intents/state).
  const ce = catalogEntry(it);
  const known = new Set([...ce.state, ...ce.init]);
  const ok = (src) => !src || (src.match(/\{id\}\.(\w+)/g) || []).every((m) => known.has(m.slice(5)));
  return {
    place: placeOf(it), max: it.small ? 6 : 2, params: paramsOf(it),
    actions: actions.filter((a) => ce.intents.includes(a.intent)).map((a) => (ok(a.until) ? a : { ...a, until: undefined })).map((a) => { if (a.until === undefined) delete a.until; return a; }),
    readings: readings.filter((r) => ok(r.truth)),
  };
}

/** Types stocked in a room's cupboard (original equipment included), in shelf order. */
function storeFor(env) {
  const types = [
    ...Object.entries(general.EXISTING).filter(([, e]) => e.labs.includes(env)).map(([type, e]) => ({ type, section: e.section, title: type })),
    ...ITEMS.filter((i) => i.labs.includes(env)).map((i) => ({ type: i.type, section: i.section, title: i.title })),
  ];
  return types.sort((a, b) => sectionRank(a.section) - sectionRank(b.section)).map((t) => t.type);
}

module.exports = { ITEMS, BY_TYPE, EXISTING: general.EXISTING, STORE_ROOMS, SECTION_ORDER, catalogEntry, kitEntry, storeFor, placeOf, paramsOf, PLACE_VESSEL, EMPTY_ACTION, VESSELS };
