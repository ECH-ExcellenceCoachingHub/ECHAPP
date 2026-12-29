/**
 * Small language for the lab inventory (the store cupboard of every lab room).
 *
 * Every item is plain data:
 *   type      unique id (also the Unity prefab name)
 *   title     what students see
 *   section   cupboard shelf it sits on ("Glassware", "Vital signs"…)
 *   labs      rooms that stock it
 *   arch      behaviour archetype (see ARCH): the Unity core has one logic per archetype
 *   sim       archetype settings (sensor kind, heater power, vital sign, circuit element…)
 *   params    settings the student chooses when taking it from the cupboard
 *   model     3D model recipe (parts built by Unity's PrefabFactory.Inventory)
 *   desc      one line: what it is for
 *
 * The generator (tools/labs/gen-catalog.js) turns this into catalog.json for the
 * validator, the builder kit and Unity.
 */

const o = (value, label) => ({ value, label });
const num = (key, label, unit, min, max, def, step) => ({ key, label, unit, type: 'number', min, max, default: def, step });
const sel = (key, label, options, def) => ({ key, label, type: 'select', options, default: def });
const opts = (...pairs) => pairs.map((p) => (Array.isArray(p) ? o(p[0], p[1]) : o(p, String(p))));

// ─── Archetypes ─────────────────────────────────────────────────────────────
// intents: what the student can do with it. state: values the simulation publishes
// (usable in procedure conditions and readings).

const MIX_STATE = ['volumeMl', 'pH', 'temperatureC', 'colour', 'cloudiness', 'precipitate', 'gas', 'fizzing', 'gasVolumeMl', 'observation', 'crossHidden', 'starch', 'massG', 'placedIn', 'swirled', 'poured', 'filled', 'conductivity', 'absorbance'];

const ARCH = {
  vessel: { intents: ['Select', 'Grab', 'Pour', 'Rotate', 'Inspect', 'Empty'], state: MIX_STATE, init: ['solution', 'conc', 'volume', 'temperature'] },
  tool: { intents: ['Select', 'Grab', 'Release', 'Inspect'], state: ['placedIn', 'held', 'observation'], init: [] },
  support: { intents: ['Select', 'Grab', 'Release', 'Inspect'], state: ['placedIn', 'held'], init: [] },
  heater: { intents: ['Select', 'Toggle', 'Rotate', 'Inspect'], state: ['on', 'lit', 'powerW', 'energyJ', 'surfaceC', 'display'], init: ['powerW'] },
  bath: { intents: ['Select', 'Toggle', 'Rotate', 'Inspect'], state: ['on', 'setpointC', 'temperatureC', 'reading', 'display'], init: ['setpointC'] },
  sensor: { intents: ['Select', 'Connect', 'Release', 'Inspect'], state: ['connected', 'in', 'reading', 'display'], init: [] },
  meter: { intents: ['Select', 'Connect', 'Release', 'Toggle', 'Inspect'], state: ['connected', 'reading', 'mode', 'display'], init: ['mode'] },
  component: { intents: ['Select', 'Connect', 'Release', 'Toggle', 'Rotate', 'Inspect'], state: ['connected', 'currentA', 'voltageV', 'ohms', 'on', 'lit', 'brightness', 'blown', 'spinning', 'sounding', 'display'], init: [] },
  device: { intents: ['Select', 'Toggle', 'Rotate', 'Connect', 'Release', 'Inspect'], state: ['on', 'setting', 'reading', 'reading2', 'display', 'observation', 'connected', 'in', 'running', 'elapsedS'], init: ['setting'] },
  wearable: { intents: ['Select', 'Grab', 'Release'], state: ['worn'], init: [] },
  specimen: { intents: ['Select', 'Grab', 'Release', 'Inspect'], state: ['placedIn', 'observation', 'massG', 'examined'], init: [] },
  culture: { intents: ['Select', 'Grab', 'Release', 'Pour', 'Inspect'], state: ['placedIn', 'observation', 'colonies', 'zoneMm', 'growth', 'sterile', 'inoculated', 'hours'], init: [] },
  optics: { intents: ['Select', 'Rotate', 'Inspect'], state: ['angleDeg', 'reading', 'reading2', 'display', 'observation'], init: [] },
  patient: { intents: ['Select', 'Rotate', 'Toggle', 'Inspect'], state: ['hr', 'sbp', 'dbp', 'rr', 'spo2', 'tempC', 'glucose', 'pain', 'avpu', 'news2', 'headUpDeg', 'o2Lpm', 'fluidInMl', 'urineMl', 'woundState', 'rhythm', 'compressions', 'cprRate', 'observation', 'dosesGiven', 'weightKg', 'heightCm', 'bmi', 'positioned', 'airway', 'identityChecked', 'consent', 'display'], init: ['condition', 'name', 'age', 'weightKg', 'heightCm'] },
  clinical: { intents: ['Select', 'Grab', 'Connect', 'Release', 'Toggle', 'Inspect'], state: ['connected', 'in', 'reading', 'reading2', 'display', 'observation', 'on', 'used', 'placedIn'], init: [] },
  syringe: { intents: ['Select', 'Grab', 'Connect', 'Release', 'Inspect'], state: ['drug', 'volumeMl', 'doseMg', 'used', 'given', 'in', 'placedIn', 'display'], init: ['sizeMl'] },
  medicine: { intents: ['Select', 'Pour', 'Inspect'], state: ['drug', 'strengthMgPerMl', 'usedMl', 'poured', 'checked', 'display'], init: ['drug', 'strength'] },
  infusion: { intents: ['Select', 'Grab', 'Connect', 'Rotate', 'Toggle', 'Release', 'Inspect'], state: ['volumeMl', 'infusedMl', 'rateMlH', 'dropsPerMin', 'running', 'connected', 'in', 'primed', 'display', 'placedIn'], init: ['fluid', 'volume'] },
  hygiene: { intents: ['Select', 'Grab', 'Inspect'], state: ['uses', 'lastUsedS'], init: [] },
  disposal: { intents: ['Select', 'Inspect'], state: ['items', 'observation'], init: [] },
  balance: { intents: ['Select', 'Toggle', 'Inspect'], state: ['reading', 'tare', 'grossG', 'display'], init: [] },
};

