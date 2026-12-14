// ECH Labs — general solution chemistry for any container (beaker, test tube, cylinder, dish…).
// Pure C# (no Unity): what is in the container, its pH, temperature, colour, precipitates,
// gases and the reactions between them. Used by student-designed experiments as well as by
// built-in labs. Science is simplified but directionally right and quantitative where school
// experiments measure something (pH, temperature rise, gas, rates, food tests, enzymes, osmosis).
//
// Bookkeeping: strong ions are tracked as ions (Na+, Cl-, Cu2+…); H+ and OH- are NOT tracked —
// they follow from charge balance. Weak acid/base systems (ethanoic acid, ammonia, carbonate,
// fatty acids) are tracked as totals and speciated from pH. Big biological molecules (starch,
// protein, lipid) are tracked in grams; everything else in mol.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace ECHLabs.Sim
{
    public enum SpeciesKind { Ion, Weak, Molecule, Grams, Solid, Precipitate, Enzyme, Indicator }

    public sealed class Species
    {
        public string Id, Name;
        public SpeciesKind Kind;
        public int Charge;           // strong ions
        public double MolarMass;     // g/mol (Grams kind: 1)
        public bool StaysBehind;     // large solids that do not pour out with the liquid
        public double DensityGcm3;   // solids: for volume displacement
        public Species(string id, string name, SpeciesKind kind, double molarMass, int charge = 0, bool stays = false, double density = 2.5)
        { Id = id; Name = name; Kind = kind; MolarMass = molarMass; Charge = charge; StaysBehind = stays; DensityGcm3 = density; }
    }

    /// <summary>What a reagent bottle / dropper / sample jar adds: species per litre (solutions) or per gram (solids).</summary>
    public sealed class Recipe
    {
        public string Id, Name;
        public bool Solid;            // per gram added, else per litre at 1 M (scaled by conc)
        public double WaterMlPerUnit; // solids/samples that bring water (milk, juice…) per gram
        public double HeatJPerMol;    // heat ABSORBED when dissolved, J/mol (positive = gets colder, negative = warms up)
        public Dictionary<string, double> Adds;
        public bool FixedStrength;    // reagents with a fixed recipe (Benedict's, 1% starch…): conc is ignored
        public Recipe(string id, string name, bool solid, Dictionary<string, double> adds, double waterMl = 0, double heat = 0, bool fixedStrength = false)
        { Id = id; Name = name; Solid = solid; Adds = adds; WaterMlPerUnit = waterMl; HeatJPerMol = heat; FixedStrength = fixedStrength; }
    }

    public static class Chem
    {
        public const double Kw = 1e-14, RoomC = 20, WaterCp = 4.18;
        /// <summary>Water boils at about 95 °C in Kigali (1 567 m, air pressure ≈ 84 kPa), not 100 °C.</summary>
        public const double BoilingC = 95.0;
        /// <summary>Saturated vapour pressure of water (kPa), Magnus formula: 2.3 at 20 °C, 84 at 95 °C.</summary>
        public static double VapourKPa(double tC) => 0.61094 * Math.Exp(17.625 * tC / (tC + 243.04));

        static readonly Dictionary<string, Species> species = new Dictionary<string, Species>();
        static void S(Species s) => species[s.Id] = s;

        public static readonly Dictionary<string, Recipe> Recipes = new Dictionary<string, Recipe>();
        static void R(Recipe r) => Recipes[r.Id] = r;
        static Dictionary<string, double> D(params object[] kv) { var d = new Dictionary<string, double>(); for (int i = 0; i < kv.Length; i += 2) d[(string)kv[i]] = Convert.ToDouble(kv[i + 1], CultureInfo.InvariantCulture); return d; }

        static Chem()
        {
            // Strong ions
            S(new Species("Na+", "sodium ions", SpeciesKind.Ion, 23, 1)); S(new Species("K+", "potassium ions", SpeciesKind.Ion, 39, 1));
            S(new Species("Ag+", "silver ions", SpeciesKind.Ion, 108, 1)); S(new Species("Ba2+", "barium ions", SpeciesKind.Ion, 137, 2));
            S(new Species("Cu2+", "copper(II) ions", SpeciesKind.Ion, 63.5, 2)); S(new Species("Fe2+", "iron(II) ions", SpeciesKind.Ion, 56, 2));
            S(new Species("Fe3+", "iron(III) ions", SpeciesKind.Ion, 56, 3)); S(new Species("Mg2+", "magnesium ions", SpeciesKind.Ion, 24, 2));
            S(new Species("Zn2+", "zinc ions", SpeciesKind.Ion, 65, 2)); S(new Species("Ca2+", "calcium ions", SpeciesKind.Ion, 40, 2));
            S(new Species("Cl-", "chloride ions", SpeciesKind.Ion, 35.5, -1)); S(new Species("NO3-", "nitrate ions", SpeciesKind.Ion, 62, -1));
            S(new Species("SO4", "sulfate ions", SpeciesKind.Ion, 96, -2)); S(new Species("I-", "iodide ions", SpeciesKind.Ion, 127, -1));
            S(new Species("S2O3", "thiosulfate ions", SpeciesKind.Ion, 112, -2));
            // Weak systems (totals)
            S(new Species("CH3COOH", "ethanoic acid", SpeciesKind.Weak, 60)); S(new Species("NH3", "ammonia", SpeciesKind.Weak, 17));
            S(new Species("CO3", "carbonate", SpeciesKind.Weak, 60)); S(new Species("fattyAcid", "fatty acids", SpeciesKind.Weak, 280));
            // Molecules
            S(new Species("H2O2", "hydrogen peroxide", SpeciesKind.Molecule, 34)); S(new Species("glucose", "glucose", SpeciesKind.Molecule, 180));
            S(new Species("maltose", "maltose", SpeciesKind.Molecule, 342)); S(new Species("sucrose", "sucrose", SpeciesKind.Molecule, 342));
            S(new Species("lactose", "lactose", SpeciesKind.Molecule, 342)); S(new Species("ethanol", "ethanol", SpeciesKind.Molecule, 46));
            S(new Species("I2", "iodine", SpeciesKind.Molecule, 254)); S(new Species("benedict", "Benedict's reagent", SpeciesKind.Molecule, 160));
            S(new Species("biuret", "biuret reagent", SpeciesKind.Molecule, 160)); S(new Species("aminoAcids", "amino acids", SpeciesKind.Molecule, 110));
            // Big molecules in grams
            S(new Species("starch", "starch", SpeciesKind.Grams, 1)); S(new Species("protein", "protein", SpeciesKind.Grams, 1)); S(new Species("lipid", "fat/oil", SpeciesKind.Grams, 1));
            // Enzymes (activity units)
            S(new Species("amylase", "amylase", SpeciesKind.Enzyme, 1)); S(new Species("catalase", "catalase", SpeciesKind.Enzyme, 1));
            S(new Species("lipase", "lipase", SpeciesKind.Enzyme, 1)); S(new Species("pepsin", "pepsin", SpeciesKind.Enzyme, 1));
            // Solids that react (stay behind when pouring)
            S(new Species("Mg", "magnesium", SpeciesKind.Solid, 24.3, 0, true, 1.74)); S(new Species("Zn", "zinc", SpeciesKind.Solid, 65.4, 0, true, 7.14));
            S(new Species("Fe", "iron", SpeciesKind.Solid, 55.8, 0, true, 7.87)); S(new Species("Cu", "copper", SpeciesKind.Solid, 63.5, 0, true, 8.96));
            S(new Species("CaCO3", "calcium carbonate (marble chips)", SpeciesKind.Solid, 100, 0, true, 2.71));
            S(new Species("CuO", "copper(II) oxide", SpeciesKind.Solid, 79.5, 0, false, 6.3)); S(new Species("MnO2", "manganese(IV) oxide", SpeciesKind.Solid, 87, 0, true, 5.0));
            S(new Species("NaCl_s", "salt crystals", SpeciesKind.Solid, 58.5, 0, true, 2.16)); S(new Species("CuSO4_s", "blue copper sulfate crystals", SpeciesKind.Solid, 249.7, 0, true, 2.28));
            // Precipitates (pour out with the liquid)
            S(new Species("AgCl", "white precipitate (silver chloride)", SpeciesKind.Precipitate, 143.4)); S(new Species("AgI", "yellow precipitate (silver iodide)", SpeciesKind.Precipitate, 234.8));
            S(new Species("BaSO4", "white precipitate (barium sulfate)", SpeciesKind.Precipitate, 233.4)); S(new Species("CuOH2", "blue precipitate (copper(II) hydroxide)", SpeciesKind.Precipitate, 97.6));
            S(new Species("FeOH2", "green precipitate (iron(II) hydroxide)", SpeciesKind.Precipitate, 89.9)); S(new Species("FeOH3", "orange-brown precipitate (iron(III) hydroxide)", SpeciesKind.Precipitate, 106.9));
            S(new Species("MgOH2", "white precipitate (magnesium hydroxide)", SpeciesKind.Precipitate, 58.3)); S(new Species("CaCO3_ppt", "white precipitate (calcium carbonate)", SpeciesKind.Precipitate, 100));
            S(new Species("S", "pale yellow cloudiness (sulfur)", SpeciesKind.Precipitate, 32)); S(new Species("Cu2O", "brick-red precipitate (copper(I) oxide)", SpeciesKind.Precipitate, 143));
            S(new Species("Ag", "grey crystals (silver)", SpeciesKind.Precipitate, 108)); S(new Species("Cu_dep", "pink-brown copper coating", SpeciesKind.Precipitate, 63.5));
            // Indicators (tiny amounts; colour only)
            // ── Inventory additions: more ions, redox reagents, organic tests, food samples ──
            S(new Species("Pb2+", "lead(II) ions", SpeciesKind.Ion, 207, 2)); S(new Species("Al3+", "aluminium ions", SpeciesKind.Ion, 27, 3));
            S(new Species("Li+", "lithium ions", SpeciesKind.Ion, 7, 1)); S(new Species("Sr2+", "strontium ions", SpeciesKind.Ion, 87.6, 2));
            S(new Species("Br-", "bromide ions", SpeciesKind.Ion, 80, -1)); S(new Species("MnO4-", "manganate(VII) ions", SpeciesKind.Ion, 119, -1));
            S(new Species("Mn2+", "manganese(II) ions", SpeciesKind.Ion, 55, 2)); S(new Species("Cr2O7", "dichromate(VI) ions", SpeciesKind.Ion, 216, -2));
            S(new Species("Cr3+", "chromium(III) ions", SpeciesKind.Ion, 52, 3));
            S(new Species("Br2", "bromine", SpeciesKind.Molecule, 160)); S(new Species("alkene", "cyclohexene (alkene)", SpeciesKind.Molecule, 82));
            S(new Species("alkane", "hexane (alkane)", SpeciesKind.Molecule, 86)); S(new Species("dibromo", "dibromoalkane", SpeciesKind.Molecule, 242));
            S(new Species("vitC", "vitamin C (ascorbic acid)", SpeciesKind.Molecule, 176)); S(new Species("dcpip", "DCPIP (blue dye)", SpeciesKind.Molecule, 268));
            S(new Species("ethanal", "ethanal", SpeciesKind.Molecule, 44));
            S(new Species("yeast", "yeast cells", SpeciesKind.Grams, 1)); S(new Species("ice", "ice", SpeciesKind.Grams, 1));
            S(new Species("protease", "protease", SpeciesKind.Enzyme, 1));
            S(new Species("Ca", "calcium", SpeciesKind.Solid, 40.1, 0, true, 1.55)); S(new Species("Al", "aluminium", SpeciesKind.Solid, 27, 0, true, 2.70));
            S(new Species("CuCO3", "copper(II) carbonate (green powder)", SpeciesKind.Solid, 123.5, 0, false, 3.9));
            S(new Species("AgBr", "cream precipitate (silver bromide)", SpeciesKind.Precipitate, 187.8)); S(new Species("PbI2", "bright yellow precipitate (lead(II) iodide)", SpeciesKind.Precipitate, 461));
            S(new Species("PbCl2", "white precipitate (lead(II) chloride)", SpeciesKind.Precipitate, 278)); S(new Species("PbSO4", "white precipitate (lead(II) sulfate)", SpeciesKind.Precipitate, 303));
            S(new Species("ZnOH2", "white precipitate (zinc hydroxide)", SpeciesKind.Precipitate, 99.4)); S(new Species("AlOH3", "white precipitate (aluminium hydroxide)", SpeciesKind.Precipitate, 78));
            S(new Species("Pb", "grey crystals (lead)", SpeciesKind.Precipitate, 207)); S(new Species("Zn_dep", "grey zinc coating", SpeciesKind.Precipitate, 65.4));
            S(new Species("Fe_dep", "dark grey iron coating", SpeciesKind.Precipitate, 55.8));
            S(new Species("lacto", "lactic acid bacteria", SpeciesKind.Grams, 1));
            S(new Species("caramel", "brown caramel (melted, browned sugar)", SpeciesKind.Grams, 1)); S(new Species("char", "black carbon (charred sugar)", SpeciesKind.Grams, 1));
            S(new Species("KNO3_s", "white potassium nitrate crystals", SpeciesKind.Solid, 101.1, 0, true, 2.11)); S(new Species("sucrose_s", "sugar crystals", SpeciesKind.Solid, 342.3, 0, true, 1.59));
            foreach (var ind in new[] { "universal", "phenolphthalein", "methyl_orange", "bromothymol_blue", "litmus", "hydrogencarbonate", "red_cabbage", "beetroot", "turmeric", "hibiscus" })
                S(new Species("ind:" + ind, ind.Replace('_', ' ') + " indicator", SpeciesKind.Indicator, 300));
            // ── Everyday materials (water samples, chalk, antacids, soap, nails, water treatment) ──
            // Solids measured in grams use molar mass 1 (amount = grams); density gives their volume.
            S(new Species("citrate", "citric acid", SpeciesKind.Ion, 64, -1)); // one acidic H per 64 g
            S(new Species("CaCO3_pow", "powdered chalk (calcium carbonate)", SpeciesKind.Solid, 100, 0, true, 2.71));
            S(new Species("scum", "grey-white scum (calcium/magnesium soap)", SpeciesKind.Precipitate, 600));
            S(new Species("CuNH3", "deep blue copper–ammonia complex", SpeciesKind.Ion, 131.5, 2));
            S(new Species("ZnNH3", "zinc–ammonia complex", SpeciesKind.Ion, 133, 2));
            S(new Species("O2aq", "dissolved oxygen", SpeciesKind.Molecule, 32));
            S(new Species("dye", "brown dissolved colour", SpeciesKind.Molecule, 300));
            S(new Species("silt", "brown mud (suspended silt)", SpeciesKind.Precipitate, 1));
            S(new Species("sediment", "mud settled at the bottom", SpeciesKind.Solid, 1, 0, true, 2.0));
            S(new Species("nail", "iron nail", SpeciesKind.Solid, 1, 0, true, 7.87));
            S(new Species("rust", "orange-brown rust", SpeciesKind.Solid, 1, 0, true, 3.6));
            S(new Species("sand", "sand", SpeciesKind.Solid, 1, 0, true, 2.65));
            S(new Species("gravel", "gravel", SpeciesKind.Solid, 1, 0, true, 2.65));
            S(new Species("charcoal", "charcoal (activated)", SpeciesKind.Solid, 1, 0, true, 0.6));

            // ── Solutions (per litre at 1 mol/dm³; the bottle's conc scales them) ──
            R(new Recipe("water", "Distilled water", false, D()));
            R(new Recipe("HCl", "Hydrochloric acid", false, D("Cl-", 1)));
            R(new Recipe("HNO3", "Nitric acid", false, D("NO3-", 1)));
            R(new Recipe("H2SO4", "Sulfuric acid", false, D("SO4", 1)));
            R(new Recipe("CH3COOH", "Ethanoic acid (vinegar)", false, D("CH3COOH", 1)));
            R(new Recipe("NaOH", "Sodium hydroxide", false, D("Na+", 1)));
            R(new Recipe("KOH", "Potassium hydroxide", false, D("K+", 1)));
            R(new Recipe("NH3", "Ammonia solution", false, D("NH3", 1)));
            R(new Recipe("CaOH2", "Limewater (calcium hydroxide)", false, D("Ca2+", 0.02), fixedStrength: true));
            R(new Recipe("NaCl", "Sodium chloride", false, D("Na+", 1, "Cl-", 1)));
            R(new Recipe("KI", "Potassium iodide", false, D("K+", 1, "I-", 1)));
            R(new Recipe("AgNO3", "Silver nitrate", false, D("Ag+", 1, "NO3-", 1)));
            R(new Recipe("BaCl2", "Barium chloride", false, D("Ba2+", 1, "Cl-", 2)));
            R(new Recipe("CuSO4", "Copper(II) sulfate", false, D("Cu2+", 1, "SO4", 1)));
            R(new Recipe("FeSO4", "Iron(II) sulfate", false, D("Fe2+", 1, "SO4", 1)));
            R(new Recipe("FeCl3", "Iron(III) chloride", false, D("Fe3+", 1, "Cl-", 3)));
            R(new Recipe("MgSO4", "Magnesium sulfate", false, D("Mg2+", 1, "SO4", 1)));
            R(new Recipe("ZnSO4", "Zinc sulfate", false, D("Zn2+", 1, "SO4", 1)));
            R(new Recipe("Na2CO3", "Sodium carbonate", false, D("Na+", 2, "CO3", 1)));
            R(new Recipe("Na2S2O3", "Sodium thiosulfate", false, D("Na+", 2, "S2O3", 1)));
            R(new Recipe("H2O2", "Hydrogen peroxide", false, D("H2O2", 1)));
            R(new Recipe("glucose_sol", "Glucose solution", false, D("glucose", 1)));
            R(new Recipe("sucrose_sol", "Sucrose solution", false, D("sucrose", 1)));
            R(new Recipe("starch_sol", "Starch solution (1%)", false, D("starch", 10), fixedStrength: true));
            R(new Recipe("ethanol", "Ethanol", false, D("ethanol", 17), fixedStrength: true));
            // Reagents (droppers; fixed strength)
            R(new Recipe("benedicts", "Benedict's reagent", false, D("benedict", 0.1, "Na+", 0.2, "CO3", 0.1), fixedStrength: true));
            R(new Recipe("biuret", "Biuret reagent", false, D("biuret", 0.05, "Na+", 0.5), fixedStrength: true));
            R(new Recipe("iodine", "Iodine solution", false, D("I2", 0.01, "K+", 0.02, "I-", 0.02), fixedStrength: true));
            R(new Recipe("universal", "Universal indicator", false, D("ind:universal", 0.001), fixedStrength: true));
            R(new Recipe("phenolphthalein", "Phenolphthalein", false, D("ind:phenolphthalein", 0.001), fixedStrength: true));
            R(new Recipe("methyl_orange", "Methyl orange", false, D("ind:methyl_orange", 0.001), fixedStrength: true));
            R(new Recipe("bromothymol_blue", "Bromothymol blue", false, D("ind:bromothymol_blue", 0.001), fixedStrength: true));
            R(new Recipe("litmus", "Litmus solution", false, D("ind:litmus", 0.001), fixedStrength: true));
            R(new Recipe("amylase", "Amylase solution (1%)", false, D("amylase", 10), fixedStrength: true));
            R(new Recipe("lipase", "Lipase solution", false, D("lipase", 10), fixedStrength: true));
            R(new Recipe("pepsin", "Pepsin solution", false, D("pepsin", 10), fixedStrength: true));
            R(new Recipe("catalase_sol", "Catalase solution", false, D("catalase", 20), fixedStrength: true));

            // ── Inventory solutions and reagents ──
            R(new Recipe("KCl", "Potassium chloride", false, D("K+", 1, "Cl-", 1)));
            R(new Recipe("KBr", "Potassium bromide", false, D("K+", 1, "Br-", 1)));
            R(new Recipe("NaBr", "Sodium bromide", false, D("Na+", 1, "Br-", 1)));
            R(new Recipe("PbNO32", "Lead(II) nitrate", false, D("Pb2+", 1, "NO3-", 2)));
            R(new Recipe("CaCl2", "Calcium chloride", false, D("Ca2+", 1, "Cl-", 2)));
            R(new Recipe("CuCl2", "Copper(II) chloride", false, D("Cu2+", 1, "Cl-", 2)));
            R(new Recipe("AlCl3", "Aluminium chloride", false, D("Al3+", 1, "Cl-", 3)));
            R(new Recipe("Al2SO43", "Aluminium sulfate", false, D("Al3+", 2, "SO4", 3)));
            R(new Recipe("Na2SO4", "Sodium sulfate", false, D("Na+", 2, "SO4", 1)));
            R(new Recipe("KNO3", "Potassium nitrate", false, D("K+", 1, "NO3-", 1)));
            R(new Recipe("NaNO3", "Sodium nitrate", false, D("Na+", 1, "NO3-", 1)));
            R(new Recipe("NH4Cl", "Ammonium chloride", false, D("NH3", 1, "Cl-", 1)));
            R(new Recipe("LiCl", "Lithium chloride", false, D("Li+", 1, "Cl-", 1)));
            R(new Recipe("SrCl2", "Strontium chloride", false, D("Sr2+", 1, "Cl-", 2)));
            // Redox reagents are used acidified, at the usual school strength.
            R(new Recipe("KMnO4", "Acidified potassium manganate(VII)", false, D("K+", 0.02, "MnO4-", 0.02, "SO4", 0.5), fixedStrength: true));
            R(new Recipe("K2Cr2O7", "Acidified potassium dichromate(VI)", false, D("K+", 0.2, "Cr2O7", 0.1, "SO4", 0.5), fixedStrength: true));
            R(new Recipe("bromine_water", "Bromine water", false, D("Br2", 0.02), fixedStrength: true));
            R(new Recipe("cyclohexene", "Cyclohexene", false, D("alkene", 9.8), fixedStrength: true));
            R(new Recipe("hexane", "Hexane", false, D("alkane", 7.6), fixedStrength: true));
            R(new Recipe("vitc_sol", "Vitamin C solution", false, D("vitC", 1)));
            R(new Recipe("yeast_susp", "Yeast suspension", false, D("yeast", 20), fixedStrength: true));
            R(new Recipe("saline", "Saline 0.9%", false, D("Na+", 0.154, "Cl-", 0.154), fixedStrength: true));
            R(new Recipe("dcpip", "DCPIP solution", false, D("dcpip", 0.001), fixedStrength: true));
            R(new Recipe("protease", "Protease solution", false, D("protease", 10), fixedStrength: true));
            // Dilute sodium hydrogencarbonate at equilibrium with air: red at pH ≈ 8.3.
            R(new Recipe("hydrogencarbonate_ind", "Hydrogencarbonate indicator", false, D("ind:hydrogencarbonate", 0.001, "Na+", 0.001, "CO3", 0.001), fixedStrength: true));
            // Natural indicators (plant extracts).
            R(new Recipe("red_cabbage", "Red cabbage extract", false, D("ind:red_cabbage", 0.001), fixedStrength: true));
            R(new Recipe("beetroot", "Beetroot extract", false, D("ind:beetroot", 0.001), fixedStrength: true));
            R(new Recipe("turmeric", "Turmeric extract", false, D("ind:turmeric", 0.001), fixedStrength: true));
            R(new Recipe("hibiscus", "Hibiscus (roselle) extract", false, D("ind:hibiscus", 0.001), fixedStrength: true));
            // Water samples (typical Rwandan / East African values). Hydrogencarbonate is the CO3 total.
            R(new Recipe("tap_water", "Tap water", false, D("Ca2+", 0.001, "Mg2+", 0.0004, "Na+", 0.0005, "Cl-", 0.0012, "CO3", 0.00222), fixedStrength: true));
            R(new Recipe("rain_water", "Rain water", false, D("CO3", 0.000013, "NO3-", 0.000002), fixedStrength: true));
            R(new Recipe("bottled_water", "Bottled mineral water", false, D("Ca2+", 0.0005, "Mg2+", 0.0002, "Na+", 0.0003, "Cl-", 0.0003, "CO3", 0.0015), fixedStrength: true));
            R(new Recipe("hard_water", "Hard water (borehole)", false, D("Ca2+", 0.004, "Mg2+", 0.0015, "Na+", 0.001, "Cl-", 0.004, "SO4", 0.001, "CO3", 0.006), fixedStrength: true));
            R(new Recipe("sea_water", "Sea water", false, D("Na+", 0.47, "Mg2+", 0.053, "Ca2+", 0.01, "K+", 0.01, "Cl-", 0.5477, "SO4", 0.028, "CO3", 0.0023), fixedStrength: true));
            R(new Recipe("muddy_water", "Muddy river water", false, D("silt", 2.0, "dye", 0.0002, "Ca2+", 0.0008, "Na+", 0.0004, "Cl-", 0.0008, "CO3", 0.0016), fixedStrength: true));
            // Buffer solutions (weak acid / conjugate base pairs).
            R(new Recipe("buffer_4", "Buffer solution pH 4", false, D("CH3COOH", 0.1, "Na+", 0.0153), fixedStrength: true));
            R(new Recipe("buffer_7", "Buffer solution pH 7", false, D("CO3", 0.1, "Na+", 0.0818), fixedStrength: true));
            R(new Recipe("buffer_10", "Buffer solution pH 10", false, D("NH3", 0.1, "Cl-", 0.01515), fixedStrength: true));
            R(new Recipe("soap_sol", "Soap solution", false, D("Na+", 0.02, "fattyAcid", 0.02), fixedStrength: true));

            // ── Solids and food samples (per gram) ──
            R(new Recipe("Al", "Aluminium foil", true, D("Al", 1 / 27.0)));
            R(new Recipe("Ca", "Calcium granules", true, D("Ca", 1 / 40.1)));
            R(new Recipe("CuCO3", "Copper(II) carbonate", true, D("CuCO3", 1 / 123.5)));
            R(new Recipe("NH4Cl_s", "Ammonium chloride crystals", true, D("NH3", 1 / 53.5, "Cl-", 1 / 53.5), heat: 14800));
            R(new Recipe("ice", "Crushed ice", true, D("ice", 1)));
            // Juices per gram: pH, sugars (°Brix) and vitamin C from food tables. Citric/malic acid is modelled as an
            // equivalent weak acid (plus a little strong acid for lemon's pH 2.3).
            R(new Recipe("orange_juice", "Orange juice", true, D("vitC", 2.8e-6, "glucose", 0.06 / 180, "sucrose", 0.045 / 342, "CH3COOH", 1.2e-5), waterMl: 0.88));      // pH ≈ 3.4, ≈ 11 °Brix, 50 mg vit C/100 g
            R(new Recipe("lemon_juice", "Lemon juice", true, D("vitC", 2.2e-6, "glucose", 0.025 / 180, "citrate", 5e-6, "CH3COOH", 2.5e-4), waterMl: 0.9)); // pH ≈ 2.3, 39 mg vit C/100 g
            R(new Recipe("butter", "Butter", true, D("lipid", 0.81, "protein", 0.01), waterMl: 0.16));
            R(new Recipe("peanut", "Crushed peanuts", true, D("lipid", 0.49, "protein", 0.26, "starch", 0.16)));
            R(new Recipe("banana", "Banana", true, D("starch", 0.05, "glucose", 0.12 / 180, "sucrose", 0.024 / 342), waterMl: 0.75));
            R(new Recipe("rice", "Cooked rice", true, D("starch", 0.28, "protein", 0.027), waterMl: 0.68));
            R(new Recipe("beans", "Beans", true, D("protein", 0.09, "starch", 0.15), waterMl: 0.6));
            R(new Recipe("cassava", "Cassava flour", true, D("starch", 0.8, "protein", 0.01)));
            R(new Recipe("Mg", "Magnesium ribbon", true, D("Mg", 1 / 24.3)));
            R(new Recipe("Zn", "Zinc granules", true, D("Zn", 1 / 65.4)));
            R(new Recipe("Fe", "Iron filings", true, D("Fe", 1 / 55.8)));
            R(new Recipe("Cu", "Copper turnings", true, D("Cu", 1 / 63.5)));
            R(new Recipe("CaCO3", "Marble chips (calcium carbonate)", true, D("CaCO3", 1 / 100.0)));
            R(new Recipe("CuO", "Copper(II) oxide powder", true, D("CuO", 1 / 79.5)));
            R(new Recipe("MnO2", "Manganese(IV) oxide powder", true, D("MnO2", 1 / 87.0)));
            R(new Recipe("NaCl_s", "Salt (sodium chloride)", true, D("Na+", 1 / 58.5, "Cl-", 1 / 58.5), heat: 3900));
            R(new Recipe("CuSO4_s", "Copper sulfate crystals", true, D("Cu2+", 1 / 249.7, "SO4", 1 / 249.7), waterMl: 90 / 249.7, heat: 11500));
            R(new Recipe("NaHCO3", "Sodium hydrogencarbonate", true, D("Na+", 1 / 84.0, "CO3", 1 / 84.0), heat: 18700));
            R(new Recipe("Na2CO3_s", "Sodium carbonate powder", true, D("Na+", 2 / 106.0, "CO3", 1 / 106.0), heat: -26700));
            R(new Recipe("NH4NO3", "Ammonium nitrate", true, D("NH3", 1 / 80.0, "NO3-", 1 / 80.0), heat: 25700));
            R(new Recipe("glucose", "Glucose powder", true, D("glucose", 1 / 180.0)));
            R(new Recipe("sucrose", "Sugar (sucrose)", true, D("sucrose_s", 1 / 342.3))); // granulated: dissolves over a minute or two (faster stirred)
            R(new Recipe("KNO3_s", "Potassium nitrate crystals", true, D("K+", 1 / 101.1, "NO3-", 1 / 101.1), heat: 34900));
            R(new Recipe("starch", "Starch powder", true, D("starch", 1)));
            // Milk: pH ≈ 6.7, buffered (phosphate/citrate/casein — modelled with a CO₃ buffer of similar strength), with
            // a few lactic-acid bacteria that sour it slowly when warm (hours) and are killed by boiling.
            R(new Recipe("milk", "Milk", true, D("protein", 0.034, "lipid", 0.036, "lactose", 0.048 / 342, "CO3", 2.6e-5, "Na+", 1.8e-5, "lacto", 1e-6), waterMl: 0.87));
            R(new Recipe("egg_white", "Egg white", true, D("protein", 0.11), waterMl: 0.88));
            R(new Recipe("bread", "Bread", true, D("starch", 0.45, "protein", 0.09, "lipid", 0.03, "glucose", 0.02 / 180), waterMl: 0.37)); // ≈ 37 % water
            R(new Recipe("apple_juice", "Apple juice", true, D("glucose", 0.11 / 180, "CH3COOH", 1.1e-5, "vitC", 1e-7), waterMl: 0.88)); // pH ≈ 3.4, ≈ 11 °Brix
            R(new Recipe("honey", "Honey", true, D("glucose", 0.8 / 180), waterMl: 0.17));
            R(new Recipe("vegetable_oil", "Vegetable oil", true, D("lipid", 1)));
            R(new Recipe("potato", "Potato (chopped)", true, D("starch", 0.15, "catalase", 0.4), waterMl: 0.8));
            R(new Recipe("liver", "Liver (chopped)", true, D("catalase", 5, "protein", 0.2), waterMl: 0.7));
            R(new Recipe("chalk", "Chalk (powdered)", true, D("CaCO3_pow", 1 / 100.0)));
            R(new Recipe("eggshell", "Eggshell (crushed)", true, D("CaCO3", 0.95 / 100, "protein", 0.03)));
            // Antacid tablet: calcium carbonate + magnesium hydroxide in a starch binder.
            R(new Recipe("antacid", "Antacid tablet (crushed)", true, D("CaCO3_pow", 0.5 / 100, "MgOH2", 0.05 / 58.3, "starch", 0.3)));
            // Effervescent tablet: citric acid + sodium hydrogencarbonate react when wet.
            R(new Recipe("effervescent", "Effervescent tablet", true, D("Na+", 0.35 / 84, "CO3", 0.35 / 84, "citrate", 0.30 / 64, "vitC", 0.05 / 176)));
            R(new Recipe("alum", "Alum (potassium aluminium sulfate)", true, D("K+", 1 / 474.0, "Al3+", 1 / 474.0, "SO4", 2 / 474.0), waterMl: 0.45, heat: 42000));
            R(new Recipe("soap_flakes", "Soap flakes", true, D("Na+", 1 / 306.0, "fattyAcid", 1 / 306.0)));
            R(new Recipe("nail", "Iron nail", true, D("nail", 1)));
            R(new Recipe("sand", "Clean sand", true, D("sand", 1)));
            R(new Recipe("gravel", "Gravel", true, D("gravel", 1)));
            R(new Recipe("charcoal", "Charcoal (activated)", true, D("charcoal", 1)));
        }

        public static Species Get(string id) => species.TryGetValue(id, out var s) ? s : null;
        public static IEnumerable<string> SolutionIds => Recipes.Values.Where(r => !r.Solid).Select(r => r.Id);
        public static IEnumerable<string> SolidIds => Recipes.Values.Where(r => r.Solid).Select(r => r.Id);
        public static string NameOf(string recipe) => Recipes.TryGetValue(recipe ?? "", out var r) ? r.Name : recipe;

        // ─── pH ──────────────────────────────────────────────────────────────

        public const double KaAcetic = 1.8e-5, KaAmmonium = 5.6e-10, Ka1Carbonic = 4.5e-7, Ka2Carbonic = 4.7e-11, KaFatty = 1.6e-5;

        /// <summary>pH from charge balance, by bisection. Concentrations in mol/L.</summary>
        public static double PH(double netStrong, double acetic, double ammonia, double carbonate, double fatty)
        {
            double lo = -1.5, hi = 15.5;
            for (int i = 0; i < 70; i++)
            {
                double mid = (lo + hi) / 2, h = Math.Pow(10, -mid);
                double f = netStrong + h - Kw / h
                         - acetic * KaAcetic / (KaAcetic + h)
                         - fatty * KaFatty / (KaFatty + h)
                         + ammonia * h / (h + KaAmmonium)
                         - carbonate * (Ka1Carbonic * h + 2 * Ka1Carbonic * Ka2Carbonic) / (h * h + Ka1Carbonic * h + Ka1Carbonic * Ka2Carbonic);
                if (f > 0) lo = mid; else hi = mid; // f decreases with pH
            }
            return (lo + hi) / 2;
        }

        /// <summary>Colour of an indicator at a pH (linear RGBA).</summary>
        public static float[] IndicatorColor(string ind, double pH)
        {
            switch (ind)
            {
                case "universal":
                    {
                        // red (1) → orange → yellow → green (7) → blue → indigo → violet (14)
                        var stops = new[] { (1.0, new[] { 0.85f, 0.08f, 0.08f }), (4.0, new[] { 0.98f, 0.55f, 0.1f }), (6.0, new[] { 0.95f, 0.88f, 0.12f }), (7.0, new[] { 0.2f, 0.72f, 0.2f }), (9.0, new[] { 0.12f, 0.45f, 0.85f }), (11.0, new[] { 0.25f, 0.18f, 0.7f }), (13.0, new[] { 0.45f, 0.12f, 0.6f }) };
                        if (pH <= stops[0].Item1) return Rgba(stops[0].Item2, 0.8f);
                        for (int i = 1; i < stops.Length; i++)
                            if (pH <= stops[i].Item1) { float t = (float)((pH - stops[i - 1].Item1) / (stops[i].Item1 - stops[i - 1].Item1)); return Rgba(Lerp(stops[i - 1].Item2, stops[i].Item2, t), 0.8f); }
                        return Rgba(stops[stops.Length - 1].Item2, 0.8f);
                    }
                case "red_cabbage": return Stops(pH, (1.5, new[] { 0.85f, 0.1f, 0.25f }), (4.0, new[] { 0.78f, 0.2f, 0.5f }), (6.0, new[] { 0.5f, 0.2f, 0.62f }), (7.5, new[] { 0.32f, 0.28f, 0.75f }), (9.5, new[] { 0.15f, 0.5f, 0.6f }), (11.5, new[] { 0.2f, 0.65f, 0.25f }), (13.0, new[] { 0.9f, 0.85f, 0.2f }));
                case "hibiscus": return Stops(pH, (2.0, new[] { 0.88f, 0.08f, 0.2f }), (5.0, new[] { 0.8f, 0.25f, 0.45f }), (7.5, new[] { 0.45f, 0.3f, 0.5f }), (9.5, new[] { 0.25f, 0.55f, 0.35f }), (12.0, new[] { 0.65f, 0.7f, 0.2f }));
                case "beetroot": return Stops(pH, (9.0, new[] { 0.65f, 0.1f, 0.35f }), (11.0, new[] { 0.62f, 0.35f, 0.2f }), (13.0, new[] { 0.8f, 0.65f, 0.2f }));
                case "turmeric": return Stops(pH, (7.4, new[] { 0.95f, 0.8f, 0.1f }), (8.6, new[] { 0.92f, 0.45f, 0.1f }), (10.0, new[] { 0.65f, 0.15f, 0.1f }));
                case "hydrogencarbonate": return pH < 7.6 ? new[] { 0.95f, 0.8f, 0.15f, 0.8f } : pH < 8.0 ? new[] { 0.95f, 0.5f, 0.15f, 0.8f } : pH < 8.8 ? new[] { 0.85f, 0.15f, 0.2f, 0.8f } : new[] { 0.5f, 0.12f, 0.6f, 0.8f };
                case "litmus": return pH < 4.5 ? new[] { 0.85f, 0.15f, 0.2f, 0.75f } : pH > 8.3 ? new[] { 0.2f, 0.3f, 0.85f, 0.75f } : new[] { 0.55f, 0.2f, 0.6f, 0.75f };
                default:
                    if (Chemistry.Indicators.TryGetValue(ind, out var info))
                    {
                        float t = (float)Chemistry.IndicatorColorIndex(ind, pH);
                        var c = new float[4];
                        for (int k = 0; k < 4; k++) c[k] = info.FromRgba[k] + (info.ToRgba[k] - info.FromRgba[k]) * t;
                        return c;
                    }
                    return new[] { 0.9f, 0.95f, 1f, 0.15f };
            }
        }

        /// <summary>Colour from (pH, RGB) stops, interpolated.</summary>
        static float[] Stops(double pH, params (double, float[])[] stops)
        {
            if (pH <= stops[0].Item1) return Rgba(stops[0].Item2, 0.8f);
            for (int i = 1; i < stops.Length; i++)
                if (pH <= stops[i].Item1) { float t = (float)((pH - stops[i - 1].Item1) / (stops[i].Item1 - stops[i - 1].Item1)); return Rgba(Lerp(stops[i - 1].Item2, stops[i].Item2, t), 0.8f); }
            return Rgba(stops[stops.Length - 1].Item2, 0.8f);
        }

        static float[] Rgba(float[] rgb, float a) => new[] { rgb[0], rgb[1], rgb[2], a };
        static float[] Lerp(float[] a, float[] b, float t) => new[] { a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t };

        /// <summary>Rate multiplier for a chemical reaction (rate doubles every 10 °C).</summary>
        public static double Q10(double tC, double refC = 20) => Math.Pow(2, (tC - refC) / 10);

        /// <summary>Enzyme activity vs temperature (optimum ~37–40 °C, falls off above; denaturation handled separately).</summary>
        public static double EnzymeTemp(double tC) => tC <= 40 ? Math.Pow(2, (tC - 37) / 10) : Math.Pow(2, 0.3) * Math.Exp(-Math.Pow((tC - 40) / 9, 2));
        public static double EnzymePH(double pH, double optimum) => Math.Exp(-Math.Pow((pH - optimum) / 1.6, 2));
    }

    /// <summary>The contents of one container.</summary>
    public sealed class Mixture
    {
        public double WaterMl;
        public double TemperatureC = Chem.RoomC;
        public readonly Dictionary<string, double> Amount = new Dictionary<string, double>();
        /// <summary>Gas produced recently (mol, decays) — what a splint or limewater would detect.</summary>
        public readonly Dictionary<string, double> RecentGas = new Dictionary<string, double>();
        /// <summary>Gas produced in the last tick (mol/s) — fizzing, bubbles, delivery tubes.</summary>
        public readonly Dictionary<string, double> GasRate = new Dictionary<string, double>();
        public double TotalGasMl; // cumulative, at room conditions (24 dm³/mol) — gas syringes
        /// <summary>Fraction of each enzyme still working (0 = fully denatured).</summary>
        public readonly Dictionary<string, double> EnzymeAlive = new Dictionary<string, double>();
        public double PHValue = 7;
        public double ExtraVolumeMl; // immersed objects (measuring cylinder displacement)
        public string LastReaction;  // short description of the most recent change (for toasts)

        public double Get(string id) => Amount.TryGetValue(id, out var v) ? v : 0;
        public void Add(string id, double v) { var n = Get(id) + v; if (n <= 1e-15) Amount.Remove(id); else Amount[id] = n; }
        double L => Math.Max(LiquidMl, 1e-6) / 1000.0;
        public double Conc(string id) => LiquidMl > 0.01 ? Get(id) / L : 0;

        public double LiquidMl => Math.Max(0, WaterMl + Get("ethanol") * 58.4 + Get("lipid") / 0.92);
        public double VolumeMl => LiquidMl + SolidVolumeMl + ExtraVolumeMl;
        double SolidVolumeMl
        {
            get
            {
                double v = 0;
                foreach (var kv in Amount)
                {
                    var s = Chem.Get(kv.Key);
                    if (s != null && (s.Kind == SpeciesKind.Solid)) v += kv.Value * s.MolarMass / s.DensityGcm3;
                }
                return v;
            }
        }

        public double MassG
        {
            get
            {
                double m = WaterMl;
                foreach (var kv in Amount) { var s = Chem.Get(kv.Key); if (s != null) m += kv.Value * s.MolarMass; }
                return m;
            }
        }

        /// <summary>Heat needed to warm the contents by 1 K: water 4.18 J/g, oil 2.0, ethanol 2.44, ice 2.1,
        /// other solids about 0.8 J/g (plus a little for the glass). Oil warms about twice as fast as water.</summary>
        public double HeatCapacityJPerK
        {
            get
            {
                double c = WaterMl * Chem.WaterCp;
                foreach (var kv in Amount)
                {
                    if (kv.Value <= 0) continue;
                    var sp = Chem.Get(kv.Key);
                    if (sp == null) continue;
                    double g = kv.Value * sp.MolarMass;
                    switch (kv.Key)
                    {
                        case "ethanol": c += g * 2.44; break;
                        case "lipid": c += g * 2.0; break;
                        case "ice": c += g * 2.1; break;
                        default: if (sp.Kind == SpeciesKind.Solid || sp.Kind == SpeciesKind.Grams || sp.Kind == SpeciesKind.Precipitate) c += g * 0.8; break;
                    }
                }
                return Math.Max(c, 0.5 * Chem.WaterCp) + 5;
            }
        }

        // ─── Adding things ───────────────────────────────────────────────────

        /// <summary>Adds a solution (recipe at conc mol/dm³) or a solid/sample (grams).</summary>
        public void AddRecipe(string recipeId, double conc, double amount, double tempC = Chem.RoomC, bool solidAmount = false)
        {
            if (recipeId == null || !Chem.Recipes.TryGetValue(recipeId, out var r))
            {
                if (recipeId != null && Chemistry.Indicators.ContainsKey(recipeId)) { Add("ind:" + recipeId, 0.001 * amount / 1000); return; }
                r = Chem.Recipes["water"];
            }
            double heatBefore = HeatCapacityJPerK;
            double tBefore = TemperatureC;
            Shaken = false;
            if (r.Solid && conc > 0 && r.WaterMlPerUnit == 0 && amount > 0 && !solidAmount)
            {
                // A solid named as a solution ("NaHCO3, 0.1 M"): dissolve conc mol/dm³ of it in that much water.
                double molarMass = 1 / Math.Max(r.Adds.Values.Min(), 1e-9); // one formula unit (Na2CO3: 1/106, not 2/106)
                double grams = conc * amount / 1000 * molarMass;
                double cAdd = amount * Chem.WaterCp;
                TemperatureC = WaterMl + amount > 0 ? (tBefore * heatBefore + tempC * cAdd) / (heatBefore + cAdd) : tempC;
                WaterMl += amount;
                foreach (var kv in r.Adds) Add(kv.Key, kv.Value * grams);
            }
            else if (r.Solid)
            {
                foreach (var kv in r.Adds) Add(kv.Key, kv.Value * amount);
                // The solid comes in at its own temperature (ice straight from the freezer ≈ −2 °C).
                double tSolid = r.Id == "ice" ? -2 : tempC, capNow = HeatCapacityJPerK;
                if (capNow > heatBefore + 1e-9) TemperatureC = (tBefore * heatBefore + tSolid * (capNow - heatBefore)) / capNow;
                double water = r.WaterMlPerUnit * amount;
                WaterMl += water;
                if (r.HeatJPerMol != 0 && WaterMl > 0)
                {
                    double mol = r.Adds.Values.Min() * amount; // formula units dissolved
                    TemperatureC -= r.HeatJPerMol * mol / HeatCapacityJPerK;
                }
                LastReaction = $"Added {amount:0.##} g of {r.Name.ToLowerInvariant()}";
            }
            else
            {
                double scale = r.FixedStrength ? 1 : conc;
                double litres = amount / 1000.0;
                // Neutralisation heat: strong/weak acid meets strong/weak base.
                double acidHere = AcidCapacity(), baseHere = BaseCapacity();
                double addAcid = 0, addBase = 0;
                double addNet = 0;
                foreach (var kv in r.Adds)
                {
                    var s = Chem.Get(kv.Key);
                    double n = kv.Value * scale * litres;
                    if (s != null && s.Kind == SpeciesKind.Ion) addNet += s.Charge * n;
                    if (kv.Key == "CH3COOH") addAcid += n;
                    if (kv.Key == "NH3") addBase += n;
                }
                if (addNet < 0) addAcid += -addNet; else addBase += addNet;
                double neutralised = Math.Min(acidHere, addBase) + Math.Min(addAcid, baseHere);
                // Mix temperatures, then add the reaction heat.
                double cAdded = amount * Chem.WaterCp;
                TemperatureC = WaterMl + amount > 0 ? (tBefore * heatBefore + tempC * cAdded) / (heatBefore + cAdded) : tempC;
                WaterMl += amount;
                foreach (var kv in r.Adds) Add(kv.Key, kv.Value * scale * litres);
                // Water from a bottle has air dissolved in it (oxygen for rusting, respiration…).
                if (r.Id != "ethanol" && r.Id != "cyclohexene" && r.Id != "hexane") Add("O2aq", OxygenSaturation(tempC) * litres);
                if (neutralised > 0)
                {
                    TemperatureC += 57100 * neutralised / HeatCapacityJPerK;
                    LastReaction = "Neutralisation — the mixture warms up";
                }
            }
            Equilibrate();
        }

        /// <summary>Moves a fraction of the liquid (and what is dissolved/suspended in it) into another mixture.</summary>
        public void PourInto(Mixture target, double fraction)
        {
            fraction = Math.Min(Math.Max(fraction, 0), 1);
            if (fraction <= 0) return;
            double water = WaterMl * fraction;
            double heatT = target.HeatCapacityJPerK, heatS = water * Chem.WaterCp;
            double t = target.WaterMl + water > 0 ? (target.TemperatureC * heatT + TemperatureC * heatS) / (heatT + heatS) : TemperatureC;
            double acid = AcidCapacity() * fraction, bas = BaseCapacity() * fraction;
            double neutralised = Math.Min(target.AcidCapacity(), bas) + Math.Min(acid, target.BaseCapacity());
            WaterMl -= water;
            target.WaterMl += water;
            foreach (var kv in Amount.ToList())
            {
                var s = Chem.Get(kv.Key);
                if (s != null && s.StaysBehind) continue;
                double moved = kv.Value * fraction;
                Add(kv.Key, -moved);
                target.Add(kv.Key, moved);
            }
            foreach (var kv in EnzymeAlive) if (!target.EnzymeAlive.ContainsKey(kv.Key) || target.Get(kv.Key) <= 0) target.EnzymeAlive[kv.Key] = kv.Value;
            target.TemperatureC = t;
            if (neutralised > 0) { target.TemperatureC += 57100 * neutralised / target.HeatCapacityJPerK; target.LastReaction = "Neutralisation — the mixture warms up"; }
            target.Equilibrate();
            Equilibrate();
        }

        /// <summary>Strong-acid + weak-acid capacity (mol of H+ that a base could neutralise).</summary>
        public double AcidCapacity() => Math.Max(0, -NetStrongMol()) + Get("CH3COOH") * (PHValue < 7 ? 1 : 0) + Get("fattyAcid") * (PHValue < 7 ? 1 : 0);
        public double BaseCapacity() => Math.Max(0, NetStrongMol()) + Get("NH3") * (PHValue > 7 ? 1 : 0);

        public double NetStrongMol()
        {
            double net = 0;
            foreach (var kv in Amount) { var s = Chem.Get(kv.Key); if (s != null && s.Kind == SpeciesKind.Ion) net += s.Charge * kv.Value; }
            return net;
        }

        // ─── Equilibria (instant) ────────────────────────────────────────────

        public void Equilibrate()
        {
            if (LiquidMl < 0.01) { PHValue = 7; return; }
            for (int pass = 0; pass < 4; pass++)
            {
                bool changed = false;
                // Silver halides, barium sulfate: essentially complete.
                changed |= Precipitate("Ag+", "I-", 1, "AgI");
                changed |= Precipitate("Ag+", "Cl-", 1, "AgCl");
                changed |= Precipitate("Ba2+", "SO4", 1, "BaSO4");
                changed |= Precipitate("Ag+", "Br-", 1, "AgBr");
                changed |= Precipitate("Pb2+", "I-", 2, "PbI2");
                changed |= Precipitate("Pb2+", "SO4", 1, "PbSO4");
                if (Conc("Pb2+") * Conc("Cl-") * Conc("Cl-") > 1.7e-5) changed |= Precipitate("Pb2+", "Cl-", 2, "PbCl2");
                PHValue = ComputePH();
                // Hydroxides: precipitate while the solution is alkaline enough (excess strong base pays for OH-).
                changed |= Hydroxide("Fe3+", 3, 2.5, "FeOH3");
                changed |= Hydroxide("Cu2+", 2, 5.5, "CuOH2");
                changed |= Hydroxide("Fe2+", 2, 7.0, "FeOH2");
                changed |= Hydroxide("Mg2+", 2, 9.5, "MgOH2");
                changed |= Hydroxide("Al3+", 3, 4.0, "AlOH3");
                changed |= Hydroxide("Zn2+", 2, 6.5, "ZnOH2");
                // Amphoteric hydroxides dissolve again in excess alkali (aluminate / zincate).
                PHValue = ComputePH();
                if (PHValue > 12.3)
                {
                    foreach (var (ppt, ion) in new[] { ("AlOH3", "Al3+"), ("ZnOH2", "Zn2+") })
                        if (Get(ppt) > 0) { Add(ppt, -Get(ppt)); LastReaction = "The white precipitate dissolves in excess sodium hydroxide"; }
                }
                // Excess ammonia redissolves copper(II) and zinc hydroxides as ammine complexes.
                if (Conc("NH3") > 0.3)
                {
                    foreach (var (ppt, complex, msg) in new[] { ("CuOH2", "CuNH3", "The blue precipitate dissolves in excess ammonia to give a deep blue solution"), ("ZnOH2", "ZnNH3", "The white precipitate dissolves in excess ammonia") })
                    {
                        double n = Math.Min(Get(ppt), Get("NH3") / 4);
                        if (n <= 1e-12) continue;
                        // M(OH)2 + 4 NH3 → [M(NH3)4]2+ + 2 OH-: the complex ion carries the charge, so the pH rises.
                        Add(ppt, -n); Add(complex, n); Add("NH3", -4 * n); LastReaction = msg;
                        changed = true;
                    }
                }
                // Hard water + soap: calcium and magnesium ions make an insoluble scum instead of a lather.
                if (Get("fattyAcid") > 0 && (Get("Ca2+") > 0 || Get("Mg2+") > 0) && PHValue > 6)
                {
                    foreach (var ion in new[] { "Ca2+", "Mg2+" })
                    {
                        double n = Math.Min(Get(ion), Get("fattyAcid") / 2);
                        if (n <= 1e-12) continue;
                        Add(ion, -n); Add("fattyAcid", -2 * n); Add("scum", n);
                        LastReaction = "A grey-white scum forms (the water is hard)";
                        changed = true;
                    }
                }
                // Limewater + carbon dioxide → calcium carbonate (milky) while alkaline.
                if (Get("Ca2+") > 0 && Get("CO3") > 0 && PHValue > 8.5)
                {
                    double n = Math.Min(Get("Ca2+"), Get("CO3"));
                    Add("Ca2+", -n); Add("CO3", -n); Add("CaCO3_ppt", n);
                    LastReaction = "The solution turns milky (calcium carbonate)";
                    changed = true;
                }
                if (!changed) break;
            }
            PHValue = ComputePH();
        }

        bool Precipitate(string cation, string anion, double ratio, string ppt)
        {
            double n = Math.Min(Get(cation), Get(anion) / ratio);
            if (n <= 1e-12) return false;
            Add(cation, -n); Add(anion, -n * ratio); Add(ppt, n);
            LastReaction = "A " + Chem.Get(ppt).Name + " forms";
            return true;
        }

        bool Hydroxide(string cation, int charge, double pHStart, string ppt)
        {
            if (Get(cation) <= 0) return false;
            if (ComputePH() < pHStart) return false;
            // Hydroxide comes from excess strong alkali, or from weak bases: ammonia (→ ammonium) and
            // hydrogencarbonate (→ carbon dioxide). Charge balance then sets the new pH.
            double excessBase = Math.Max(0, NetStrongMol()) + 0.9 * Get("NH3") + 0.9 * Get("CO3");
            if (excessBase <= 1e-12) return false;
            double n = Math.Min(Get(cation), excessBase / charge);
            if (n <= 1e-12) return false;
            Add(cation, -n); Add(ppt, n);
            LastReaction = "A " + Chem.Get(ppt).Name + " forms";
            return true;
        }

        public double ComputePH()
        {
            if (LiquidMl < 0.01) return 7;
            double l = L;
            return Chem.PH(NetStrongMol() / l, Get("CH3COOH") / l, Get("NH3") / l, Get("CO3") / l, Get("fattyAcid") / l);
        }

        // ─── Kinetics (per tick) ─────────────────────────────────────────────

        /// <summary>Advances reactions by dt seconds. heatInW = heater power reaching the contents.</summary>
        /// <param name="coolingPerS">Newton cooling constant to the room (1/s) for this vessel and fill.</param>
        /// <param name="evaporationGPerSKPa">Open-surface evaporation (g of water per s per kPa of vapour-pressure
        /// difference); 0 for a stoppered bottle.</param>
        /// <param name="bathCoupling">How fast a bath / oven brings the contents to its temperature (1/s).</param>
        public void Step(double dt, double heatInW = 0, double coolingPerS = 0.004, double? bathC = null, double evaporationGPerSKPa = 0, double bathCoupling = 0.05)
        {
            GasRate.Clear();
            foreach (var k in RecentGas.Keys.ToList()) { RecentGas[k] *= Math.Exp(-dt / 25); if (RecentGas[k] < 1e-7) RecentGas.Remove(k); }
            if (LiquidMl < 0.01 && heatInW <= 0 && Get("ice") <= 0)
            {
                double toward = bathC ?? Chem.RoomC, k = bathC.HasValue ? bathCoupling : coolingPerS;
                TemperatureC += (toward - TemperatureC) * Math.Min(1, k * dt);
                return;
            }

            double h = Math.Pow(10, -PHValue);
            double T = TemperatureC, q = Chem.Q10(T);
            double heatJ = 0;

            // Metals + acid → salt + hydrogen (fizzing, warming).
            heatJ += MetalAcid("Mg", 0.004, 467000, "Mg2+", h, q, dt);
            heatJ += MetalAcid("Zn", 0.0006, 153000, "Zn2+", h, q, dt);
            heatJ += MetalAcid("Fe", 0.0002, 89000, "Fe2+", h, q, dt);
            // Carbonates + acid → carbon dioxide.
            heatJ += SolidAcid("CaCO3", 0.004, 15000, "Ca2+", h, q, dt, "CO2");
            heatJ += SolidAcid("CaCO3_ppt", 2.0, 15000, "Ca2+", h, q, dt, "CO2");
            heatJ += SolidAcid("CaCO3_pow", 0.03, 15000, "Ca2+", h, q, dt, "CO2"); // powder: big surface, fast
            heatJ += SolidAcid("MgOH2", 3.0, 0, "Mg2+", h, q, dt, null);
            heatJ += SolidAcid("CuOH2", 3.0, 0, "Cu2+", h, q, dt, null);
            heatJ += SolidAcid("FeOH3", 1.0, 0, "Fe3+", h, q, dt, null, 3);
            // Copper(II) oxide dissolves in warm acid (blue solution).
            heatJ += SolidAcid("CuO", 0.004 * Math.Pow(2, (T - 20) / 8), 0, "Cu2+", h, 1, dt, null);
            // Dissolved carbonate in acid loses CO2.
            if (Get("CO3") > 0 && PHValue < 6.0)
            {
                double frac = h * h / (h * h + Chem.Ka1Carbonic * h + Chem.Ka1Carbonic * Chem.Ka2Carbonic);
                double n = Math.Min(Get("CO3"), Get("CO3") * frac * 0.15 * dt * q);
                if (n > 0) { Add("CO3", -n); Gas("CO2", n, dt); }
            }
            // Aluminium is slow at first (oxide layer), then fizzes; calcium reacts with water itself.
            if (Get("Al") > 0 && h > 1e-4)
            {
                double n = Math.Min(Math.Min(Get("Al"), 0.0004 * Math.Pow(Get("Al"), 2.0 / 3) * Math.Min(h, 3) * q * dt), Math.Max(0, -NetStrongMol()) / 3);
                if (n > 0) { Add("Al", -n); Add("Al3+", n); Gas("H2", 1.5 * n, dt); heatJ += 530000 * n; LastReaction = "Fizzing — hydrogen is given off"; }
            }
            if (Get("Ca") > 0 && WaterMl > 0.5)
            {
                double n = Math.Min(Get("Ca"), 0.01 * Math.Pow(Get("Ca"), 2.0 / 3) * q * dt);
                if (n > 0) { Add("Ca", -n); Add("Ca2+", n); Gas("H2", n, dt); heatJ += 414000 * n; LastReaction = "Calcium fizzes in the water; the solution turns cloudy and alkaline"; }
            }
            heatJ += SolidAcid("CuCO3", 0.01, 0, "Cu2+", h, q, dt, "CO2");
            heatJ += SolidAcid("AlOH3", 3.0, 0, "Al3+", h, q, dt, null, 3);
            heatJ += SolidAcid("ZnOH2", 3.0, 0, "Zn2+", h, q, dt, null);
            // Thermal decomposition of copper carbonate (heated dry): green → black, CO2 given off.
            if (Get("CuCO3") > 0 && TemperatureC > 200)
            {
                double n = Math.Min(Get("CuCO3"), Get("CuCO3") * 0.05 * dt);
                Add("CuCO3", -n); Add("CuO", n); Gas("CO2", n, dt);
                LastReaction = "The green powder turns black and a gas is given off (carbon dioxide)";
            }
            // Ammonium salts + warm alkali → ammonia gas (turns damp red litmus blue).
            if (Get("NH3") > 0 && PHValue > 9 && TemperatureC > 45)
            {
                double n = Math.Min(Get("NH3"), Get("NH3") * 0.004 * Chem.Q10(TemperatureC, 50) * dt);
                Add("NH3", -n); Gas("NH3", n, dt, false);
                LastReaction = "A pungent gas is given off (ammonia)";
            }
            // Acidified manganate(VII) is decolourised by reducing agents.
            if (Get("MnO4-") > 0 && h > 1e-3)
            {
                foreach (var (red, perMn, msg) in new[] { ("Fe2+", 5.0, "The purple colour disappears (iron(II) oxidised)"), ("H2O2", 2.5, "The purple colour disappears and oxygen fizzes off"), ("alkene", 1.0, "The purple colour disappears (alkene present)"), ("vitC", 2.5, "The purple colour disappears") })
                {
                    double r = Get(red);
                    if (r <= 0 || Get("MnO4-") <= 0) continue;
                    double n = Math.Min(Get("MnO4-"), r / perMn) * Math.Min(1, 3 * dt);
                    if (n <= 0) continue;
                    Add("MnO4-", -n); Add("Mn2+", n); Add(red, -n * perMn);
                    if (red == "Fe2+") Add("Fe3+", n * perMn);
                    if (red == "H2O2") Gas("O2", n * perMn, dt);
                    LastReaction = msg;
                }
                if (Get("ethanol") > 0 && TemperatureC > 40)
                {
                    double n = Math.Min(Get("MnO4-"), 0.0004 * Get("ethanol") * Chem.Q10(TemperatureC, 60) * dt);
                    Add("MnO4-", -n); Add("Mn2+", n); LastReaction = "The purple colour fades (ethanol oxidised)";
                }
            }
            // Warm acidified dichromate(VI) + ethanol: orange → green.
            if (Get("Cr2O7") > 0 && Get("ethanol") > 0 && h > 1e-3 && TemperatureC > 40)
            {
                double n = Math.Min(Get("Cr2O7"), 0.0006 * Get("ethanol") * Chem.Q10(TemperatureC, 60) * dt);
                Add("Cr2O7", -n); Add("Cr3+", 2 * n); Add("ethanol", -Math.Min(Get("ethanol"), 3 * n)); Add("ethanal", 3 * n);
                LastReaction = "The orange solution turns green (ethanol oxidised)";
            }
            // Bromine water + alkene: decolourised at once; alkanes do nothing (in the dark).
            if (Get("Br2") > 0 && Get("alkene") > 0)
            {
                double n = Math.Min(Get("Br2"), Get("alkene"));
                Add("Br2", -n); Add("alkene", -n); Add("dibromo", n);
                LastReaction = "The orange bromine water is decolourised (C=C double bond)";
            }
            // DCPIP is decolourised by vitamin C.
            if (Get("dcpip") > 0 && Get("vitC") > 0)
            {
                double n = Math.Min(Get("dcpip"), Get("vitC"));
                Add("dcpip", -n); Add("vitC", -n);
                LastReaction = Get("dcpip") <= 1e-12 ? "The blue DCPIP has been decolourised (vitamin C present)" : "The blue colour fades";
            }
            // Protease (works in neutral/alkaline): protein → amino acids.
            if (Get("protein") > 0 && Get("protease") > 0)
            {
                double act = Enzyme("protease", 8.0, dt);
                double n = Math.Min(Get("protein"), ProteaseK * act * Conc("protein") / (Conc("protein") + 5) * dt);
                Add("protein", -n); Add("aminoAcids", n / 110.0);
            }
            // Yeast respiration: sugar → carbon dioxide + ethanol (anaerobic), fastest near 35 °C.
            if (Get("yeast") > 0)
            {
                double sugar = Get("glucose") + Get("sucrose") * 2 + Get("maltose") * 2;
                if (sugar > 0)
                {
                    // Yeast copes with pH 4–7 (broad optimum around 5); school data: 2 % yeast + glucose at 35 °C gives 10–30 cm³ CO₂ in 10 min.
                    double act = Get("yeast") * Chem.EnzymeTemp(TemperatureC + 2) * Math.Exp(-Math.Pow((PHValue - 5.0) / 2.5, 2)) * (TemperatureC > 55 ? 0 : 1) * (EnzymeAlive.TryGetValue("yeast", out var yAlive) ? yAlive : 1);
                    double n = Math.Min(sugar, YeastK * act * dt);
                    double g = Math.Min(Get("glucose"), n); Add("glucose", -g);
                    double rest = (n - g) / 2; double su = Math.Min(Get("sucrose"), rest); Add("sucrose", -su); Add("maltose", -Math.Min(Get("maltose"), rest - su));
                    if (n > 0) { Add("ethanol", 2 * n); Gas("CO2", 2 * n, dt); LastReaction = "Bubbles of carbon dioxide (yeast respiring)"; }
                }
            }
            // Displacement: more reactive metal + copper(II)/silver ions.
            heatJ += Displace("Mg", "Cu2+", 0.3, 530000, "Mg2+", "Cu_dep", 1, q, dt);
            heatJ += Displace("Zn", "Cu2+", 0.06, 217000, "Zn2+", "Cu_dep", 1, q, dt);
            heatJ += Displace("Fe", "Cu2+", 0.03, 153000, "Fe2+", "Cu_dep", 1, q, dt);
            heatJ += Displace("Cu", "Ag+", 0.03, 147000, "Cu2+", "Ag", 2, q, dt);
            heatJ += Displace("Zn", "Pb2+", 0.04, 30000, "Zn2+", "Pb", 1, q, dt);
            heatJ += Displace("Mg", "Zn2+", 0.1, 310000, "Mg2+", "Zn_dep", 1, q, dt);
            heatJ += Displace("Mg", "Fe2+", 0.08, 378000, "Mg2+", "Fe_dep", 1, q, dt);
            heatJ += Displace("Zn", "Fe2+", 0.01, 65000, "Zn2+", "Fe_dep", 1, q, dt);
            // Thiosulfate + acid → sulfur (the "disappearing cross").
            if (Get("S2O3") > 0 && h > 1e-5)
            {
                double rate = ThioK * Conc("S2O3") * h * q * L;
                double n = Math.Min(Get("S2O3"), rate * dt);
                Add("S2O3", -n); Add("S", n); Gas("SO2", n, dt, false);
            }
            // Hydrogen peroxide decomposition (catalysed by MnO2 or catalase).
            if (Get("H2O2") > 0)
            {
                double k = 0.00002 * q;
                if (Get("MnO2") > 0) k += 0.05 * Math.Min(1, Get("MnO2") / 0.005) * q;
                k += Enzyme("catalase", 7.0, dt) * 0.004;
                double n = Math.Min(Get("H2O2"), Get("H2O2") * k * dt);
                if (n > 0) { Add("H2O2", -n); Gas("O2", n / 2, dt); heatJ += 98000 * n; }
            }
            // Amylase: starch → maltose.
            if (Get("starch") > 0 && Get("amylase") > 0)
            {
                double act = Enzyme("amylase", 7.0, dt);
                double s = Conc("starch"); // g/L
                double rate = 12.0 * act * s / (s + 2) * L; // g/s
                double n = Math.Min(Get("starch"), rate * dt);
                Add("starch", -n); Add("maltose", n / 342.0);
            }
            // Lipase: fat → fatty acids (pH falls).
            if (Get("lipid") > 0 && Get("lipase") > 0)
            {
                double act = Enzyme("lipase", 8.0, dt, 2.5) * (Get("bile") > 0 ? 2 : 1); // bile emulsifies the fat: more surface
                double n = Math.Min(Get("lipid"), LipaseK * act * dt);
                Add("lipid", -n); Add("fattyAcid", n * 3 / 880.0);
            }
            // Pepsin (works in acid): protein → amino acids.
            if (Get("protein") > 0 && Get("pepsin") > 0)
            {
                double act = Enzyme("pepsin", 2.0, dt);
                double n = Math.Min(Get("protein"), ProteaseK * act * Conc("protein") / (Conc("protein") + 5) * dt);
                Add("protein", -n); Add("aminoAcids", n / 110.0);
            }
            // Acid + heat hydrolyses sucrose to glucose (why sucrose can test positive after boiling with acid).
            if (Get("sucrose") > 0 && h > 1e-3 && T > 70)
            {
                double n = Math.Min(Get("sucrose"), Get("sucrose") * 0.01 * q / Chem.Q10(70) * dt);
                Add("sucrose", -n); Add("glucose", 2 * n);
            }
            // Benedict's test: reducing sugars + hot Benedict's → copper(I) oxide.
            if (Get("benedict") > 0 && T > 60)
            {
                double sugar = Get("glucose") + Get("maltose") + Get("lactose");
                if (sugar > 0)
                {
                    double n = Math.Min(Math.Min(Get("benedict"), sugar), (Get("benedict") + sugar) * 0.03 * Chem.Q10(T, 80) * dt);
                    Add("benedict", -n); Add("Cu2O", n);
                    double g = Math.Min(Get("glucose"), n); Add("glucose", -g); n -= g;
                    double m = Math.Min(Get("maltose"), n); Add("maltose", -m); n -= m;
                    Add("lactose", -Math.Min(Get("lactose"), n));
                }
            }

            heatJ += EverydayChemistry(dt, h);
            Denature(dt);
            // Milk souring: bacteria ferment lactose to lactic acid (modelled as a weak acid); at 30 °C a pint goes
            // sour (pH < 5) in about a day; in the fridge it keeps for days; boiled milk does not sour.
            if (Get("lacto") > 0 && Get("lactose") > 0 && TemperatureC > 4 && TemperatureC < 48)
            {
                double alive = EnzymeAlive.TryGetValue("lacto", out var la) ? la : 1;
                double n = Math.Min(Get("lactose"), 3e-7 * L * alive * Math.Exp(-Math.Pow((TemperatureC - 35) / 10, 2)) * dt);
                Add("lactose", -n); Add("CH3COOH", 4 * n);
            }
            // Vitamin C is destroyed by heat (oxidised): about a quarter lost after 10 minutes of boiling.
            if (Get("vitC") > 0 && TemperatureC > 40) Add("vitC", -Get("vitC") * Math.Min(1, 0.0007 * Math.Exp((TemperatureC - Chem.BoilingC) / 14.4) * dt));
            // Dry sugar heated: melts at ~186 °C and browns to caramel, then chars to black carbon above ~220 °C (steam given off).
            if (WaterMl <= 0.5 && TemperatureC > 160)
            {
                double sugar = Get("sucrose_s");
                if (sugar > 0) { double n = sugar * Math.Min(1, 0.02 * (TemperatureC - 160) / 26 * dt); Add("sucrose_s", -n); Add("caramel", n * 342 * 0.9); LastReaction = "The sugar melts and turns brown — caramel"; }
                if (TemperatureC > 220 && Get("caramel") > 0) { double g = Get("caramel") * Math.Min(1, 0.01 * (TemperatureC - 220) / 10 * dt); Add("caramel", -g); Add("char", g * 0.42); Gas("H2O", g * 0.58 / 18, dt, false); LastReaction = "It blackens and steams: the sugar is charring to carbon"; }
            }

            // Heat: chemistry, heater/bath, cooling, boiling.
            double cap = HeatCapacityJPerK;
            // Ice melts using the heat of its surroundings (334 J/g) and holds the mixture near 0 °C.
            if (Get("ice") > 0 && TemperatureC > 0)
            {
                double melt = Math.Min(Get("ice"), (TemperatureC * cap + Math.Max(heatInW, 0) * dt) / 334.0 * Math.Min(1, 0.5 * dt));
                Add("ice", -melt); WaterMl += melt;
                TemperatureC -= melt * 334.0 / HeatCapacityJPerK;
                cap = HeatCapacityJPerK;
                if (Get("ice") <= 1e-9) LastReaction = "All the ice has melted";
            }
            TemperatureC += heatJ / cap;
            // In a bath or oven the vessel is surrounded by it: the bath, not the room, sets where it ends up.
            // Heat flows in at a rate set by the vessel's surface, so it does not fade away as the last drops dry.
            if (bathC.HasValue) TemperatureC += (bathC.Value - TemperatureC) * Math.Min(1, bathCoupling * Math.Max(1, 40 / cap) * dt);
            else TemperatureC += (Chem.RoomC - TemperatureC) * Math.Min(1, coolingPerS * dt);
            if (heatInW > 0) TemperatureC += heatInW * dt / cap;
            // Below boiling, an open surface still loses water slowly (faster when hot); the cooling this causes
            // is already part of coolingPerS.
            if (evaporationGPerSKPa > 0 && WaterMl > 0 && TemperatureC < Chem.BoilingC)
            {
                double g = evaporationGPerSKPa * Math.Max(0, Chem.VapourKPa(TemperatureC) - 0.5 * Chem.VapourKPa(Chem.RoomC)) * dt;
                WaterMl = Math.Max(0, WaterMl - g);
                if (WaterMl <= 0.01 && g > 0) { WaterMl = 0; LastReaction = "All the water has evaporated"; }
            }
            if (TemperatureC > Chem.BoilingC && WaterMl > 0)
            {
                // Boiling: extra energy evaporates water (2257 J/g).
                double excessJ = (TemperatureC - Chem.BoilingC) * cap;
                double evaporated = Math.Min(WaterMl, excessJ / 2257.0);
                WaterMl -= evaporated;
                TemperatureC = Chem.BoilingC;
                if (WaterMl <= 0.01) { WaterMl = 0; LastReaction = "All the water has evaporated"; }
            }
            Crystallise(dt);
            if (WaterMl <= 0 && heatInW > 0) TemperatureC = Math.Min(TemperatureC, 250);
            Equilibrate();
        }

        double Enzyme(string id, double optimumPH, double dt, double pHWidth = 1.6)
        {
            if (Get(id) <= 0) return 0;
            if (!EnzymeAlive.TryGetValue(id, out var alive)) alive = 1;
            return Get(id) * alive * Chem.EnzymeTemp(TemperatureC) * Math.Exp(-Math.Pow((PHValue - optimumPH) / pHWidth, 2));
        }

        static readonly string[] Enzymes = { "amylase", "catalase", "protease", "pepsin", "lipase", "yeast", "lacto" };
        /// <summary>Heat above ~50 °C destroys enzymes for good, whether or not there is anything for them to
        /// work on yet (boil the amylase first, then add the starch: it no longer works).</summary>
        void Denature(double dt)
        {
            if (TemperatureC <= 50) return;
            foreach (var id in Enzymes)
            {
                if (Get(id) <= 0) continue;
                if (!EnzymeAlive.TryGetValue(id, out var alive)) alive = 1;
                EnzymeAlive[id] = alive * Math.Exp(-0.02 * (TemperatureC - 50) * dt);
            }
        }

        /// <summary>Oxygen dissolved in water at saturation (mol/L): 9.1 mg/L at 20 °C, less when warm.</summary>
        public static double OxygenSaturation(double tC) => 0.000284 * Math.Exp(-0.018 * (tC - 20));
        /// <summary>A layer of oil on the water stops air dissolving into it.</summary>
        public bool OilLayer => Get("lipid") > 0.05 && Get("ethanol") <= 0;
        /// <summary>Shaken / stirred since the last time something was added (for lather).</summary>
        public bool Shaken;
        /// <summary>Height of lasting lather after shaking (cm): needs free soap left after any scum forms.</summary>
        public double LatherCm => Shaken && LiquidMl > 0.5 && PHValue > 6 ? Math.Min(5, 1500 * Conc("fattyAcid")) : 0;

        /// <summary>Rusting, water treatment (settling, alum, charcoal), soap making, hard water and dissolved oxygen.</summary>
        double EverydayChemistry(double dt, double h)
        {
            double heatJ = 0;
            double T = TemperatureC;
            // Dissolved oxygen: boiling drives it out; air puts it back unless oil covers the water.
            if (WaterMl > 0.5)
            {
                double sat = OxygenSaturation(T) * WaterMl / 1000;
                if (T >= Chem.BoilingC - 1) Add("O2aq", -Get("O2aq") * Math.Min(1, 0.2 * dt));
                else if (!OilLayer) Add("O2aq", (sat - Get("O2aq")) * Math.Min(1, 0.002 * dt));
                if (Get("O2aq") > sat * 1.05) Add("O2aq", sat - Get("O2aq"));
            }
            // Iron rusts only with BOTH water and oxygen; salt speeds it up, alkali slows it (speeded up ×3600 for the lesson).
            if (Get("nail") > 0 && WaterMl > 0.5 && Get("O2aq") > 1e-12)
            {
                double o2 = Conc("O2aq") / OxygenSaturation(T);
                double k = 4e-5 * Math.Pow(Get("nail") / 5, 2.0 / 3) * (1 + 20 * Math.Min(Conc("Cl-"), 1)) * Math.Min(1, o2) * Chem.Q10(T);
                if (PHValue > 10) k *= 0.05;
                if (h > 1e-4) k *= 4;
                double g = Math.Min(Get("nail"), k * dt);
                if (g > 0) { Add("nail", -g); Add("rust", g * 1.43); Add("O2aq", -Math.Min(Get("O2aq"), g / 55.8 * 0.75 * 0.002)); }
            }
            // Activated charcoal adsorbs colours (dyes, iodine, bromine, indicators) — not dissolved salts.
            if (Get("charcoal") > 0 && LiquidMl > 0.5)
            {
                double f = 1 - Math.Exp(-Math.Min(3, 0.3 * Get("charcoal")) * dt);
                foreach (var k in Amount.Keys.ToList())
                    if (k == "dye" || k == "I2" || k == "Br2" || k == "dcpip" || k.StartsWith("ind:")) Add(k, -Get(k) * f);
            }
            // Mud settles slowly on its own; alum flocs (aluminium hydroxide) sweep it down quickly.
            if (Get("silt") > 0 && LiquidMl > 0.5)
            {
                double k = Get("AlOH3") > 1e-6 ? 0.05 : 0.002;
                double s = Get("silt") * Math.Min(1, k * dt);
                Add("silt", -s); Add("sediment", s);
                if (Get("AlOH3") > 1e-6) { double a = Get("AlOH3") * Math.Min(1, k * dt); Add("AlOH3", -a); Add("sediment", a * 78); LastReaction = "Flocs form and sink, carrying the mud down — the water clears"; }
            }
            // Saponification: hot fat + sodium hydroxide → soap (fatty acid salt) + glycerol.
            if (Get("lipid") > 0 && NetStrongMol() > 0 && T > 70 && WaterMl > 0.5)
            {
                double g = Math.Min(Math.Min(Get("lipid"), Get("lipid") * 0.003 * Chem.Q10(T, 80) * dt), NetStrongMol() * 880 / 3);
                if (g > 0) { Add("lipid", -g); Add("fattyAcid", g * 3 / 880.0); LastReaction = "The fat reacts with the hot alkali — soap is forming (saponification)"; }
            }
            // Boiling hard water: hydrogencarbonate breaks down, calcium carbonate scale forms (temporary hardness).
            if (T > 90 && Get("Ca2+") > 0 && Get("CO3") > 0 && PHValue > 6)
            {
                double n = Math.Min(Math.Min(Get("Ca2+"), Get("CO3") / 2), Math.Min(Get("Ca2+"), Get("CO3") / 2) * 0.02 * dt + 1e-12);
                if (n > 1e-12) { Add("Ca2+", -n); Add("CO3", -2 * n); Add("CaCO3_ppt", n); Gas("CO2", n, dt, false); LastReaction = "White scale (calcium carbonate) forms — boiling removes temporary hardness"; }
            }
            return heatJ;
        }

        // Rate constants tuned to school practical timings (see StudentBenchTests).
        public static double YeastK = 4e-6, ProteaseK = 0.012, LipaseK = 0.05, ThioK = 0.00625;

        /// <summary>Volume the dissolved substances add (apparent molar volumes, cm³/mol): 2 M salt water
        /// is 1.08 g/cm³, not 1.12, because the salt takes up some room too.</summary>
        public double DissolvedVolumeMl
        {
            get
            {
                double v = 0;
                foreach (var kv in Amount)
                    if (kv.Value > 0 && ApparentMl.TryGetValue(kv.Key, out var a)) v += kv.Value * a;
                return v;
            }
        }
        static readonly Dictionary<string, double> ApparentMl = new Dictionary<string, double>
        {
            { "Na+", -1.2 }, { "K+", 9.0 }, { "Cl-", 18.0 }, { "NO3-", 29.0 }, { "SO4", 14.0 }, { "Cu2+", -25.0 }, { "Mg2+", -21.0 }, { "Ca2+", -18.0 },
            { "CO3", -4.0 }, { "sucrose", 211.0 }, { "glucose", 112.0 }, { "maltose", 210.0 }, { "lactose", 207.0 }, { "CH3COOH", 52.0 }, { "NH3", 24.0 },
        };

        double SurfaceAcid(double h) => h + 0.05 * Conc("CH3COOH");

        double MetalAcid(string metal, double k, double dH, string ion, double h, double q, double dt)
        {
            double m = Get(metal);
            if (m <= 0 || h < 1e-6) return 0;
            // Rate ∝ surface (∝ amount^(2/3)) × acid at the surface. A weak acid keeps ionising as its H+ is used,
            // so vinegar fizzes gently (≈ 20× slower than 1 M HCl), not 250× slower as its pH alone would suggest.
            double rate = k * Math.Pow(m, 2.0 / 3) * Math.Min(SurfaceAcid(h), 3) * q;
            double n = Math.Min(m, rate * dt);
            double maxByAcid = Math.Max(0, -NetStrongMol()) / 2 + Get("CH3COOH") * 0.5;
            n = Math.Min(n, Math.Max(maxByAcid, 0));
            if (n <= 0) return 0;
            Add(metal, -n); Add(ion, n);
            // Ethanoic acid gives up its H+ (it becomes ethanoate): handled by charge balance.
            Gas("H2", n, dt);
            LastReaction = "Fizzing — a colourless gas is given off";
            return dH * n;
        }

        double SolidAcid(string solid, double k, double dH, string ion, double h, double q, double dt, string gas, int charge = 2)
        {
            double m = Get(solid);
            if (m <= 0 || h < 1e-6) return 0;
            double rate = k * Math.Pow(m, 2.0 / 3) * Math.Min(SurfaceAcid(h), 3) * q;
            double maxByAcid = (Math.Max(0, -NetStrongMol()) + Get("CH3COOH") * 0.5) / charge;
            double n = Math.Min(Math.Min(m, rate * dt), Math.Max(0, maxByAcid));
            if (n <= 0) return 0;
            Add(solid, -n); Add(ion, n);
            if (gas != null) { Gas(gas, n, dt); LastReaction = "Fizzing — a colourless gas is given off"; }
            return dH * n;
        }

        double Displace(string metal, string ion, double k, double dH, string newIon, string deposit, int ratio, double q, double dt)
        {
            double m = Get(metal), c = Get(ion);
            if (m <= 0 || c <= 0) return 0;
            double rate = k * Math.Pow(m, 2.0 / 3) * Conc(ion) * q;
            double n = Math.Min(Math.Min(m, c / ratio), rate * dt);
            if (n <= 0) return 0;
            Add(metal, -n); Add(ion, -n * ratio); Add(newIon, n); Add(deposit, n * ratio);
            LastReaction = deposit == "Ag" ? "Grey silver crystals grow on the copper" : deposit == "Pb" ? "Grey crystals of lead grow on the zinc" : deposit == "Zn_dep" ? "A grey metal coating forms on the magnesium" : deposit == "Fe_dep" ? $"A dark grey iron coating forms on the {(metal == "Zn" ? "zinc" : "magnesium")}; the pale green colour fades" : "A brown copper coating forms; the blue colour fades";
            return dH * n;
        }

        void Gas(string gas, double mol, double dt, bool bubbles = true)
        {
            RecentGas[gas] = (RecentGas.TryGetValue(gas, out var r) ? r : 0) + mol;
            if (bubbles) GasRate[gas] = (GasRate.TryGetValue(gas, out var g) ? g : 0) + mol / Math.Max(dt, 1e-6);
            if (bubbles) TotalGasMl += mol * 24000;
        }

        /// <summary>Solubility (mol per kg of water) against temperature, from data tables (0, 20 … 100 °C).</summary>
        sealed class Solubility
        {
            public string A, B, Xtal; public double HydrateWaterG, DissolveS = 3; public double[] MolPerKg;
            public double At(double tC)
            {
                double x = Math.Min(Math.Max(tC, 0), 100) / 20; int k = Math.Min((int)x, 4);
                return MolPerKg[k] + (MolPerKg[k + 1] - MolPerKg[k]) * (x - k);
            }
        }
        static readonly Solubility[] Crystals =
        {
            new Solubility { A = "Na+", B = "Cl-", Xtal = "NaCl_s", MolPerKg = new[] { 6.08, 6.14, 6.22, 6.33, 6.48, 6.70 } },
            new Solubility { A = "Cu2+", B = "SO4", Xtal = "CuSO4_s", HydrateWaterG = 90, MolPerKg = new[] { 0.89, 1.30, 1.79, 2.51, 3.45, 4.72 } },
            new Solubility { A = "K+", B = "NO3-", Xtal = "KNO3_s", MolPerKg = new[] { 1.31, 3.13, 6.32, 10.9, 16.7, 24.3 } },
            new Solubility { A = "sucrose", B = null, Xtal = "sucrose_s", DissolveS = 120, MolPerKg = new[] { 5.38, 5.96, 7.0, 8.4, 10.4, 14.2 } },
        };

        /// <summary>Crystals form when a solution is cooled or concentrated past saturation, and dissolve
        /// again when it is warmed or diluted (the solubility-curve practical with potassium nitrate).</summary>
        void Crystallise(double dt)
        {
            if (WaterMl <= 0.5)
            {
                foreach (var c in Crystals)
                {
                    double n = c.B == null ? Get(c.A) : Math.Min(Get(c.A), Get(c.B));
                    if (n > 0) { Add(c.A, -n); if (c.B != null) Add(c.B, -n); Add(c.Xtal, n); WaterMl = Math.Max(0, WaterMl - n * c.HydrateWaterG); LastReaction = "Crystals form as the water evaporates"; }
                }
                return;
            }
            double rate = Math.Min(1, 0.5 * dt);
            foreach (var c in Crystals)
            {
                double n = c.B == null ? Get(c.A) : Math.Min(Get(c.A), Get(c.B));
                double max = c.At(TemperatureC) * WaterMl / 1000, xtal = Get(c.Xtal);
                if (n > max * 1.001)
                {
                    double d = (n - max) * rate;
                    Add(c.A, -d); if (c.B != null) Add(c.B, -d); Add(c.Xtal, d);
                    WaterMl = Math.Max(0, WaterMl - d * c.HydrateWaterG);
                    if (xtal <= 1e-6) LastReaction = "Crystals start to form";
                }
                else if (xtal > 0 && n < max)
                {
                    // Dissolving takes time: first order in the crystals left, faster when stirred and when hot.
                    double tau = c.DissolveS / (Shaken ? 6 : 1) / Chem.Q10(TemperatureC);
                    double d = Math.Min(Math.Min(xtal, max - n), xtal * Math.Min(1, dt / tau) * (1 - n / max) + 1e-12);
                    Add(c.Xtal, -d); Add(c.A, d); if (c.B != null) Add(c.B, d);
                    WaterMl += d * c.HydrateWaterG;
                }
            }
        }

        // ─── What a student sees ─────────────────────────────────────────────

        public bool Fizzing => GasRate.Values.Sum() > 2e-6;
        public string MainGas => RecentGas.Count == 0 ? "" : RecentGas.OrderByDescending(k => k.Value).First().Key;

        /// <summary>0 clear … 1 opaque (precipitates, sulfur, emulsions).</summary>
        public double Cloudiness
        {
            get
            {
                if (LiquidMl < 0.01) return 0;
                double c = 0;
                foreach (var kv in Amount)
                {
                    var s = Chem.Get(kv.Key);
                    if (kv.Key == "protein") c += kv.Value / L * 0.03; // egg-white suspension is cloudy; it clears as protease digests it
                    if (s != null && s.Kind == SpeciesKind.Precipitate) c += kv.Value / L * (kv.Key == "S" ? 100 : kv.Key == "CaCO3_ppt" ? 120 : kv.Key == "silt" ? 0.5 : kv.Key == "scum" ? 200 : 60);
                }
                if (Emulsion) c += 0.8;
                return Math.Min(1, c);
            }
        }

        public bool Emulsion => Get("lipid") > 0.005 && Get("ethanol") > 0 && WaterMl > Get("ethanol") * 58.4;
        public bool StarchPresent => LiquidMl > 0.01 && Conc("starch") > 0.05;
        /// <summary>Biuret detects about 3 g/L of protein: egg white and milk go purple, cassava flour or butter
        /// (about 1 % protein) shaken in water stay blue.</summary>
        public bool ProteinPresent => Conc("protein") > 3;

        public string MainPrecipitate
        {
            get
            {
                string best = ""; double max = 1e-6;
                foreach (var kv in Amount) { var s = Chem.Get(kv.Key); if (s != null && s.Kind == SpeciesKind.Precipitate && kv.Value > max) { max = kv.Value; best = kv.Key; } }
                return best;
            }
        }

        /// <summary>Linear RGBA colour of the liquid.</summary>
        public float[] Color()
        {
            var c = new[] { 0.9f, 0.95f, 1f, 0.12f }; // water
            void Blend(float[] col, double strength) { float t = (float)Math.Min(1, Math.Max(0, strength)); for (int k = 0; k < 4; k++) c[k] += (col[k] - c[k]) * t; }
            if (LiquidMl < 0.01) return c;
            Blend(new[] { 0.15f, 0.45f, 0.95f, 0.6f }, Conc("Cu2+") * 4);              // copper(II): blue
            Blend(new[] { 0.6f, 0.82f, 0.5f, 0.5f }, Conc("Fe2+") * 4);                // iron(II): pale green
            Blend(new[] { 0.85f, 0.55f, 0.15f, 0.6f }, Conc("Fe3+") * 6);              // iron(III): yellow-brown
            Blend(new[] { 0.55f, 0.32f, 0.08f, 0.6f }, Conc("I2") * 120);              // iodine: brown
            Blend(new[] { 0.55f, 0.08f, 0.55f, 0.8f }, Conc("MnO4-") * 300);           // manganate(VII): purple
            Blend(new[] { 0.95f, 0.45f, 0.08f, 0.7f }, Conc("Cr2O7") * 20);            // dichromate: orange
            Blend(new[] { 0.2f, 0.55f, 0.25f, 0.7f }, Conc("Cr3+") * 15);              // chromium(III): green
            Blend(new[] { 0.9f, 0.55f, 0.1f, 0.6f }, Conc("Br2") * 60);                // bromine water: orange-yellow
            Blend(new[] { 0.15f, 0.25f, 0.85f, 0.75f }, Conc("dcpip") * 2000);         // DCPIP: blue
            Blend(new[] { 0.85f, 0.9f, 0.65f, 0.55f }, Get("yeast") / Math.Max(LiquidMl, 1) * 40); // yeast: creamy
            Blend(new[] { 0.95f, 0.85f, 0.55f, 0.55f }, Get("lipid") > 0 && Get("ethanol") <= 0 ? 0.35 : 0); // oil layer
            Blend(new[] { 0.25f, 0.45f, 0.95f, 0.65f }, Conc("benedict") * 25);        // Benedict's: blue
            Blend(new[] { 0.08f, 0.15f, 0.8f, 0.85f }, Conc("CuNH3") * 30);              // copper–ammonia: deep blue
            Blend(new[] { 0.55f, 0.38f, 0.15f, 0.55f }, Conc("dye") * 2500);            // tea-coloured river water
            // Benedict's result: green → yellow → orange → brick red as more Cu2O forms.
            if (Get("Cu2O") > 0)
            {
                double frac = Get("Cu2O") / (Get("Cu2O") + Get("benedict") + 1e-9);
                var col = frac < 0.25 ? new[] { 0.35f, 0.65f, 0.25f, 0.75f } : frac < 0.5 ? new[] { 0.9f, 0.8f, 0.15f, 0.8f } : frac < 0.8 ? new[] { 0.95f, 0.5f, 0.1f, 0.85f } : new[] { 0.72f, 0.16f, 0.08f, 0.9f };
                Blend(col, Math.Min(1, frac * 4));
            }
            if (Get("biuret") > 0) Blend(ProteinPresent ? new[] { 0.5f, 0.15f, 0.65f, 0.8f } : new[] { 0.25f, 0.45f, 0.9f, 0.6f }, 0.9); // biuret: purple / blue
            if (Get("I2") > 0 && StarchPresent) Blend(new[] { 0.05f, 0.05f, 0.2f, 0.95f }, Math.Min(1, Conc("starch") * 0.8)); // blue-black
            foreach (var kv in Amount)
                if (kv.Key.StartsWith("ind:")) { Blend(Chem.IndicatorColor(kv.Key.Substring(4), PHValue), 0.9); break; }
            // Precipitates and cloudiness.
            string p = MainPrecipitate;
            float[] pc = p switch
            {
                "AgCl" => new[] { 0.95f, 0.95f, 0.95f, 0.9f }, "BaSO4" => new[] { 0.96f, 0.96f, 0.96f, 0.9f }, "CaCO3_ppt" => new[] { 0.94f, 0.94f, 0.92f, 0.85f },
                "MgOH2" => new[] { 0.93f, 0.93f, 0.93f, 0.85f }, "AgI" => new[] { 0.95f, 0.9f, 0.45f, 0.9f }, "CuOH2" => new[] { 0.3f, 0.55f, 0.9f, 0.9f },
                "FeOH2" => new[] { 0.35f, 0.5f, 0.3f, 0.9f }, "FeOH3" => new[] { 0.65f, 0.3f, 0.1f, 0.92f }, "S" => new[] { 0.95f, 0.93f, 0.7f, 0.92f },
                "Cu2O" => new[] { 0.72f, 0.16f, 0.08f, 0.9f }, "AgBr" => new[] { 0.95f, 0.92f, 0.75f, 0.9f }, "PbI2" => new[] { 0.98f, 0.85f, 0.1f, 0.95f },
                "PbCl2" => new[] { 0.96f, 0.96f, 0.96f, 0.9f }, "PbSO4" => new[] { 0.96f, 0.96f, 0.96f, 0.9f }, "ZnOH2" => new[] { 0.94f, 0.94f, 0.94f, 0.88f },
                "AlOH3" => new[] { 0.94f, 0.94f, 0.95f, 0.85f }, "Pb" => new[] { 0.5f, 0.5f, 0.52f, 0.9f },
                "silt" => new[] { 0.5f, 0.38f, 0.24f, 0.92f }, "scum" => new[] { 0.9f, 0.9f, 0.86f, 0.85f }, _ => null,
            };
            if (pc != null) Blend(pc, Cloudiness);
            if (Emulsion) Blend(new[] { 0.97f, 0.97f, 0.95f, 0.9f }, 0.8);
            return c;
        }

        public string ColourName()
        {
            var c = Color();
            if (c[3] < 0.2f) return "colourless";
            float r = c[0], g = c[1], b = c[2];
            float max = Math.Max(r, Math.Max(g, b)), min = Math.Min(r, Math.Min(g, b));
            if (max < 0.25f) return "blue-black";
            float sat = max > 0 ? (max - min) / max : 0;
            if (sat < 0.1f) return max > 0.8f ? (Cloudiness > 0.3 ? "white (cloudy)" : "colourless") : "grey";
            // Hue (degrees) decides the name; low saturation makes it "pale".
            float d = max - min, hue;
            if (max == r) hue = 60 * (((g - b) / d) % 6);
            else if (max == g) hue = 60 * ((b - r) / d + 2);
            else hue = 60 * ((r - g) / d + 4);
            if (hue < 0) hue += 360;
            string name;
            if (hue < 15 || hue >= 345) name = "red";
            else if (hue < 32) name = max < 0.65f ? "brown" : "orange";
            else if (hue < 45) name = max < 0.65f ? "brown" : "yellow-orange"; // iron(III), dilute iodine
            else if (hue < 68) name = max < 0.6f ? "brown" : "yellow";
            else if (hue < 90) name = "yellow-green";
            else if (hue < 160) name = "green";
            else if (hue < 195) name = "turquoise";
            else if (hue < 250) name = "blue";
            else if (hue < 290) name = "purple";
            else name = max > 0.8f && sat < 0.7f ? "pink" : "purple";
            return sat < 0.3f && name != "brown" ? "pale " + name : name;
        }

        /// <summary>One line describing what you would notice.</summary>
        public string Observation()
        {
            if (LiquidMl < 0.01 && Amount.Count == 0) return "Empty";
            var parts = new List<string>();
            if (Fizzing) parts.Add("fizzing (bubbles of gas)");
            var p = MainPrecipitate;
            if (p != "" && Cloudiness > 0.05) parts.Add(Chem.Get(p).Name);
            if (Emulsion) parts.Add("cloudy white emulsion (fat present)");
            if (Get("I2") > 0) parts.Add(StarchPresent ? "blue-black (starch present)" : "orange-brown iodine (no starch)");
            if (Get("biuret") > 0) parts.Add(ProteinPresent ? "purple (protein present)" : "stays blue (no protein)");
            if (LiquidMl >= 0.01 && parts.Count == 0) parts.Add(ColourName() + " liquid");
            bool crystals = Crystals.Any(c => Get(c.Xtal) > 1e-6);
            if (WaterMl <= 0 && crystals) parts.Add("crystals left in the dish");
            else if (crystals) parts.Add(string.Join(", ", Crystals.Where(c => Get(c.Xtal) > 1e-6).Select(c => Chem.Get(c.Xtal).Name)) + " in the liquid");
            if (TemperatureC >= Chem.BoilingC - 0.5 && WaterMl > 0) parts.Add("boiling");
            if (Get("ice") > 0) parts.Add("ice floating");
            if (Shaken && (Get("fattyAcid") > 0 || Get("scum") > 0)) parts.Add(LatherCm >= 0.5 ? $"a lasting lather {LatherCm:0.0} cm high" : "little or no lather");
            if (Get("caramel") > 0.01) parts.Add("brown, sticky caramel with a burnt-sugar smell");
            if (Get("char") > 0.01) parts.Add("black, crumbly carbon (charred sugar)");
            if (Get("rust") > 0.03) parts.Add("lots of orange-brown rust on the nail");
            else if (Get("rust") > 0.005) parts.Add("a little orange-brown rust on the nail");
            else if (Get("nail") > 0) parts.Add("the nail is still shiny");
            if (Get("sediment") > 0.002) parts.Add("mud settled at the bottom");
            if (Get("charcoal") > 0) parts.Add("black charcoal");
            if (Get("dibromo") > 0 && Get("Br2") <= 0) parts.Add("bromine water decolourised");
            if (Get("CuO") > 0 && Get("CuCO3") <= 0 && WaterMl <= 0) parts.Add("black powder (copper(II) oxide)");
            return string.Join(", ", parts);
        }

        // ─── Instrument readings ─────────────────────────────────────────────

        /// <summary>Colour of a flame test (strongest emitter wins; sodium masks the rest).</summary>
        public string FlameColour()
        {
            var lines = new[] { ("Na+", "persistent yellow-orange (sodium)", 3.0), ("Li+", "crimson red (lithium)", 1.0), ("Sr2+", "scarlet red (strontium)", 1.0),
                ("Ca2+", "orange-red (calcium)", 0.8), ("K+", "lilac (potassium)", 0.6), ("Cu2+", "blue-green (copper)", 0.8), ("Ba2+", "apple green (barium)", 0.8) };
            string best = null; double max = 0;
            foreach (var (ion, colour, k) in lines) { double v = Get(ion) * k; if (v > max) { max = v; best = colour; } }
            foreach (var kv in Amount) if (kv.Key == "CuCO3" || kv.Key == "CuSO4_s" || kv.Key == "CuO") { if (best == null) best = "blue-green (copper)"; }
            return best ?? "no colour (the usual blue flame)";
        }

        /// <summary>Electrical conductivity in µS/cm (ionic strength × molar conductivities).</summary>
        public double ConductivityUScm()
        {
            if (LiquidMl < 0.5) return 0;
            double k = 0, hConc = Math.Pow(10, -PHValue), ohConc = Chem.Kw / hConc;
            k += hConc * 350 + ohConc * 198;
            foreach (var kv in Amount)
            {
                var s = Chem.Get(kv.Key);
                if (s == null || s.Kind != SpeciesKind.Ion) continue;
                k += Conc(kv.Key) * Math.Abs(s.Charge) * 60;
            }
            // Partly ionised weak electrolytes.
            k += (Conc("CH3COOH") * 0.015 + Conc("NH3") * 0.01) * 300;
            // Real solutions conduct less than ideal at high concentration.
            return Math.Round(k * 1000 / (1 + 0.3 * Math.Sqrt(k / 100)), 1);
        }

        /// <summary>Absorbance in a 1 cm cuvette (Beer–Lambert, plus turbidity).</summary>
        public double Absorbance()
        {
            if (LiquidMl < 0.5) return 0;
            double a = Conc("Cu2+") * 12 + Conc("Fe3+") * 50 + Conc("MnO4-") * 2400 + Conc("Cr2O7") * 300 + Conc("Cr3+") * 15
                     + Conc("I2") * 750 + Conc("Br2") * 120 + Conc("dcpip") * 15000 + Conc("benedict") * 30;
            if (Get("I2") > 0 && StarchPresent) a += Math.Min(Conc("starch"), Conc("I2") * 254) * 0.6;
            a += Cloudiness * 2.0;
            return Math.Round(Math.Min(a, 3.0), 3);
        }

        // ─── Save / restore ──────────────────────────────────────────────────

        public Dictionary<string, object> Snapshot() => new Dictionary<string, object>
        {
            { "w", WaterMl }, { "t", TemperatureC }, { "g", TotalGasMl }, { "x", ExtraVolumeMl },
            { "a", new Dictionary<string, double>(Amount) }, { "e", new Dictionary<string, double>(EnzymeAlive) },
        };

        public static Mixture FromSnapshot(IDictionary<string, object> s)
        {
            var m = new Mixture();
            double N(string k) => s.TryGetValue(k, out var v) && v != null ? Convert.ToDouble(v, CultureInfo.InvariantCulture) : 0;
            m.WaterMl = N("w"); m.TemperatureC = s.ContainsKey("t") ? N("t") : Chem.RoomC; m.TotalGasMl = N("g"); m.ExtraVolumeMl = N("x");
            void Fill(string key, Dictionary<string, double> into)
            {
                if (!s.TryGetValue(key, out var v) || v == null) return;
                if (v is IDictionary<string, double> d) { foreach (var kv in d) into[kv.Key] = kv.Value; return; }
                if (v is System.Collections.IDictionary any) foreach (System.Collections.DictionaryEntry kv in any) into[kv.Key.ToString()] = Convert.ToDouble(kv.Value, CultureInfo.InvariantCulture);
            }
            Fill("a", m.Amount);
            Fill("e", m.EnzymeAlive);
            m.Equilibrate();
            return m;
        }
    }

    /// <summary>Biology models that are not solution chemistry.</summary>
    public static class BioModels
    {
        /// <summary>
        /// Osmosis: % mass change of a potato cylinder at equilibrium in a sucrose solution
        /// (isotonic ≈ 0.3 mol/dm³; gains mass in weaker solutions, loses in stronger).
        /// </summary>
        public static double PotatoEquilibriumChangePct(double sucroseMolar) => 24 * Math.Tanh((0.3 - sucroseMolar) * 3.2);

        /// <summary>Oxygen bubbles per minute from pondweed: light (inverse square), CO2 and temperature limited.</summary>
        public static double PondweedBubblesPerMin(double lampDistanceCm, bool lampOn, double hydrogencarbonateMolar, double tempC)
        {
            double light = lampOn ? 2500.0 / Math.Max(lampDistanceCm * lampDistanceCm, 25) : 0.3; // inverse square; dim daylight when off
            double lightTerm = light / (light + 8);
            double co2Term = 0.2 + 0.8 * hydrogencarbonateMolar / (hydrogencarbonateMolar + 0.05);
            double tempTerm = Chem.EnzymeTemp(tempC) / Chem.EnzymeTemp(25);
            return Math.Max(0, 60 * lightTerm * co2Term * Math.Min(tempTerm, 1.5));
        }
    }
}
