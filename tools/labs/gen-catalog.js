#!/usr/bin/env node
/**
 * Regenerates backend/src/services/labs/catalog.json from the lab inventory
 * (backend/src/services/labs/inventory). Idempotent: run it after changing items.
 *
 *   node tools/labs/gen-catalog.js
 *
 * Keeps intents, models and the non-science rooms as they are; for the science
 * and nursing rooms it adds the store cupboard slot and the cupboard stock list,
 * and writes every inventory item as an equipment entry.
 */
const fs = require('fs');
const path = require('path');

const LABS = path.join(__dirname, '../../backend/src/services/labs');
const CATALOG = path.join(LABS, 'catalog.json');
const inv = require(path.join(LABS, 'inventory'));

const catalog = JSON.parse(fs.readFileSync(CATALOG, 'utf8'));

// Original equipment: shelf, rooms and description (their logic is hand-written in Unity).
for (const [type, meta] of Object.entries(inv.EXISTING)) {
  const e = catalog.equipment[type];
  if (!e) throw new Error(`catalog has no ${type}`);
  Object.assign(e, { section: meta.section, labs: meta.labs, desc: meta.desc, place: ['goggles', 'labcoat', 'gloves'].includes(type) ? 'ppe' : 'bench' });
}

// Actions every lab build understands. Move (carry anything anywhere) and Empty (tip a container into
// the sink and rinse it) arrived with Labs 1.7.8; glassware with simulated contents can be emptied.
for (const i of ['Move', 'Empty']) if (!catalog.intents.includes(i)) catalog.intents.push(i);
for (const type of ['beaker', 'test_tube', 'conical_flask', 'measuring_cylinder', 'evaporating_dish']) {
  const e = catalog.equipment[type];
  if (e && !e.intents.includes('Empty')) e.intents.push('Empty');
}

// Remove stale generated entries (anything with an archetype that is no longer stocked).
for (const [type, e] of Object.entries(catalog.equipment)) if (e.arch && !inv.BY_TYPE.has(type) && type !== 'store_cupboard') delete catalog.equipment[type];
for (const it of inv.ITEMS) catalog.equipment[it.type] = inv.catalogEntry(it);

// Readings each item offers (notebook in open labs): label, unit, truth expression, tolerance.
// project.service merges the inventory kit, so it knows every type (original ones included).
const { KIT } = require(path.join(LABS, 'project.service'));
// Settings the student chooses when taking an original item from the store (which solution, solid, reagent…).
for (const type of Object.keys(inv.EXISTING)) {
  const ps = KIT[type] && KIT[type].params;
  const e = catalog.equipment[type];
  if (ps && ps.length) e.params = ps.map(({ key, label, type: t, options, default: d, min, max, step, unit }) => ({ key, label, type: t, options, default: d, min, max, step, unit }));
  else delete e.params;
}
for (const [type, e] of Object.entries(catalog.equipment)) {
  const rs = KIT[type] && KIT[type].readings;
  if (rs && rs.length) e.readings = rs.map(({ key, label, unit, truth, tolerance }) => ({ key, label, unit, truth, tolerance }));
  else delete e.readings;
}

catalog.equipment.store_cupboard = {
  title: 'Store cupboard',
  category: 'store',
  intents: ['Select', 'Inspect'],
  state: ['open', 'taken'],
  init: [],
  arch: 'store',
  section: 'Store',
  labs: inv.STORE_ROOMS,
  desc: 'Everything the lab stocks. Open it, choose what you need and it is set out on your bench.',
};

catalog.environments.NursingLab = {
  title: 'Nursing Skills Lab',
  subjects: ['nursing'],
  slots: [
    'bed.1', 'trolleyA.left', 'trolleyA.center', 'trolleyA.right', 'benchB.left', 'benchB.center', 'benchB.right',
    'shelf.1', 'shelf.2', 'ppe.rack', 'sink', 'floor.1', 'floor.2', 'floor.3',
  ],
};
for (const env of inv.STORE_ROOMS) {
  const room = catalog.environments[env];
  if (!room.slots.includes('store.cupboard')) room.slots.push('store.cupboard');
  room.store = inv.storeFor(env);
}
catalog.sections = inv.SECTION_ORDER;
catalog.version = Math.max(3, catalog.version || 0);

fs.writeFileSync(CATALOG, JSON.stringify(catalog, null, 2) + '\n');
const n = Object.keys(catalog.equipment).length;
console.log(`catalog.json: ${n} equipment types; stores: ${inv.STORE_ROOMS.map((e) => `${e} ${catalog.environments[e].store.length}`).join(', ')}`);
