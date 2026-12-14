/**
 * Chemicals stocked in the store cupboards. Ids match the recipes in Unity's
 * Sim/Mixtures.cs (every id here must exist there; the .NET tests check it).
 */
const { o } = require('./dsl');

/** First choice for glassware: nothing in it. */
const EMPTY = o('empty', 'Empty (clean and dry)');

/** Liquids a bottle / beaker / tube / flask can start with. */
const SOLUTIONS = [
  o('water', 'Distilled water'),
  // Everyday water samples
  o('tap_water', 'Tap water'), o('rain_water', 'Rain water'), o('bottled_water', 'Bottled mineral water'), o('hard_water', 'Hard water (borehole)'),
  o('sea_water', 'Sea water'), o('muddy_water', 'Muddy river water'),
  // Buffers
  o('buffer_4', 'Buffer solution pH 4'), o('buffer_7', 'Buffer solution pH 7'), o('buffer_10', 'Buffer solution pH 10'),
  // Acids
  o('HCl', 'Hydrochloric acid (HCl)'), o('HNO3', 'Nitric acid (HNO₃)'), o('H2SO4', 'Sulfuric acid (H₂SO₄)'), o('CH3COOH', 'Ethanoic acid / vinegar (CH₃COOH)'),
  // Alkalis
  o('NaOH', 'Sodium hydroxide (NaOH)'), o('KOH', 'Potassium hydroxide (KOH)'), o('NH3', 'Ammonia solution (NH₃)'), o('CaOH2', 'Limewater (Ca(OH)₂)'),
  // Salts
  o('NaCl', 'Sodium chloride (NaCl)'), o('KCl', 'Potassium chloride (KCl)'), o('KBr', 'Potassium bromide (KBr)'), o('NaBr', 'Sodium bromide (NaBr)'), o('KI', 'Potassium iodide (KI)'),
  o('AgNO3', 'Silver nitrate (AgNO₃)'), o('BaCl2', 'Barium chloride (BaCl₂)'), o('PbNO32', 'Lead(II) nitrate (Pb(NO₃)₂)'), o('CaCl2', 'Calcium chloride (CaCl₂)'),
  o('CuSO4', 'Copper(II) sulfate (CuSO₄)'), o('CuCl2', 'Copper(II) chloride (CuCl₂)'), o('FeSO4', 'Iron(II) sulfate (FeSO₄)'), o('FeCl3', 'Iron(III) chloride (FeCl₃)'),
  o('MgSO4', 'Magnesium sulfate (MgSO₄)'), o('ZnSO4', 'Zinc sulfate (ZnSO₄)'), o('AlCl3', 'Aluminium chloride (AlCl₃)'), o('Al2SO43', 'Aluminium sulfate (Al₂(SO₄)₃)'),
  o('Na2SO4', 'Sodium sulfate (Na₂SO₄)'), o('KNO3', 'Potassium nitrate (KNO₃)'), o('NaNO3', 'Sodium nitrate (NaNO₃)'), o('NH4Cl', 'Ammonium chloride (NH₄Cl)'),
  o('LiCl', 'Lithium chloride (LiCl)'), o('SrCl2', 'Strontium chloride (SrCl₂)'),
  o('Na2CO3', 'Sodium carbonate (Na₂CO₃)'), o('NaHCO3', 'Sodium hydrogencarbonate (NaHCO₃)'), o('Na2S2O3', 'Sodium thiosulfate (Na₂S₂O₃)'),
  // Oxidising agents and organic liquids
  o('KMnO4', 'Potassium manganate(VII) (KMnO₄)'), o('K2Cr2O7', 'Potassium dichromate(VI) (K₂Cr₂O₇)'), o('bromine_water', 'Bromine water'),
  o('H2O2', 'Hydrogen peroxide (H₂O₂)'), o('ethanol', 'Ethanol'), o('cyclohexene', 'Cyclohexene (an alkene)'), o('hexane', 'Hexane (an alkane)'),
  // Biology solutions
  o('glucose_sol', 'Glucose solution'), o('sucrose_sol', 'Sucrose (sugar) solution'), o('starch_sol', 'Starch solution (1%)'), o('vitc_sol', 'Vitamin C (ascorbic acid) solution'),
  o('yeast_susp', 'Yeast suspension'), o('saline', 'Saline 0.9% (sodium chloride)'),
  // Household
  o('soap_sol', 'Soap solution'), o('red_cabbage', 'Red cabbage extract (natural indicator)'),
];