// ─── Model recipes (metres) ─────────────────────────────────────────────────
// Parts understood by Unity (Editor/PrefabFactory.Inventory.cs):
//   ['cyl', r, h, mat, pos, rot]              cylinder standing on pos
//   ['box', [x, y, z], mat, pos, rot, bevel]  rounded box centred on pos
//   ['sph', r, mat, pos, scale]               (scaled) sphere centred on pos
//   ['solid', [r0,y0, r1,y1, …], mat, pos, rot]  lathe (turned) solid
//   ['shell', [r0,y0, …], wall, mat, pos, rot]   lathe shell (glass, no liquid)
//   ['vessel', [r0,y0, …], wall, liquidTo, mat]  glass + simulated liquid → container
//   ['screen', w, h, pos, rot]                live text display (shows state "display")
//   ['text', text, pos, size, colour, rot]
//   ['light', colour, pos, range]             glows while the item is on / lit
//   ['knob', pos, rot]                        turns with the setting
//   ['cable', pos, colour]                    lead that plugs into what it connects to
// Materials: glass amber lens white graphite blue rubber steel steeldark brass epoxy
// cabinet emerald accentblue light screen ledgreen ledred fabric wood ceramic board
// beige wirered wireblack red yellow green orange skin paper cork agar alu copper
// lead mattress purple pink black clear

const R = (x) => Math.round(x * 10000) / 10000;

/** Straight-sided glass with a lip (beakers, jars, cylinders). */
function beakerProfile(r, h) { return [0, 0, r, 0, r, h, R(r + 0.003), R(h + 0.002)]; }

