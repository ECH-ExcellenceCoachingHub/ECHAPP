/**
 * Shared stock: personal protective equipment and safety equipment found in every
 * lab, plus where the original (hand-built) equipment sits in each cupboard.
 */
const { M, sel, opts } = require('./dsl');

const C = 'ChemLab', B = 'BioLab', P = 'PhysicsLab', N = 'NursingLab';
const SCI = [C, B, P];

/** Cupboard placement of the equipment that existed before the inventory. */
const EXISTING = {
  goggles: { section: 'Safety & PPE', labs: [C, B, P, N], desc: 'Splash-proof eye protection. Wear it whenever chemicals or flames are out.' },
  labcoat: { section: 'Safety & PPE', labs: [C, B, P], desc: 'Protects your skin and clothes from splashes.' },
  gloves: { section: 'Safety & PPE', labs: [C, B, P, N], desc: 'Nitrile gloves for chemicals, stains and body fluids.' },
  reagent_bottle: { section: 'Solutions', labs: [C, B, P], desc: 'Stock bottle of a solution — choose what it holds and its concentration.' },
  beaker: { section: 'Glassware', labs: [C, B, P], desc: '250 mL beaker for mixing, heating and holding liquids.' },
  test_tube: { section: 'Glassware', labs: [C, B], desc: 'Small-scale reactions and food tests (about 20 mL).' },
  conical_flask: { section: 'Glassware', labs: [C, B], desc: 'Swirl without spilling: titrations, reactions, gas collection.' },
  measuring_cylinder: { section: 'Measuring', labs: [C, B, P], desc: 'Measure volumes to ±0.5 mL — read the bottom of the meniscus.' },
  evaporating_dish: { section: 'Heating', labs: [C, B], desc: 'Evaporate a solution to leave the crystals behind.' },
  pipette: { section: 'Measuring', labs: [C, B], desc: 'Delivers exactly 25.0 mL — for titrations.' },
  burette: { section: 'Measuring', labs: [C], desc: 'Adds a solution drop by drop and measures the volume added (0.05 mL).' },
  solid_jar: { section: 'Solids', labs: [C, B, P], desc: 'Jar of a solid or food sample with its own spatula.' },
  dropper_bottle: { section: 'Indicators & test reagents', labs: [C, B], desc: 'Dropping bottle of a reagent or indicator (≈1 mL per use).' },
  indicator: { section: 'Indicators & test reagents', labs: [C], desc: 'Acid–base indicator for titrations.' },
  funnel: { section: 'Glassware', labs: [C, B], desc: 'Fill a burette without spilling.' },
  white_tile: { section: 'Clamps & supports', labs: [C, B, P], desc: 'Makes colour changes easy to see.' },
  retort_stand: { section: 'Clamps & supports', labs: [C, B, P], desc: 'Stand, boss and clamp to hold apparatus.' },
  splint: { section: 'Gas & reactions', labs: [C, B], desc: 'Lit or glowing splint to test for hydrogen and oxygen.' },
  delivery_tube: { section: 'Gas & reactions', labs: [C, B], desc: 'Bung and tube to lead a gas into another container.' },
  bunsen_burner: { section: 'Heating', labs: [C, B, P], desc: 'Gas burner with tripod and gauze. Blue roaring flame for heating.' },
  hot_plate: { section: 'Heating', labs: [C, B, P], desc: 'Electric heater with a power dial and an energy meter.' },
  water_bath: { section: 'Heating', labs: [C, B], desc: 'Keeps tubes at a set temperature (5–100 °C).' },
  thermometer: { section: 'Measuring', labs: [C, B, P], desc: 'Liquid-in-glass thermometer, −10 to 110 °C.' },
  ph_meter: { section: 'Measuring', labs: [C, B], desc: 'Digital pH probe (0.01).' },
  balance: { section: 'Measuring', labs: [C, B, P], desc: 'Top-pan balance (0.01 g) with a tare button.' },
  stopwatch: { section: 'Measuring', labs: [C, B, P], desc: 'Times to 0.01 s.' },
  metre_rule: { section: 'Measuring', labs: [P, B], desc: 'Measures lengths to the nearest mm.' },
  power_supply: { section: 'Electricity', labs: [P, C], desc: 'Variable DC supply, 0–24 V.' },
  battery: { section: 'Electricity', labs: [P], desc: 'Cell or battery pack.' },
  switch: { section: 'Electricity', labs: [P], desc: 'On/off switch for a circuit.' },
  breadboard: { section: 'Electricity', labs: [P], desc: 'Circuit board: everything you connect joins in series or parallel.' },
  resistor: { section: 'Components', labs: [P], desc: 'Fixed resistor — choose its resistance.' },
  variable_resistor: { section: 'Components', labs: [P], desc: 'Rheostat: slide to change the resistance.' },
  bulb: { section: 'Components', labs: [P], desc: 'Filament lamp (non-ohmic).' },
  led: { section: 'Components', labs: [P], desc: 'Light-emitting diode — needs a series resistor.' },
  ammeter: { section: 'Meters', labs: [P], desc: 'Measures current. Connect in series.' },
  voltmeter: { section: 'Meters', labs: [P], desc: 'Measures potential difference. Connect in parallel.' },
  pendulum: { section: 'Mechanics & forces', labs: [P], desc: 'Bob on a string from a clamp — time its swings.' },
  spring: { section: 'Mechanics & forces', labs: [P], desc: 'Spring with a hanger and slotted masses (Hooke\'s law).' },
  ramp: { section: 'Mechanics & forces', labs: [P], desc: 'Adjustable ramp with a trolley.' },
  light_gate: { section: 'Measuring', labs: [P], desc: 'Times an object through a beam → speed.' },
  metal_block: { section: 'Mechanics & forces', labs: [P], desc: 'Block of a known material (density).' },
  light_box: { section: 'Light & optics', labs: [P], desc: 'Illuminated object for lens experiments.' },
  convex_lens: { section: 'Light & optics', labs: [P], desc: 'Converging lens — choose its focal length.' },
  screen: { section: 'Light & optics', labs: [P], desc: 'White screen to catch a real image.' },
  microscope: { section: 'Microscopy', labs: [B], desc: 'Compound light microscope (×40 to ×1000).' },
  slide: { section: 'Microscopy', labs: [B], desc: 'Prepared slide — choose the specimen.' },
  stain: { section: 'Microscopy', labs: [B], desc: 'Stain for slides (iodine, methylene blue, eosin).' },
  potato_cylinder: { section: 'Plants', labs: [B], desc: 'Potato cylinder for osmosis.' },
  pondweed: { section: 'Plants', labs: [B], desc: 'Elodea for photosynthesis (count the bubbles).' },
  lamp: { section: 'Plants', labs: [B, P], desc: 'Desk lamp — move it to change the light intensity.' },
  scalpel: { section: 'Specimens & dissection', labs: [B, N], desc: 'Sharp blade. Cut away from your fingers.' },
  forceps: { section: 'Specimens & dissection', labs: [B, N, C], desc: 'Pick up small samples without touching them.' },
};