/** Solids and samples (a spatula / small piece at a time). */
const SUBSTANCES = [
  // Metals
  o('Mg', 'Magnesium ribbon'), o('Zn', 'Zinc granules'), o('Fe', 'Iron filings'), o('Cu', 'Copper turnings'), o('Al', 'Aluminium foil'), o('Ca', 'Calcium granules'),
  // Compounds
  o('CaCO3', 'Marble chips (CaCO₃)'), o('CuCO3', 'Copper(II) carbonate (green powder)'), o('CuO', 'Copper(II) oxide powder'), o('MnO2', 'Manganese(IV) oxide (catalyst)'),
  o('NaCl_s', 'Salt (NaCl)'), o('CuSO4_s', 'Copper sulfate crystals'), o('NaHCO3', 'Sodium hydrogencarbonate (baking soda)'), o('Na2CO3_s', 'Sodium carbonate powder'),
  o('NH4NO3', 'Ammonium nitrate (gets cold)'), o('NH4Cl_s', 'Ammonium chloride crystals'), o('ice', 'Crushed ice'),
  // Food and biology samples
  o('glucose', 'Glucose powder'), o('sucrose', 'Sugar (sucrose)'), o('starch', 'Starch powder'),
  o('milk', 'Milk'), o('egg_white', 'Egg white'), o('bread', 'Bread'), o('apple_juice', 'Apple juice'), o('orange_juice', 'Orange juice (fresh)'), o('lemon_juice', 'Lemon juice'),
  o('honey', 'Honey'), o('vegetable_oil', 'Vegetable oil'), o('butter', 'Butter'), o('peanut', 'Crushed peanuts'), o('potato', 'Potato (chopped)'), o('liver', 'Liver (chopped)'),
  o('banana', 'Ripe banana (mashed)'), o('rice', 'Cooked rice'), o('beans', 'Beans (mashed)'), o('cassava', 'Cassava flour'),
  // Everyday materials
  o('chalk', 'Chalk (powdered calcium carbonate)'), o('eggshell', 'Eggshell (crushed)'), o('antacid', 'Antacid tablet (crushed)'),
  o('effervescent', 'Effervescent tablet'), o('soap_flakes', 'Soap flakes'), o('alum', 'Alum (water treatment)'),
  o('nail', 'Iron nail (clean)'), o('sand', 'Clean sand'), o('gravel', 'Gravel'), o('charcoal', 'Activated charcoal'),
];

/** Dropping-bottle reagents (about 1 mL per use). */
const REAGENTS = [
  o('universal', 'Universal indicator'), o('phenolphthalein', 'Phenolphthalein'), o('methyl_orange', 'Methyl orange'), o('bromothymol_blue', 'Bromothymol blue'), o('litmus', 'Litmus'),
  o('hydrogencarbonate_ind', 'Hydrogencarbonate indicator (CO₂)'),
  o('iodine', 'Iodine solution (starch test)'), o('benedicts', "Benedict's reagent (sugar test)"), o('biuret', 'Biuret reagent (protein test)'), o('ethanol', 'Ethanol (fat test)'),
  o('dcpip', 'DCPIP (vitamin C test)'), o('bromine_water', 'Bromine water (alkene test)'), o('KMnO4', 'Acidified potassium manganate(VII)'),
  o('CaOH2', 'Limewater (CO₂ test)'), o('AgNO3', 'Silver nitrate (halide test)'), o('BaCl2', 'Barium chloride (sulfate test)'), o('NaOH', 'Sodium hydroxide (cation test)'), o('NH3', 'Ammonia solution (cation test)'),
  o('HCl', 'Hydrochloric acid (dilute)'), o('HNO3', 'Nitric acid (dilute)'),
  o('red_cabbage', 'Red cabbage extract (natural indicator)'), o('beetroot', 'Beetroot extract (natural indicator)'),
  o('turmeric', 'Turmeric extract (natural indicator)'), o('hibiscus', 'Hibiscus extract (natural indicator)'), o('soap_sol', 'Soap solution (hardness test)'),
  o('amylase', 'Amylase (enzyme)'), o('lipase', 'Lipase (enzyme)'), o('pepsin', 'Pepsin (enzyme)'), o('catalase_sol', 'Catalase (enzyme)'), o('protease', 'Protease (enzyme)'),
];

module.exports = { EMPTY, SOLUTIONS, SUBSTANCES, REAGENTS };