const M = {
  beaker(ml) {
    // Real low-form beaker sizes (Pyrex): ⌀ × h in mm.
    const dims = { 50: [42, 60], 100: [50, 70], 250: [70, 95], 400: [80, 110], 500: [86, 120], 600: [90, 125], 1000: [106, 145], 2000: [130, 185] }[ml] || [70, 95];
    const r = dims[0] / 2000, h = dims[1] / 1000;
    return { parts: [['vessel', beakerProfile(r, h), 0.0015, R(h * 0.92), 'glass'], ['text', `${ml} mL`, [0, h * 0.7, -r - 0.001], 0.1, '#334155']], attach: [0, h, 0], focus: [0, h / 2, 0], inspect: R(0.15 + h) };
  },
  cylinder(ml) {
    const dims = { 10: [12, 120], 25: [18, 160], 50: [24, 190], 100: [29, 220], 250: [40, 300], 500: [50, 360], 1000: [65, 440] }[ml] || [29, 220];
    const r = dims[0] / 2000, h = dims[1] / 1000, base = 0.01;
    return {
      parts: [['vessel', [0, base, r, base, r, h, R(r + 0.002), h], 0.0012, R(h * 0.95), 'glass'], ['solid', [0, 0, R(r * 2.4), 0, R(r * 2.4), 0.006, R(r * 1.2), base, 0, base], 'blue']],
      attach: [0, h, 0], focus: [0, h / 2, 0], inspect: R(0.2 + h * 0.5),
    };
  },
  flask(kind, ml) {
    const s = Math.cbrt(ml / 250);
    const rb = R(0.042 * s), neckR = R(0.013 * Math.max(s, 0.7)), neckH = R(0.06 * Math.max(s, 0.8));
    let profile;
    if (kind === 'round') profile = [0, 0, R(rb * 0.45), R(rb * 0.12), R(rb * 0.85), R(rb * 0.5), rb, rb, R(rb * 0.85), R(rb * 1.5), R(neckR * 1.4), R(rb * 1.9), neckR, R(rb * 2), neckR, R(rb * 2 + neckH), R(neckR + 0.003), R(rb * 2 + neckH + 0.003)];
    else if (kind === 'flat') profile = [0, 0, R(rb * 0.8), 0, rb, R(rb * 0.4), R(rb * 0.9), R(rb * 1.4), R(neckR * 1.3), R(rb * 1.9), neckR, R(rb * 2), neckR, R(rb * 2 + neckH), R(neckR + 0.003), R(rb * 2 + neckH + 0.003)];
    else if (kind === 'volumetric') profile = [0, 0, R(rb * 0.9), 0, rb, R(rb * 0.45), R(rb * 0.75), R(rb * 1.1), R(neckR * 0.8), R(rb * 1.6), R(neckR * 0.8), R(rb * 1.6 + neckH * 2.2), R(neckR + 0.002), R(rb * 1.6 + neckH * 2.2 + 0.003)];
    else if (kind === 'buchner') profile = [0, 0, rb, 0, rb, R(rb * 0.2), R(neckR * 1.4), R(rb * 1.5), R(neckR * 1.2), R(rb * 1.6 + neckH), R(neckR + 0.003), R(rb * 1.6 + neckH + 0.003)];
    else profile = [0, 0, rb, 0, rb, R(rb * 0.15), R(neckR * 1.2), R(rb * 1.7), neckR, R(rb * 1.8), neckR, R(rb * 1.8 + neckH * 0.6), R(neckR + 0.003), R(rb * 1.8 + neckH * 0.6 + 0.003)]; // conical
    const top = profile[profile.length - 1];
    const parts = [['vessel', profile, 0.0015, R(kind === 'volumetric' ? rb * 1.6 + neckH * 1.4 : top * 0.7), 'glass']];
    if (kind === 'round') parts.push(['solid', [0, 0, R(rb * 0.75), 0, R(rb * 0.75), 0.008, R(rb * 0.55), 0.012, 0, 0.012], 'cork', [0, -0.012, 0]]);
    if (kind === 'volumetric') parts.push(['box', [R(neckR * 2.4), 0.0006, R(neckR * 2.4)], 'white', [0, R(rb * 1.6 + neckH * 1.4), 0]]);
    if (kind === 'buchner') parts.push(['cyl', 0.004, 0.03, 'glass', [R(neckR * 1.2), R(rb * 1.5), 0], [0, 0, -80]]);
    return { parts, attach: [0, top, 0], focus: [0, top * 0.45, 0], inspect: R(0.18 + top * 0.6) };
  },
  tube(r, h, opts = {}) {
    const parts = [['vessel', [0, 0, R(r * 0.4), R(r * 0.15), R(r * 0.9), R(r * 0.6), r, r, r, h, R(r + 0.001), h], 0.0008, R(h * 0.95), opts.mat || 'glass']];
    if (opts.stand !== false) parts.push(['cyl', R(r * 2.4), 0.004, 'white', [0, 0, 0]], ['cyl', R(r * 1.35), 0.003, 'white', [0, R(h * 0.55), 0]], ['cyl', 0.0015, R(h * 0.55), 'steel', [R(r * 1.8), 0.004, 0]]);
    return { parts, attach: [0, h, 0], focus: [0, h / 2, 0], inspect: R(0.12 + h * 0.6) };
  },
  bottle(h, r, mat = 'amber', cap = 'graphite', opts = {}) {
    const neck = R(r * 0.45);
    const profile = [0, 0, r, 0, r, R(h * 0.72), R(r * 0.8), R(h * 0.82), neck, R(h * 0.88), neck, h];
    const parts = opts.liquid === false
      ? [['solid', profile, mat], ['cyl', R(neck * 1.15), R(h * 0.12), cap, [0, R(h * 0.88), 0]]]
      : [['vessel', profile, 0.0018, R(h * 0.7), mat], ['cyl', R(neck * 1.15), R(h * 0.12), cap, [0, R(h * 0.88), 0]]];
    parts.push(['box', [R(r * 1.3), R(h * 0.3), 0.0006], 'paper', [0, R(h * 0.38), R(-r - 0.0008)]]);
    if (opts.label) parts.push(['text', opts.label, [0, R(h * 0.38), R(-r - 0.0016)], 0.08, '#1e293b']);
    return { parts, attach: [0, h, 0], focus: [0, h / 2, 0], inspect: R(0.15 + h * 0.6) };
  },
  device({ w = 0.2, h = 0.1, d = 0.15, body = 'white', face = 'graphite', screen = [0.08, 0.035], knob = true, light = '#22c55e', label, extra = [] } = {}) {
    const parts = [['box', [w, h, d], body, [0, h / 2, 0], null, 0.008], ['box', [R(w * 0.9), R(h * 0.7), 0.004], face, [0, h / 2, R(-d / 2 - 0.001)], null, 0.003]];
    if (screen) parts.push(['screen', screen[0], screen[1], [R(-w * 0.15), R(h * 0.58), R(-d / 2 - 0.004)]]);
    if (knob) parts.push(['knob', [R(w * 0.3), R(h * 0.45), R(-d / 2 - 0.004)]]);
    if (light) parts.push(['light', light, [R(w * 0.38), R(h * 0.75), R(-d / 2 - 0.004)], 0.15]);
    if (label) parts.push(['text', label, [R(-w * 0.15), R(h * 0.22), R(-d / 2 - 0.004)], 0.09, '#e2e8f0']);
    parts.push(...extra);
    return { parts, attach: [0, h, 0], focus: [0, h / 2, R(-d / 2)], inspect: R(0.25 + w) };
  },
  rod(len, r, mat = 'steel', opts = {}) {
    const parts = opts.lying ? [['cyl', r, len, mat, [R(-len / 2), r, 0], [0, 0, -90]]] : [['cyl', r, len, mat, [0, 0, 0]]];
    return { parts, attach: [0, opts.lying ? r * 2 : len, 0], focus: [0, opts.lying ? r : len / 2, 0], inspect: R(0.12 + len * 0.6) };
  },
  slab(x, y, z, mat, extra = []) { return { parts: [['box', [x, y, z], mat, [0, y / 2, 0], null, Math.min(0.004, y / 4)], ...extra], attach: [0, y, 0], focus: [0, y / 2, 0], inspect: R(0.15 + Math.max(x, z) * 0.8) }; },
  dish(r, h, mat = 'glass', opts = {}) {
    const parts = opts.liquid === false ? [['shell', [0, 0, r, 0, R(r + 0.002), h], 0.0012, mat]] : [['vessel', [0, 0, r, 0, R(r + 0.002), h], 0.0012, R(h * 0.9), mat]];
    if (opts.lid) parts.push(['shell', [0, R(h + 0.002), R(r + 0.004), R(h + 0.002), R(r + 0.005), R(h - 0.004)], 0.001, mat]);
    return { parts, attach: [0, h, 0], focus: [0, h / 2, 0], inspect: R(0.15 + r) };
  },
  pack(x, y, z, mat = 'white', label, colour = '#0f172a') {
    const parts = [['box', [x, y, z], mat, [0, y / 2, 0], null, Math.min(0.003, y / 4)]];
    if (label) parts.push(['text', label, [0, R(y + 0.001), 0], 0.06, colour, [90, 0, 0]]);
    return { parts, attach: [0, y, 0], focus: [0, y / 2, 0], inspect: R(0.15 + Math.max(x, z)) };
  },
  custom(parts, attach, focus, inspect = 0.35) { return { parts, attach, focus, inspect }; },
};

module.exports = { o, num, sel, opts, ARCH, M, R };