const ITEMS = [
  // ── Personal protective equipment ──
  { type: 'face_shield', title: 'Face shield', section: 'Safety & PPE', labs: [C, B, P, N], arch: 'wearable', small: true, desc: 'Full-face protection for splashes and sprays.', model: M.custom([['box', [0.2, 0.22, 0.004], 'clear', [0, 0.13, 0], [-12, 0, 0]], ['box', [0.21, 0.025, 0.03], 'blue', [0, 0.245, 0.01]]], [0, 0.25, 0], [0, 0.13, 0], 0.4) },
  { type: 'lab_apron', title: 'Chemical-resistant apron', section: 'Safety & PPE', labs: [C, B], arch: 'wearable', small: true, desc: 'Protects against corrosive splashes.', model: M.custom([['box', [0.34, 0.5, 0.01], 'white', [0, 0.25, 0]], ['box', [0.06, 0.12, 0.01], 'white', [0, 0.56, 0]]], [0, 0.6, 0], [0, 0.3, 0], 0.6) },
  { type: 'heat_gloves', title: 'Heat-resistant gloves', section: 'Safety & PPE', labs: [C, P], arch: 'wearable', small: true, desc: 'For handling hot glassware and crucibles.', model: M.custom([['box', [0.1, 0.03, 0.2], 'orange', [-0.06, 0.015, 0]], ['box', [0.1, 0.03, 0.2], 'orange', [0.06, 0.015, 0]]], [0, 0.03, 0], [0, 0.015, 0], 0.4) },
  { type: 'surgical_mask', title: 'Surgical face mask', section: 'Infection control', labs: [N, B], arch: 'wearable', small: true, desc: 'Fluid-resistant mask (type IIR).', model: M.custom([['box', [0.17, 0.09, 0.02], 'accentblue', [0, 0.045, 0]], ['cyl', 0.002, 0.08, 'white', [-0.09, 0.005, 0], [0, 0, -90]], ['cyl', 0.002, 0.08, 'white', [0.09, 0.005, 0], [0, 0, 90]]], [0, 0.09, 0], [0, 0.045, 0], 0.3) },
  { type: 'n95_respirator', title: 'FFP3 / N95 respirator', section: 'Infection control', labs: [N, B], arch: 'wearable', small: true, desc: 'Fit-tested respirator for airborne infections (TB, measles).', model: M.custom([['sph', 0.065, 'white', [0, 0.04, 0], [1, 0.7, 0.8]], ['cyl', 0.012, 0.01, 'graphite', [0, 0.04, -0.05], [90, 0, 0]]], [0, 0.08, 0], [0, 0.04, 0], 0.3) },
  { type: 'plastic_apron', title: 'Disposable plastic apron', section: 'Infection control', labs: [N], arch: 'wearable', small: true, desc: 'Single-use apron for direct patient care.', model: M.pack(0.18, 0.03, 0.22, 'white', 'APRONS') },
  { type: 'isolation_gown', title: 'Isolation gown', section: 'Infection control', labs: [N], arch: 'wearable', small: true, desc: 'Long-sleeved fluid-repellent gown for isolation and splashes.', model: M.pack(0.26, 0.05, 0.32, 'yellow', 'GOWN') },
  { type: 'sterile_gloves', title: 'Sterile gloves', section: 'Infection control', labs: [N], arch: 'wearable', small: true, desc: 'Sterile pair for aseptic procedures (catheters, dressings).', model: M.pack(0.12, 0.015, 0.2, 'white', 'STERILE') },
  { type: 'hair_cap', title: 'Hair cap', section: 'Infection control', labs: [N, B], arch: 'wearable', small: true, desc: 'Keeps hair out of the sterile field.', model: M.custom([['sph', 0.08, 'accentblue', [0, 0.02, 0], [1, 0.45, 1]]], [0, 0.05, 0], [0, 0.02, 0], 0.3) },

  // ── Safety equipment ──
  { type: 'fire_blanket', title: 'Fire blanket', section: 'Safety equipment', labs: [C, B, P], arch: 'tool', desc: 'Smother a small fire or a person whose clothes are alight.', model: M.custom([['box', [0.26, 0.3, 0.06], 'red', [0, 0.15, 0], null, 0.01], ['text', 'FIRE BLANKET', [0, 0.2, -0.031], 0.25, '#ffffff'], ['box', [0.05, 0.04, 0.02], 'white', [-0.08, 0.02, -0.035]], ['box', [0.05, 0.04, 0.02], 'white', [0.08, 0.02, -0.035]]], [0, 0.3, 0], [0, 0.15, 0], 0.6) },
  { type: 'fire_extinguisher', title: 'CO₂ fire extinguisher', section: 'Safety equipment', labs: [C, B, P, N], arch: 'tool', desc: 'For electrical and flammable-liquid fires (black band = CO₂).', model: M.custom([['cyl', 0.065, 0.52, 'red', [0, 0, 0]], ['cyl', 0.066, 0.06, 'black', [0, 0.38, 0]], ['solid', [0, 0, 0.066, 0, 0.05, 0.04, 0.02, 0.06, 0, 0.06], 'red', [0, 0.52, 0]], ['box', [0.12, 0.02, 0.03], 'black', [0.03, 0.6, 0]], ['cyl', 0.012, 0.25, 'black', [0.07, 0.35, 0], [0, 0, 20]]], [0, 0.62, 0], [0, 0.3, 0], 0.9) },
  { type: 'eye_wash', title: 'Eye-wash bottle', section: 'Safety equipment', labs: [C, B, N], arch: 'tool', small: true, desc: 'Sterile saline to rinse an eye for at least 10 minutes.', model: M.bottle(0.17, 0.035, 'green', 'white', { liquid: false, label: 'EYE WASH' }) },
  { type: 'spill_kit', title: 'Chemical spill kit', section: 'Safety equipment', labs: [C, B], arch: 'tool', desc: 'Absorbent and neutraliser for spills.', model: M.custom([['box', [0.3, 0.25, 0.2], 'yellow', [0, 0.125, 0], null, 0.01], ['text', 'SPILL KIT', [0, 0.17, -0.101], 0.3, '#111111']], [0, 0.25, 0], [0, 0.125, 0], 0.6) },
  { type: 'first_aid_kit', title: 'First-aid kit', section: 'Safety equipment', labs: [C, B, P, N], arch: 'tool', desc: 'Plasters, dressings, eye pads and burn gel.', model: M.custom([['box', [0.26, 0.17, 0.09], 'green', [0, 0.085, 0], null, 0.012], ['box', [0.05, 0.015, 0.002], 'white', [0, 0.1, -0.046]], ['box', [0.015, 0.05, 0.002], 'white', [0, 0.1, -0.046]], ['box', [0.08, 0.02, 0.02], 'black', [0, 0.18, 0]]], [0, 0.17, 0], [0, 0.085, 0], 0.5) },
  // ── Bench basics (every lab) ──
  { type: 'white_paper', title: 'White paper (A4 sheet)', section: 'Clamps & supports', labs: [C, B, P, N], arch: 'support', small: true, desc: 'Put it under a flask to see colour changes, trace light rays, or tip crystals onto it.', model: M.slab(0.21, 0.001, 0.297, 'paper') },
  { type: 'ruler_30', title: 'Ruler (30 cm)', section: 'Measuring', labs: [C, B, P, N], arch: 'tool', small: true, desc: 'Measures lengths to the nearest millimetre.', sim: { kind: 'ruler' }, model: M.custom([['box', [0.32, 0.003, 0.03], 'clear', [0, 0.0015, 0]], ['text', '0   5   10   15   20   25   30', [0, 0.0032, 0.006], 0.05, '#111111', [90, 0, 0]]], [0, 0.003, 0], [0, 0.0015, 0], 0.35) },
  { type: 'bench_mat', title: 'Absorbent bench mat', section: 'Clamps & supports', labs: [C, B, P, N], arch: 'support', desc: 'Soaks up small spills — work on it with chemicals, stains and body fluids.', model: M.slab(0.4, 0.003, 0.3, 'white') },
  { type: 'light_proof_box', title: 'Light-proof box (black cloth cover)', section: 'Clamps & supports', labs: [C, B, P], arch: 'support', desc: 'Put things inside to keep them in the dark: leaves for the dark control, an LDR or solar cell at 0 lux, seeds germinating in darkness.', sim: { dark: true }, model: M.custom([['box', [0.3, 0.004, 0.24], 'graphite', [0, 0.002, 0]], ['shell', [0, 0, 0.15, 0, 0.15, 0.22], 0.004, 'graphite']], [0, 0.22, 0], [0, 0.01, 0], 0.4) },
  { type: 'safety_screen', title: 'Safety screen', section: 'Safety equipment', labs: [C, P], arch: 'support', desc: 'Clear shield between you and a vigorous reaction.', model: M.custom([['box', [0.5, 0.4, 0.006], 'clear', [0, 0.2, 0]], ['box', [0.5, 0.02, 0.12], 'graphite', [0, 0.01, 0]]], [0, 0.02, -0.08], [0, 0.2, 0], 0.8) },
];

module.exports = { EXISTING, ITEMS, C, B, P, N, SCI, sel, opts };
