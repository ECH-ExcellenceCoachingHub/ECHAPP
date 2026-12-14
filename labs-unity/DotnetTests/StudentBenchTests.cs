// A "robot student" at the open-lab bench: takes things from the store cupboard, chooses how much
// to pour or add, and checks the results against real science. Everything runs at 30 frames per
// second (1/30 s ticks), like the app on a phone.
//
// Covers: empty glassware, the pour / add amount picker, overflowing at the brim, the everyday
// materials (water samples, buffers, natural indicators, chalk, antacids, effervescent tablets,
// hard water and soap, rusting nails, muddy water with alum and charcoal), ammonia precipitates,
// heat of dissolving, colour names, salt-water germination and timed hand hygiene with the UV torch.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using ECHLabs.Core;
using ECHLabs.Sim;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using Xunit;

public class StudentBenchTests
{
    const double Dt = 1.0 / 30;

    static void EnsureLoaded()
    {
        lock (typeof(Inventory))
            if (!Inventory.Loaded) Inventory.Load(JObject.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "catalog.json"))));
    }

    /// <summary>An open lab (free mode) in a room, driven like the app: intents and 30 fps ticks.</summary>
    sealed class Bench
    {
        public readonly LabWorld W;
        public readonly ScenarioRuntime R;
        public readonly List<WorldEvent> Events = new List<WorldEvent>();
        public Bench(string room)
        {
            EnsureLoaded();
            var def = ScenarioDefinition.FromJson(JsonConvert.SerializeObject(new
            {
                id = "bench", version = 1, title = "Open lab", summary = "s", subject = "chemistry", environment = room, mode = "free",
                objectives = new[] { "o" }, equipment = new object[0], variables = new { }, steps = new object[0],
            }));
            W = new LabWorld(def, 7);
            R = new ScenarioRuntime(def, W);
            R.Start();
            W.OnEvent += e => Events.Add(e);
        }
        public string Take(string type, object choices = null)
        {
            var d = choices == null ? null : JObject.FromObject(choices).Properties().ToDictionary(p => p.Name, p => p.Value);
            var id = R.Open.Take(type, d);
            Assert.NotNull(id);
            return id;
        }
        public void Do(IntentType t, string target, string into = null, double? value = null) => R.Handle(Intent.Of(t, target, into, value));
        public void Pour(string from, string into, double amount) => Do(IntentType.Pour, from, into, amount);
        public void Place(string item, string on) => Do(IntentType.Grab, item, on);
        public void Wait(double seconds) { for (double t = 0; t < seconds - 1e-9; t += Dt) R.Tick(Dt); }
        public double N(string id, string key) => W.Num(id, key);
        public string S(string id, string key) => W.Str(id, key) ?? "";
        public Mixture M(string id) => W.MixtureOf(id);
    }

    static Mixture Mix(string recipe, double ml, double conc = 0.1) { var m = new Mixture(); m.AddRecipe(recipe, conc, ml); return m; }
    static Mixture With(Mixture m, string solid, double g) { m.AddRecipe(solid, 0, g, solidAmount: true); return m; }
    static void Step(Mixture m, double seconds, double heatW = 0, double? bath = null) { for (double t = 0; t < seconds - 1e-9; t += Dt) m.Step(Dt, heatW, 0.004, bath); }

    // ─── Empty glassware and choosing how much to pour ─────────────────────

    [Fact]
    public void Glassware_from_the_store_starts_empty_and_fills_by_exactly_the_amount_chosen()
    {
        var b = new Bench("ChemLab");
        string beaker = b.Take("beaker_100");                 // "Take (default)"
        string tube = b.Take("test_tube");
        string cyl = b.Take("measuring_cylinder_25");
        Assert.Equal(0, b.N(beaker, "volumeMl"), 6);
        Assert.Equal(0, b.N(tube, "volumeMl"), 6);
        Assert.Equal(0, b.N(cyl, "volumeMl"), 6);
        Assert.Contains("empty", b.W.Spec(beaker).Label);
        Assert.Equal("Empty", b.S(beaker, "observation"));

        string acid = b.Take("reagent_bottle", new { solution = "HCl", conc = 0.1, volume = 500 });
        // The picker offers at most what still fits (100 mL beaker) and starts at a sensible amount.
        var choice = Materials.PourAmount(b.W, acid, beaker);
        Assert.NotNull(choice);
        Assert.Equal("mL", choice.Unit);
        Assert.InRange(choice.Max, 99.9, 100.1);
        Assert.InRange(choice.Default, choice.Min, choice.Max);

        b.Pour(acid, beaker, 37.5);
        Assert.InRange(b.N(beaker, "volumeMl"), 37.49, 37.51);
        Assert.InRange(b.N(acid, "volumeMl"), 462.49, 462.51);
        Assert.InRange(b.N(beaker, "pH"), 0.9, 1.1);
        b.Pour(acid, cyl, 18.4);
        b.Wait(Dt);                                           // the scale is read on the next frame
        Assert.InRange(b.N(cyl, "reading"), 18.0, 18.5);      // read off the scale (0.5 mL marks)
        b.Pour(cyl, tube, 6.2);
        Assert.InRange(b.N(tube, "volumeMl"), 6.19, 6.21);
        Assert.InRange(b.N(cyl, "volumeMl"), 12.19, 12.21);

        // A tiny cylinder: finer steps.
        var fine = Materials.PourAmount(b.W, acid, cyl);
        Assert.True(fine.Step <= 0.1, $"step {fine.Step}");
        Assert.InRange(fine.Max, 12.7, 12.9);                 // 25 − 12.2 mL

        // Too much for the beaker: it overflows at the brim and the student is told.
        b.Pour(acid, beaker, 90);
        b.Wait(0.5);
        Assert.Contains(b.Events, e => e.Type == "overflow" && e.Source == beaker);
        Assert.InRange(b.N(beaker, "volumeMl"), 100, 115.5);
        Assert.True(Materials.PourAmount(b.W, acid, beaker).ReceiverFull);
    }

    [Fact]
    public void Solids_and_drops_are_added_in_grams_and_drops()
    {
        var b = new Bench("ChemLab");
        string beaker = b.Take("beaker_100", new { solution = "water", volume = 50 });
        string chips = b.Take("solid_jar", new { substance = "CaCO3" });
        string ind = b.Take("dropper_bottle", new { reagent = "universal" });
        var g = Materials.PourAmount(b.W, chips, beaker);
        Assert.Equal("g", g.Unit);
        var d = Materials.PourAmount(b.W, ind, beaker);
        Assert.Equal("drops", d.Unit);
        Assert.Equal(3, d.Default);                           // indicators: a few drops
        b.Pour(chips, beaker, 5.0);                          // 5 g of marble chips ≈ 1.8 cm³
        Assert.InRange(b.N(beaker, "volumeMl"), 51.7, 52.0);
        b.Pour(ind, beaker, 3 * d.ToValue);                  // 3 drops = 0.15 mL
        Assert.InRange(b.N(beaker, "volumeMl"), 51.8, 52.1);
        Assert.Contains("green", b.S(beaker, "colour"));     // neutral water + universal indicator
    }

    [Fact]
    public void Every_store_choice_of_chemical_exists_in_the_chemistry()
    {
        EnsureLoaded();
        var missing = new List<string>();
        foreach (var it in Inventory.All)
            foreach (var p in it.Params ?? new JArray())
            {
                string key = (string)p["key"];
                if (key != "solution" && key != "substance" && key != "reagent" || !(p["options"] is JArray opts)) continue;
                foreach (var o in opts)
                {
                    string v = (string)(o is JObject ob ? ob["value"] : o);
                    if (v == Materials.Empty || Chem.Recipes.ContainsKey(v) || Chemistry.Indicators.ContainsKey(v)) continue;
                    missing.Add($"{it.Type}.{key}={v}");
                }
            }
        Assert.True(missing.Count == 0, string.Join(", ", missing.Distinct()));
    }

    // ─── Everyday materials ──────────────────────────────────────────────────

    [Theory]
    [InlineData("water", 6.9, 7.1)]
    [InlineData("rain_water", 5.4, 5.8)]      // CO2 from the air
    [InlineData("tap_water", 7.2, 8.3)]
    [InlineData("bottled_water", 7.0, 8.2)]
    [InlineData("sea_water", 7.8, 8.5)]
    [InlineData("hard_water", 7.6, 8.6)]
    [InlineData("buffer_4", 3.9, 4.1)]
    [InlineData("buffer_7", 6.85, 7.15)]
    [InlineData("buffer_10", 9.9, 10.1)]
    public void Water_samples_and_buffers_have_real_pH(string sample, double lo, double hi)
    {
        Assert.InRange(Mix(sample, 50).PHValue, lo, hi);
    }

    [Fact]
    public void A_buffer_resists_added_acid_but_water_does_not()
    {
        var buffer = Mix("buffer_7", 50);
        var water = Mix("water", 50);
        double b0 = buffer.PHValue, w0 = water.PHValue;
        buffer.AddRecipe("HCl", 0.1, 1); water.AddRecipe("HCl", 0.1, 1);
        Assert.True(Math.Abs(buffer.PHValue - b0) < 0.1, $"buffer {b0:0.00} → {buffer.PHValue:0.00}");
        Assert.True(w0 - water.PHValue > 3, $"water {w0:0.00} → {water.PHValue:0.00}");
    }

    [Theory]
    [InlineData("red_cabbage", "HCl", "red|pink")]
    [InlineData("red_cabbage", "water", "purple|blue")]
    [InlineData("red_cabbage", "NaOH", "yellow|green")]
    [InlineData("turmeric", "water", "yellow")]
    [InlineData("turmeric", "NaOH", "red|brown")]
    [InlineData("hibiscus", "HCl", "red|pink")]
    [InlineData("hibiscus", "NaOH", "green|yellow")]
    public void Natural_indicators_change_colour_with_pH(string indicator, string liquid, string colour)
    {
        var m = Mix(liquid, 10, 0.1);
        m.AddRecipe(indicator, 0, 1);
        Assert.Matches(colour, m.ColourName());
    }

    [Fact]
    public void Powdered_chalk_fizzes_faster_than_marble_chips_and_eggshell_reacts_too()
    {
        var chalk = With(Mix("HCl", 50, 1), "chalk", 1);
        var chips = With(Mix("HCl", 50, 1), "CaCO3", 1);
        var shell = With(Mix("HCl", 50, 1), "eggshell", 1);
        Step(chalk, 15); Step(chips, 15);
        Assert.True(chalk.TotalGasMl > 2 * chips.TotalGasMl, $"after 15 s: chalk {chalk.TotalGasMl:0} vs chips {chips.TotalGasMl:0} cm³");
        Step(chalk, 45); Step(chips, 45); Step(shell, 60);
        Assert.True(shell.TotalGasMl > 20, $"eggshell {shell.TotalGasMl:0} cm³");
        Assert.InRange(chalk.TotalGasMl, 150, 245);           // 1 g CaCO3 → 240 cm³ CO2 at most
    }

    [Fact]
    public void An_antacid_tablet_neutralises_stomach_acid()
    {
        var acid = Mix("HCl", 50, 0.1);                       // pH 1, like stomach acid
        Assert.InRange(acid.PHValue, 0.9, 1.1);
        With(acid, "antacid", 1.2);
        Step(acid, 180);
        Assert.True(acid.PHValue > 3, $"pH {acid.PHValue:0.0}");
        Assert.True(acid.TotalGasMl > 10, "the carbonate fizzes");
    }

    [Fact]
    public void An_effervescent_tablet_fizzes_in_water()
    {
        var water = With(Mix("water", 100), "effervescent", 2);
        Step(water, 10);
        Assert.True(water.Fizzing || water.TotalGasMl > 5);
        Step(water, 60);
        Assert.True(water.TotalGasMl > 60, $"{water.TotalGasMl:0} cm³");
    }

    static int DropsForLather(string sample, bool boilFirst = false)
    {
        var m = Mix(sample, 10);
        if (boilFirst) { Step(m, 300, 0, 100); Step(m, 120, 0, 20); }
        for (int drops = 1; drops <= 400; drops++)
        {
            m.AddRecipe("soap_sol", 0, 0.05);
            m.Shaken = true;
            if (m.LatherCm >= 0.5) return drops;
        }
        return 999;
    }

    [Fact]
    public void Hard_water_makes_scum_needs_far_more_soap_and_boiling_softens_it()
    {
        int soft = DropsForLather("water"), tap = DropsForLather("tap_water"), hard = DropsForLather("hard_water"), boiled = DropsForLather("hard_water", boilFirst: true);
        Assert.True(soft >= 1 && soft <= 8, $"distilled {soft}, tap {tap}, hard {hard}, boiled {boiled}");
        Assert.True(tap > soft, $"tap {tap} vs distilled {soft}");
        Assert.True(hard > 10 * soft, $"hard {hard} vs distilled {soft}");
        Assert.True(boiled < hard * 0.6, $"boiled {boiled} vs hard {hard}");  // temporary hardness removed
        Assert.True(boiled > soft * 3, $"boiled {boiled}: permanent hardness stays");

        var hardMix = Mix("hard_water", 10);
        hardMix.AddRecipe("soap_sol", 0, 1); hardMix.Shaken = true; hardMix.Equilibrate();
        Assert.True(hardMix.Observation().Contains("scum"), hardMix.Observation() + " cloud " + hardMix.Cloudiness);
        Assert.Contains("little or no lather", hardMix.Observation());
    }

    [Fact]
    public void Iron_nails_rust_only_with_water_and_air_and_faster_in_salt_water()
    {
        var b = new Bench("ChemLab");
        string tap = b.Take("test_tube", new { solution = "tap_water", volume = 10 });
        string salt = b.Take("test_tube", new { solution = "NaCl", conc = 0.5, volume = 10 });
        string dry = b.Take("test_tube");                    // empty and dry
        string nails = b.Take("solid_jar", new { substance = "nail" });
        foreach (var t in new[] { tap, salt, dry }) b.Pour(nails, t, 3);
        // Boiled water (no dissolved air) under a layer of oil.
        var boiled = Mix("water", 50);
        Step(boiled, 150, 300);                             // boiled on a 300 W heater for a while
        Step(boiled, 120, 0, 20);                           // cooled
        With(boiled, "vegetable_oil", 1);
        With(boiled, "nail", 3);
        b.Wait(600);
        Step(boiled, 600);
        double rTap = b.M(tap).Get("rust"), rSalt = b.M(salt).Get("rust"), rDry = b.M(dry).Get("rust"), rBoiled = boiled.Get("rust");
        Assert.True(rTap > 0.005, $"tap {rTap:0.0000} g");
        Assert.True(rSalt > 3 * rTap, $"salt {rSalt:0.0000} vs tap {rTap:0.0000}");
        Assert.Equal(0, rDry, 9);
        Assert.True(rBoiled < 0.2 * rTap, $"boiled+oil {rBoiled:0.0000} vs tap {rTap:0.0000}");
        Assert.Contains("rust", b.S(salt, "observation"));
        Assert.Contains("shiny", boiled.Observation());
    }

    [Fact]
    public void Muddy_water_settles_with_alum_filters_clear_and_charcoal_removes_the_colour()
    {
        var plain = Mix("muddy_water", 100);
        var alum = With(Mix("muddy_water", 100), "alum", 0.2);
        Assert.True(plain.Cloudiness > 0.8, $"muddy {plain.Cloudiness:0.00}");
        Step(plain, 60); Step(alum, 60);
        Assert.True(plain.Cloudiness > 0.6, $"without alum {plain.Cloudiness:0.00}");
        Assert.True(alum.Cloudiness < 0.3, $"with alum {alum.Cloudiness:0.00}");
        Assert.Contains("settled", alum.Observation());

        // Filter funnel on a beaker: the mud stays on the paper.
        var b = new Bench("ChemLab");
        string muddy = b.Take("beaker_100", new { solution = "muddy_water", volume = 60 });
        string funnel = b.Take("filter_funnel");
        string under = b.Take("beaker_100");
        b.Place(funnel, under);
        b.Pour(muddy, funnel, 40);
        b.Wait(40);
        Assert.InRange(b.N(under, "volumeMl"), 35, 40.5);
        Assert.True(b.N(under, "cloudiness") < 0.05, $"filtrate cloudiness {b.N(under, "cloudiness")}");

        // Charcoal takes out the brown colour (but not the dissolved salts).
        var tea = Mix("muddy_water", 50);
        double dye0 = tea.Get("dye"), ca0 = tea.Get("Ca2+");
        With(tea, "charcoal", 5);
        Step(tea, 30);
        Assert.True(tea.Get("dye") < 0.1 * dye0);
        Assert.InRange(tea.Get("Ca2+"), ca0 * 0.5, ca0 * 1.01);
    }

    [Fact]
    public void Ammonia_gives_metal_hydroxides_then_deep_blue_with_copper()
    {
        var cu = Mix("CuSO4", 5, 0.1);
        cu.AddRecipe("NH3", 1, 0.6);
        Assert.Equal("CuOH2", cu.MainPrecipitate);
        cu.AddRecipe("NH3", 2, 10);
        Assert.True(cu.Get("CuOH2") < 1e-9, "the precipitate redissolves");
        Assert.Equal("blue", cu.ColourName());
        Assert.Contains("deep blue", cu.LastReaction ?? "");
        var fe = Mix("FeSO4", 5, 0.1);
        fe.AddRecipe("NH3", 1, 1);
        Assert.Equal("FeOH2", fe.MainPrecipitate);
        var fe3 = Mix("FeCl3", 5, 0.1);
        fe3.AddRecipe("NH3", 1, 2);
        Assert.Equal("FeOH3", fe3.MainPrecipitate);
    }

    [Theory]
    [InlineData("CuSO4_s", -3.5, -0.5)]    // pentahydrate crystals absorb heat
    [InlineData("Na2CO3_s", 3.5, 7.5)]      // anhydrous powder gives out heat (−26.7 kJ/mol)
    [InlineData("NH4NO3", -8, -3)]
    [InlineData("NaCl_s", -2, -0.5)]       // +3.9 kJ/mol: slightly colder
    public void Dissolving_warms_or_cools_by_the_right_amount(string solid, double lo, double hi)
    {
        var m = With(Mix("water", 50), solid, 5);
        Assert.InRange(m.TemperatureC - Chem.RoomC, lo, hi);
    }

    [Theory]
    [InlineData("CuSO4", 0.1, "blue")]
    [InlineData("CuSO4", 0.5, "blue")]
    [InlineData("FeSO4", 0.1, "green")]
    [InlineData("FeCl3", 0.1, "yellow|orange|brown")]
    [InlineData("KMnO4", 0.02, "purple")]
    [InlineData("NaCl", 1.0, "colourless")]
    public void Solutions_are_named_by_their_real_colour(string recipe, double conc, string colour)
    {
        Assert.Matches(colour, Mix(recipe, 20, conc).ColourName());
    }

    // ─── Biology and nursing additions ───────────────────────────────────────

    [Fact]
    public void Seeds_germinate_less_in_salt_water()
    {
        var b = new Bench("BioLab");
        string fresh = b.Take("seed_dish", new { seed = "cress", water = "damp", count = 20 });
        string salty = b.Take("seed_dish", new { seed = "cress", water = "salt_mid", count = 20 });
        string brine = b.Take("seed_dish", new { seed = "cress", water = "salt_high", count = 20 });
        b.Wait(400);  // ≈ 80 h of lab time
        double f = b.N(fresh, "colonies"), s = b.N(salty, "colonies"), x = b.N(brine, "colonies");
        Assert.True(f >= 14, $"fresh {f}");
        Assert.True(s < f * 0.8, $"0.1 M {s} vs {f}");
        Assert.True(x < f * 0.2, $"0.2 M {x} vs {f}");
    }

    [Fact]
    public void Hand_washing_time_decides_what_still_glows_under_the_UV_torch()
    {
        var b = new Bench("NursingLab");
        string lotion = b.Take("glo_lotion");
        string uv = b.Take("uv_torch");
        string soap = b.Take("liquid_soap");
        b.Do(IntentType.Inspect, uv);
        Assert.Contains("put the germ lotion on", b.S(uv, "observation"));
        b.Do(IntentType.Select, lotion);
        b.Do(IntentType.Inspect, uv);
        Assert.Contains("glow all over", b.S(uv, "observation"));
        b.Do(IntentType.Rotate, soap, null, 10);               // a quick 10-second rinse
        Assert.Contains(b.Events, e => e.Type == "hazard" && e.Source == soap);
        Assert.True(b.N(soap, "lastUsedS") < 0, "too short to count as clean hands");
        b.Do(IntentType.Inspect, uv);
        Assert.Contains("Most of both hands", b.S(uv, "observation"));
        b.Do(IntentType.Rotate, soap, null, 50);               // a proper 50-second wash
        Assert.True(b.N(soap, "lastUsedS") >= 0);
        b.Do(IntentType.Inspect, uv);
        Assert.Matches("Almost nothing|small spots", b.S(uv, "observation"));
    }

    [Fact]
    public void Drawing_up_a_medicine_offers_what_fits_in_the_syringe()
    {
        var b = new Bench("NursingLab");
        string med = b.Take("medicine_vial", new { drug = "paracetamol_oral" });
        string syr = b.Take("syringe", new { sizeMl = 5 });
        var c = Materials.PourAmount(b.W, med, syr);
        Assert.NotNull(c);
        Assert.Equal("mL", c.Unit);
        Assert.InRange(c.Max, 4.9, 5.01);
        b.Pour(med, syr, 3.2);
        Assert.InRange(b.N(syr, "volumeMl"), 3.19, 3.21);
    }

    // ─── Frame-rate independence ─────────────────────────────────────────────
    // Readings used to be rounded every frame, so slow changes were lost on fast phones (or ran
    // fast on slow ones). The same experiment must give the same result at 60, 30 and 10 fps.

    static LabWorld World(string env, params (string id, string type, object init)[] items)
    {
        EnsureLoaded();
        var def = ScenarioDefinition.FromJson(JsonConvert.SerializeObject(new
        {
            id = "fps", version = 1, title = "t", summary = "t", subject = "chemistry", environment = env, mode = "guided",
            objectives = new[] { "t" },
            equipment = items.Select(i => new { id = i.id, type = i.type, slot = "benchA.center", init = i.init ?? new { } }).ToArray(),
            variables = new { }, steps = new object[] { new { id = "s1", kind = "info", instruction = "x" } },
        }));
        return new LabWorld(def, 3);
    }
    static void RunAt(LabWorld w, double seconds, double fps) { int n = (int)Math.Round(seconds * fps); for (int k = 0; k < n; k++) w.Tick(1.0 / fps); }

    static double[] SepsisDrip(double fps)
    {
        var w = World("NursingLab", ("p", "patient_manikin", new { condition = "sepsis" }), ("can", "iv_cannula", null),
            ("bag", "iv_fluid_bag", new { fluid = "NS", volume = 1000 }), ("stand", "iv_stand", null));
        w.Apply(Intent.Of(IntentType.Connect, "can", "p"));
        w.Apply(Intent.Of(IntentType.Grab, "bag", "stand"));
        w.Apply(Intent.Of(IntentType.Connect, "bag", "p"));
        w.Apply(Intent.Of(IntentType.Rotate, "bag", null, 500));
        w.Apply(Intent.Of(IntentType.Toggle, "bag"));
        RunAt(w, 45, fps);
        return new[] { w.Num("p", "fluidInMl"), w.Num("p", "hr"), w.Num("p", "sbp"), w.Num("p", "temp") };
    }

    static double[] HotPlate(double fps)
    {
        var w = World("ChemLab", ("hp", "hot_plate", null), ("b", "beaker", new { solution = "water", volume = 100 }), ("t", "digital_thermometer", null));
        w.Apply(Intent.Of(IntentType.Grab, "b", "hp"));
        w.Apply(Intent.Of(IntentType.Rotate, "hp", null, 150));
        w.Apply(Intent.Of(IntentType.Toggle, "hp"));
        w.Apply(Intent.Of(IntentType.Connect, "t", "b"));
        RunAt(w, 60, fps);
        return new[] { w.MixtureOf("b").TemperatureC, w.Num("t", "reading"), w.Num("hp", "energyJ") };
    }

    static double[] Incubator(double fps)
    {
        var w = World("BioLab", ("inc", "incubator", null));
        w.Apply(Intent.Of(IntentType.Rotate, "inc", null, 37));
        RunAt(w, 30, fps);
        return new[] { w.Num("inc", "temperatureC") };
    }

    [Theory]
    [InlineData("sepsis drip")]
    [InlineData("hot plate")]
    [InlineData("incubator")]
    public void Results_do_not_depend_on_the_frame_rate(string experiment)
    {
        Func<double, double[]> run = experiment == "sepsis drip" ? SepsisDrip : experiment == "hot plate" ? (Func<double, double[]>)HotPlate : Incubator;
        var at60 = run(60); var at30 = run(30); var at10 = run(10);
        Assert.True(at30.Any(v => Math.Abs(v - (experiment == "hot plate" ? 20 : 0)) > 1), $"nothing changed: {string.Join(", ", at30)}");
        for (int k = 0; k < at30.Length; k++)
        {
            double tol = Math.Max(0.6, Math.Abs(at30[k]) * 0.02);
            Assert.True(Math.Abs(at60[k] - at30[k]) <= tol && Math.Abs(at10[k] - at30[k]) <= tol,
                $"{experiment} value {k}: 60 fps {at60[k]:0.###}, 30 fps {at30[k]:0.###}, 10 fps {at10[k]:0.###}");
        }
    }

    // ─── Enzymes and displacement (inspection bugs) ──────────────────────────

    [Fact]
    public void Boiled_amylase_stays_dead_even_if_the_starch_is_added_afterwards()
    {
        var fresh = Mix("amylase", 5);
        var boiled = Mix("amylase", 5);
        Step(boiled, 60, 0, 100);   // boiling water bath, nothing to digest yet
        Step(boiled, 300, 0, 37);   // cooled back to body temperature
        foreach (var m in new[] { fresh, boiled }) { m.AddRecipe("starch_sol", 0, 5); Step(m, 60, 0, 37); }
        Assert.True(fresh.Get("starch") < 0.02, $"fresh amylase left {fresh.Get("starch"):0.000} g starch");
        Assert.True(boiled.Get("starch") > 0.045, $"boiled amylase left {boiled.Get("starch"):0.000} g starch");
    }

    [Fact]
    public void Boiled_yeast_does_not_come_back_to_life_when_it_cools()
    {
        var yeast = Mix("yeast_susp", 20);
        Step(yeast, 60, 0, 100);
        Step(yeast, 300, 0, 35);
        yeast.AddRecipe("glucose_sol", 0.5, 10);
        double g0 = yeast.Get("glucose");
        Step(yeast, 300, 0, 35);
        Assert.True(yeast.Get("glucose") > 0.99 * g0, $"glucose {g0} → {yeast.Get("glucose")}");
    }

    [Fact]
    public void Magnesium_and_zinc_push_iron_out_of_iron_sulfate()
    {
        foreach (var metal in new[] { "Mg", "Zn" })
        {
            var m = With(Mix("FeSO4", 20, 0.5), metal, 1);
            Step(m, 120);
            Assert.True(m.Get("Fe_dep") > 1e-4, $"{metal}: {m.Get("Fe_dep")} mol iron");
            Assert.Equal(0, m.Get("Zn_dep"), 12);
            Assert.Contains("iron", m.LastReaction ?? "");
        }
    }

    // ─── Microscope ──────────────────────────────────────────────────────────

    [Fact]
    public void Microscope_shows_the_specimen_with_its_stain_magnification_and_focus()
    {
        var b = new Bench("BioLab");
        string scope = b.Take("microscope");
        string cheek = b.Take("slide", new { specimen = "cheek" });
        string blue = b.Take("stain", new { name = "methylene_blue" });

        Assert.Contains("Put a slide", b.S(scope, "observation"));
        b.Place(cheek, scope);
        b.Wait(0.1);
        Assert.Contains("Switch on the light", b.S(scope, "observation"));
        b.Do(IntentType.Toggle, scope);
        b.Wait(0.1);
        Assert.Contains("blur", b.S(scope, "observation"));                 // focus knob still at 0
        b.Do(IntentType.Rotate, scope, null, MicroscopeLogic.IdealFocus);
        b.Wait(0.1);
        Assert.Contains("colourless", b.S(scope, "observation"));          // unstained cheek cells
        Assert.Contains(b.Events, e => e.Type == "observe" && e.Source == scope);

        b.Pour(blue, cheek, 2);
        b.Do(IntentType.Select, cheek);                                     // coverslip
        b.R.Handle(Intent.Of(IntentType.Type, scope, text: "40x"));
        b.Wait(0.1);
        string view = b.S(scope, "observation");
        Assert.StartsWith("×400", view);
        Assert.Contains("dark blue nucleus", view);
        Assert.Contains("animal cell", view);
        Assert.Equal(0.45, b.N(scope, "fieldMm"), 2);

        // Out of focus at high power: the depth of field is tiny.
        b.Do(IntentType.Rotate, scope, null, MicroscopeLogic.IdealFocus + 0.1);
        b.Wait(0.1);
        Assert.Contains("blur", b.S(scope, "observation"));

        // Swap to an unstained onion slide without a coverslip at ×400.
        string onion = b.Take("slide", new { specimen = "onion" });
        b.Do(IntentType.Rotate, scope, null, MicroscopeLogic.IdealFocus);
        b.Place(onion, scope);
        b.Wait(0.1);
        Assert.Equal("onion", b.S(scope, "specimen"));
        Assert.False(b.W.Bool(cheek, "onStage"));
        Assert.Contains("iodine", b.S(scope, "observation"));
        Assert.Contains("coverslip", b.S(scope, "observation"));
    }

    // ─── Heat: cooling, boiling in Kigali, baths, oil, ice, evaporation, crystals ─

    [Fact]
    public void Hot_water_cools_at_a_real_rate_and_small_amounts_cool_faster()
    {
        var b = new Bench("ChemLab");
        string beaker = b.Take("beaker"), tube = b.Take("test_tube"), jug = b.Take("beaker", new { solution = "water", volume = 250 });
        b.Pour(jug, beaker, 100); b.Pour(jug, tube, 10);
        b.M(beaker).TemperatureC = 80; b.M(tube).TemperatureC = 80;
        b.Wait(540); // 9 minutes
        double tb = b.M(beaker).TemperatureC, tt = b.M(tube).TemperatureC;
        Assert.InRange(tb, 55, 66);          // a school cooling curve: about 80 → 60 °C in 9 min
        Assert.True(tt < tb - 8, $"test tube {tt:0.0} °C vs beaker {tb:0.0} °C");
    }

    [Fact]
    public void Water_boils_at_95_degrees_in_Kigali_and_boils_away()
    {
        var b = new Bench("ChemLab");
        string hp = b.Take("hot_plate"), beaker = b.Take("beaker", new { solution = "water", volume = 100 });
        b.Place(beaker, hp);
        b.Do(IntentType.Rotate, hp, null, 300);
        b.Do(IntentType.Toggle, hp);
        b.Wait(600);
        Assert.InRange(b.M(beaker).TemperatureC, 94.5, 95.01);
        Assert.Contains("boiling", b.S(beaker, "observation"));
        Assert.InRange(b.M(beaker).WaterMl, 40, 95);   // ~210 W into the water boils off a few tenths of a gram a second
    }

    [Fact]
    public void A_tube_in_a_boiling_water_bath_reaches_the_bath_temperature()
    {
        var b = new Bench("BioLab");
        string bath = b.Take("water_bath"), tube = b.Take("test_tube", new { solution = "water", volume = 10 });
        b.Do(IntentType.Rotate, bath, null, 100);
        b.Wait(200);
        Assert.InRange(b.N(bath, "temperatureC"), 94.5, 95.01);   // a water bath cannot be hotter than boiling water
        b.Place(tube, bath);
        b.Wait(120);
        Assert.True(b.M(tube).TemperatureC > 94, $"tube {b.M(tube).TemperatureC:0.0} °C");   // was stuck at 94 or lower
    }

    [Fact]
    public void Oil_warms_about_twice_as_fast_as_the_same_mass_of_water()
    {
        var water = Mix("water", 100);
        var oil = new Mixture(); With(oil, "vegetable_oil", 92); // ~100 mL of oil
        Step(water, 60, 50); Step(oil, 60, 50);
        double dw = water.TemperatureC - Chem.RoomC, dO = oil.TemperatureC - Chem.RoomC;
        Assert.InRange(dO / dw, 1.7, 2.4);
    }

    [Fact]
    public void A_beaker_of_ice_reads_about_zero_and_stays_there_while_it_melts()
    {
        var ice = new Mixture(); With(ice, "ice", 100);
        Assert.InRange(ice.TemperatureC, -2.5, 0.5);
        Step(ice, 300);
        Assert.True(ice.Get("ice") > 0);
        Assert.InRange(ice.TemperatureC, -2.5, 1.5);
        var drink = Mix("water", 200); With(drink, "ice", 50);   // 50 g of ice can cool 200 g of water to about 0 °C
        for (double t = 0; t < 600; t += Dt) drink.Step(Dt, 0, Materials.Cooling("beaker", drink));
        Assert.InRange(drink.TemperatureC, -0.5, 6);
    }

    [Fact]
    public void Open_dishes_lose_water_slowly_and_a_drying_oven_dries_a_salt_solution_to_crystals()
    {
        var b = new Bench("ChemLab");
        string dish = b.Take("evaporating_dish"), beaker = b.Take("beaker"), jug = b.Take("beaker", new { solution = "NaCl", conc = 1.0, volume = 250 });
        b.Pour(jug, dish, 20); b.Pour(jug, beaker, 20);
        b.M(dish).TemperatureC = 70; b.M(beaker).TemperatureC = 70;
        b.Wait(300);
        double lostDish = 20 - b.M(dish).WaterMl, lostBeaker = 20 - b.M(beaker).WaterMl;
        string tube = b.Take("test_tube"); b.Pour(jug, tube, 10); b.M(tube).TemperatureC = 70;
        b.Wait(300);
        double lostTube = 10 - b.M(tube).WaterMl;
        Assert.True(lostDish > 0.2 && lostDish > lostBeaker && lostBeaker > 3 * lostTube, $"dish lost {lostDish:0.00} g, beaker {lostBeaker:0.00} g, tube {lostTube:0.00} g");

        string oven = b.Take("drying_oven");
        b.Do(IntentType.Rotate, oven, null, 105);
        b.M(dish).PourInto(new Mixture(), 1 - 5.0 / b.M(dish).LiquidMl); // leave 5 mL to dry
        b.Place(dish, oven);
        b.Wait(3600);
        Assert.Equal(0, b.M(dish).WaterMl, 3);
        Assert.True(b.M(dish).Get("NaCl_s") > 0.004, $"{b.M(dish).Get("NaCl_s")} mol salt crystals");
    }

    [Fact]
    public void Potassium_nitrate_crystallises_on_cooling_near_its_solubility_curve()
    {
        var m = Mix("water", 10);
        m.TemperatureC = 80;
        With(m, "KNO3_s", 10);       // 10 g in 10 g water: dissolves when hot
        Step(m, 180, 0, 80);          // dissolving it chills the water a lot, so keep it in the 80 °C bath
        Assert.True(m.Get("KNO3_s") < 1e-4, $"undissolved {m.Get("KNO3_s")} mol");
        double appeared = double.NaN;
        for (int s = 0; s < 3000 && double.IsNaN(appeared); s++)
        {
            Step(m, 1, 0, Math.Max(20, 80 - s * 0.05));
            if (m.Get("KNO3_s") > 2e-4) appeared = m.TemperatureC;
        }
        Assert.InRange(appeared, 50, 58); // solubility curve: 99 g/100 g water at about 55 °C
        Assert.Contains("crystals", m.Observation());

        var salt = Mix("water", 50); With(salt, "NaCl_s", 50);
        Step(salt, 30);
        Assert.InRange(salt.Get("NaCl_s") * 58.5, 28, 34); // only ~18 g of salt dissolves in 50 g of water
    }

    [Fact]
    public void Electrolysis_follows_Faraday_in_real_time_and_keeps_the_gas_after_switching_off()
    {
        var b = new Bench("ChemLab");
        string cell = b.Take("electrolysis_cell", new { electrolyte = "H2SO4" });
        b.Do(IntentType.Rotate, cell, null, 1.0);   // 1.00 A
        b.Do(IntentType.Toggle, cell);
        b.Wait(120);                                 // 2 minutes: Q = 120 C
        b.Do(IntentType.Toggle, cell);               // off
        b.Wait(5);
        double h2 = b.N(cell, "reading"), o2 = b.N(cell, "reading2");
        // n(e⁻) = 120 / 96485 = 1.24 mmol → H₂ 0.62 mmol ≈ 14.9 cm³, O₂ ≈ 7.5 cm³ (24 dm³/mol)
        Assert.InRange(h2, 14.5, 15.3);
        Assert.InRange(o2, 7.2, 7.7);
        Assert.Contains("120 C", b.S(cell, "observation"));
    }

    // ─── Food chemistry data ─────────────────────────────────────────────────

    static double BrixOf(Mixture m) => (m.Get("glucose") * 180 + (m.Get("sucrose") + m.Get("maltose") + m.Get("lactose")) * 342) / m.MassG * 100;

    [Theory]
    [InlineData("orange_juice", 3.1, 3.9, 9.5, 12.5)]
    [InlineData("lemon_juice", 2.0, 2.6, 2.0, 4.0)]
    [InlineData("apple_juice", 3.1, 3.9, 10, 12.5)]
    public void Fruit_juices_have_real_pH_and_sugar(string juice, double phLo, double phHi, double brixLo, double brixHi)
    {
        var m = new Mixture(); With(m, juice, 50);
        Assert.InRange(m.PHValue, phLo, phHi);
        Assert.InRange(BrixOf(m), brixLo, brixHi);
    }

    [Fact]
    public void Boiling_destroys_some_vitamin_C_and_warm_storage_far_less()
    {
        var boiled = new Mixture(); With(boiled, "orange_juice", 50);
        var bench = new Mixture(); With(bench, "orange_juice", 50);
        double v0 = boiled.Get("vitC");
        Step(boiled, 600, 0, 100);  // 10 minutes in a boiling water bath
        Step(bench, 600);
        Assert.InRange(boiled.Get("vitC") / v0, 0.6, 0.85);
        Assert.True(bench.Get("vitC") / v0 > 0.99);
    }

    [Fact]
    public void Heating_dry_sugar_makes_caramel_then_black_carbon()
    {
        var b = new Bench("ChemLab");
        string dish = b.Take("evaporating_dish"), burner = b.Take("bunsen_burner"), jar = b.Take("solid_jar", new { substance = "sucrose" });
        b.Pour(jar, dish, 5);
        b.Place(dish, burner);
        b.Do(IntentType.Rotate, burner, null, 1);
        b.Do(IntentType.Toggle, burner);
        b.Wait(40);
        Assert.Contains("caramel", b.S(dish, "observation"));
        b.Wait(240);
        Assert.Contains("black", b.S(dish, "observation"));
    }

    [Fact]
    public void Vinegar_fizzes_with_marble_gently_and_hydrochloric_acid_much_faster()
    {
        var vinegar = Mix("CH3COOH", 50, 0.85); With(vinegar, "CaCO3", 5);   // 5% vinegar
        var hcl = Mix("HCl", 50, 1.0); With(hcl, "CaCO3", 5);
        Step(vinegar, 60); Step(hcl, 60);
        double gV = vinegar.TotalGasMl, gH = hcl.TotalGasMl;
        Assert.True(gV > 5, $"vinegar gave {gV:0.0} cm³ CO2 in a minute");
        Assert.InRange(gH / gV, 5, 40);
    }

    // ─── Circuits: meters on a chosen component, cell EMF ────────────────────

    static LabWorld Circuit(string layout, params (string id, string type, object init)[] items)
    {
        var all = new List<(string, string, object)> { ("board", "breadboard", new { layout }), ("psu", "power_supply", null) };
        all.AddRange(items);
        return World("PhysLab", all.ToArray());
    }

    [Fact]
    public void Voltmeters_read_across_each_resistor_in_series()
    {
        var w = Circuit("series", ("r1", "resistor", new { ohms = 10 }), ("r2", "resistor", new { ohms = 20 }), ("v1", "voltmeter", null), ("v2", "voltmeter", null), ("A", "ammeter", null));
        foreach (var r in new[] { "r1", "r2", "A" }) w.Apply(Intent.Of(IntentType.Connect, r, "board"));
        w.Apply(Intent.Of(IntentType.Connect, "v1", "r1"));
        w.Apply(Intent.Of(IntentType.Connect, "v2", "r2"));
        w.Apply(Intent.Of(IntentType.Rotate, "psu", null, 6));
        w.Apply(Intent.Of(IntentType.Toggle, "psu"));
        RunAt(w, 1, 30);
        Assert.Equal(0.2, w.Num("A", "reading"), 2);
        Assert.Equal(2.0, w.Num("v1", "reading"), 1);
        Assert.Equal(4.0, w.Num("v2", "reading"), 1);   // V = IR: the bigger resistor takes the bigger share
    }

    [Fact]
    public void Ammeters_in_each_branch_of_a_parallel_circuit_add_up_to_the_main_current()
    {
        var w = Circuit("parallel", ("r1", "resistor", new { ohms = 10 }), ("r2", "resistor", new { ohms = 20 }), ("A", "ammeter", null), ("A1", "ammeter", null), ("A2", "ammeter", null), ("V", "voltmeter", null));
        foreach (var r in new[] { "r1", "r2", "A", "V" }) w.Apply(Intent.Of(IntentType.Connect, r, "board"));
        w.Apply(Intent.Of(IntentType.Connect, "A1", "r1"));
        w.Apply(Intent.Of(IntentType.Connect, "A2", "r2"));
        w.Apply(Intent.Of(IntentType.Rotate, "psu", null, 6));
        w.Apply(Intent.Of(IntentType.Toggle, "psu"));
        RunAt(w, 1, 30);
        Assert.Equal(0.6, w.Num("A1", "reading"), 2);
        Assert.Equal(0.3, w.Num("A2", "reading"), 2);
        Assert.Equal(0.9, w.Num("A", "reading"), 2);
        Assert.Equal(6.0, w.Num("V", "reading"), 1);
    }

    [Fact]
    public void A_lemon_cell_reads_its_EMF_on_a_voltmeter_and_three_light_a_red_LED_dimly()
    {
        var w = Circuit("series", ("lem", "lemon_cell", null), ("V", "voltmeter", null));
        w.Apply(Intent.Of(IntentType.Connect, "lem", "board"));
        w.Apply(Intent.Of(IntentType.Connect, "V", "lem"));
        RunAt(w, 1, 30);
        Assert.Equal(0.9, w.Num("V", "reading"), 2);

        var w3 = Circuit("series", ("l1", "lemon_cell", null), ("l2", "lemon_cell", null), ("l3", "lemon_cell", null), ("led", "led", new { colour = "red" }));
        foreach (var x in new[] { "l1", "l2", "l3", "led" }) w3.Apply(Intent.Of(IntentType.Connect, x, "board"));
        RunAt(w3, 1, 30);
        Assert.True(w3.Bool("led", "lit"), $"I = {w3.Num("led", "currentA")} A");
        Assert.InRange(w3.Num("led", "brightness"), 0.05, 0.4);
    }

    static LabWorld PowerUp(LabWorld w, double volts)
    {
        w.Apply(Intent.Of(IntentType.Rotate, "psu", null, volts));
        w.Apply(Intent.Of(IntentType.Toggle, "psu"));
        RunAt(w, 1, 30);
        return w;
    }

    [Fact]
    public void Mixed_circuit_a_resistor_in_series_with_two_in_parallel()
    {
        // 6 V across R1 = 10 Ω + (R2 = 20 Ω ∥ R3 = 20 Ω) → 20 Ω total, 0.3 A, 3 V on R1, 3 V across the pair.
        var w = Circuit("series", ("r1", "resistor", new { ohms = 10 }), ("r2", "resistor", new { ohms = 20 }), ("r3", "resistor", new { ohms = 20 }),
            ("A", "ammeter", null), ("A3", "ammeter", null), ("V1", "voltmeter", null), ("V3", "voltmeter", null));
        foreach (var x in new[] { "r1", "r2", "A" }) w.Apply(Intent.Of(IntentType.Connect, x, "board"));
        w.Apply(Intent.Of(IntentType.Connect, "r3", "r2"));            // across r2 (parallel is the default)
        w.Apply(Intent.Of(IntentType.Connect, "A3", "r3"));
        w.Apply(Intent.Of(IntentType.Connect, "V1", "r1"));
        w.Apply(Intent.Of(IntentType.Connect, "V3", "r3"));
        PowerUp(w, 6);
        Assert.Equal(20, w.Num("board", "totalOhms"), 1);
        Assert.Equal(0.3, w.Num("A", "reading"), 3);
        Assert.Equal(0.15, w.Num("A3", "reading"), 3);
        Assert.Equal(3.0, w.Num("V1", "reading"), 2);
        Assert.Equal(3.0, w.Num("V3", "reading"), 2);
    }

    [Fact]
    public void Mixed_circuit_two_in_series_in_one_branch_parallel_to_a_third()
    {
        // (R1 = 10 Ω + R2 = 20 Ω) ∥ R3 = 30 Ω on 6 V → 15 Ω, 0.4 A; each branch carries 0.2 A.
        var w = Circuit("series", ("r1", "resistor", new { ohms = 10 }), ("r2", "resistor", new { ohms = 20 }), ("r3", "resistor", new { ohms = 30 }),
            ("A", "ammeter", null), ("A1", "ammeter", null), ("V2", "voltmeter", null));
        w.Apply(Intent.Of(IntentType.Connect, "r3", "board"));
        w.Apply(Intent.Of(IntentType.Connect, "A", "board"));
        w.Apply(Intent.Of(IntentType.Connect, "r1", "r3"));                          // a branch across r3…
        w.Apply(Intent.Of(IntentType.Connect, "r2", "r1", null, "series"));          // …with r2 in series in it
        w.Apply(Intent.Of(IntentType.Connect, "A1", "r1"));
        w.Apply(Intent.Of(IntentType.Connect, "V2", "r2"));
        PowerUp(w, 6);
        Assert.Equal(15, w.Num("board", "totalOhms"), 1);
        Assert.Equal(0.4, w.Num("A", "reading"), 3);
        Assert.Equal(0.2, w.Num("A1", "reading"), 3);
        Assert.Equal(4.0, w.Num("V2", "reading"), 2);
        Assert.Equal(0.2, w.Num("r3", "currentA"), 3);
    }

    [Fact]
    public void A_bulb_in_series_with_two_parallel_bulbs_is_the_brightest()
    {
        var w = Circuit("series", ("b1", "bulb", null), ("b2", "bulb", null), ("b3", "bulb", null));
        w.Apply(Intent.Of(IntentType.Connect, "b1", "board"));
        w.Apply(Intent.Of(IntentType.Connect, "b2", "board"));
        w.Apply(Intent.Of(IntentType.Connect, "b3", "b2"));
        PowerUp(w, 6);
        double i1 = w.Num("b1", "currentA"), i2 = w.Num("b2", "currentA"), i3 = w.Num("b3", "currentA");
        Assert.Equal(i1, i2 + i3, 3);                          // current splits and rejoins
        Assert.Equal(i2, i3, 3);
        Assert.True(w.Num("b1", "brightness") > 2 * w.Num("b2", "brightness"), $"b1 {w.Num("b1", "brightness")} b2 {w.Num("b2", "brightness")}");
        Assert.Equal(6.0, w.Num("b1", "voltageV") + w.Num("b2", "voltageV"), 1);
    }

    [Fact]
    public void A_switch_in_one_branch_only_turns_off_that_branch()
    {
        var w = Circuit("parallel", ("b1", "bulb", null), ("b2", "bulb", null), ("sw", "switch", null));
        w.Apply(Intent.Of(IntentType.Connect, "b1", "board"));
        w.Apply(Intent.Of(IntentType.Connect, "b2", "board"));
        w.Apply(Intent.Of(IntentType.Connect, "sw", "b2", null, "series"));
        PowerUp(w, 6);
        Assert.True(w.Bool("b1", "lit"));
        Assert.False(w.Bool("b2", "lit"));
        w.Apply(Intent.Of(IntentType.Toggle, "sw"));
        RunAt(w, 0.5, 30);
        Assert.True(w.Bool("b1", "lit") && w.Bool("b2", "lit"));
    }

    [Fact]
    public void A_closed_switch_across_a_bulb_shorts_it_out()
    {
        var w = Circuit("series", ("b1", "bulb", null), ("b2", "bulb", null), ("sw", "switch", null));
        w.Apply(Intent.Of(IntentType.Connect, "b1", "board"));
        w.Apply(Intent.Of(IntentType.Connect, "b2", "board"));
        w.Apply(Intent.Of(IntentType.Connect, "sw", "b2"));
        PowerUp(w, 6);
        double before = w.Num("b1", "brightness");
        w.Apply(Intent.Of(IntentType.Toggle, "sw"));
        RunAt(w, 0.5, 30);
        Assert.False(w.Bool("b2", "lit"));
        Assert.True(w.Num("b1", "brightness") > before * 1.5, $"{before} → {w.Num("b1", "brightness")}");
    }

    [Fact]
    public void An_LED_across_a_resistor_only_lights_the_right_way_round()
    {
        // A red LED across a 100 Ω resistor in series with 100 Ω on 6 V: 3 V across the pair > 1.8 V, so the LED takes current.
        var w = Circuit("series", ("r1", "resistor", new { ohms = 100 }), ("r2", "resistor", new { ohms = 100 }), ("led", "led", new { colour = "red" }));
        w.Apply(Intent.Of(IntentType.Connect, "r1", "board"));
        w.Apply(Intent.Of(IntentType.Connect, "r2", "board"));
        w.Apply(Intent.Of(IntentType.Connect, "led", "r2"));
        PowerUp(w, 6);
        Assert.True(w.Bool("led", "lit"));
        Assert.InRange(w.Num("r2", "voltageV"), 1.8, 2.3);   // the LED clamps the p.d. near its forward voltage
        // A blue LED (3 V) across a 10 Ω resistor in a 100 Ω circuit never reaches its forward voltage.
        var w2 = Circuit("series", ("r1", "resistor", new { ohms = 100 }), ("r2", "resistor", new { ohms = 10 }), ("led", "led", new { colour = "blue" }));
        w2.Apply(Intent.Of(IntentType.Connect, "r1", "board"));
        w2.Apply(Intent.Of(IntentType.Connect, "r2", "board"));
        w2.Apply(Intent.Of(IntentType.Connect, "led", "r2"));
        PowerUp(w2, 6);
        Assert.False(w2.Bool("led", "lit"));
        Assert.Equal(0.0, w2.Num("led", "currentA"), 4);
        Assert.Equal(6.0 / 110, w2.Num("r1", "currentA"), 0.0002);
    }

    // ─── Nursing realism ─────────────────────────────────────────────────────

    [Fact]
    public void Sitting_a_dehydrated_patient_up_drops_the_blood_pressure()
    {
        double Sbp(double headUp)
        {
            var w = World("NursingLab", ("p", "patient_manikin", new { condition = "dehydration" }));
            w.Apply(Intent.Of(IntentType.Rotate, "p", null, headUp));
            RunAt(w, 15, 10);
            return w.Num("p", "sbp");
        }
        double flat = Sbp(0), upright = Sbp(90);
        Assert.True(flat - upright > 12, $"flat {flat} vs sitting up {upright}");
    }

    [Theory]
    [InlineData(10, 80, 12.5, 16, "Green")]     // healthy toddler
    [InlineData(7, 80, 0, 11.5, "Red")]         // severely wasted toddler
    [InlineData(68, 170, 25, 33, "Green")]      // adult
    [InlineData(42, 170, 18.5, 21, "Red")]      // thin adult (BMI 14.5)
    public void MUAC_uses_child_or_adult_cut_offs(double kg, double cm, double lo, double hi, string band)
    {
        var w = World("NursingLab", ("p", "patient_manikin", new { condition = "healthy", weightKg = kg, heightCm = cm }), ("tape", "muac_tape", null));
        w.Apply(Intent.Of(IntentType.Connect, "tape", "p"));
        RunAt(w, 3, 10);
        Assert.InRange(w.Num("tape", "reading"), lo, hi);
        Assert.StartsWith(band, w.Str("tape", "observation"));
    }

    [Fact]
    public void The_medicine_cup_holds_30_mL()
    {
        var b = new Bench("NursingLab");
        string med = b.Take("medicine_vial", new { drug = "paracetamol_oral" });
        string cup = b.Take("medicine_cup");
        Assert.Equal(30, b.N(cup, "sizeMl"));
        var c = Materials.PourAmount(b.W, med, cup);
        Assert.NotNull(c);
        Assert.True(c.Max > 10, $"max {c.Max}");
        b.Pour(med, cup, 10);
        Assert.InRange(b.N(cup, "volumeMl"), 9.9, 10.1);
    }

    // ─── Biology and chemistry rates against school practical timings ────────

    [Fact]
    public void Yeast_respires_glucose_fast_enough_to_measure_in_a_lesson()
    {
        var m = Mix("yeast_susp", 20); m.AddRecipe("glucose_sol", 0.5, 20);
        m.TemperatureC = 35;
        Step(m, 600, 0, 35);
        Assert.InRange(m.TotalGasMl, 8, 40);   // cm³ of CO₂ in 10 min
        Assert.True(m.Get("ethanol") > 0);
    }

    [Fact]
    public void Pepsin_digests_egg_white_in_acid_at_body_temperature_but_not_in_neutral()
    {
        Mixture Run(string liquid)
        {
            var m = Mix(liquid, 10, 0.01); With(m, "egg_white", 1); m.AddRecipe("pepsin", 0, 2);
            m.TemperatureC = 37; Step(m, 1200, 0, 37);
            return m;
        }
        var acid = Run("HCl"); var neutral = Run("water");
        double p0 = 0.11;
        Assert.True(acid.Get("protein") < 0.4 * p0, $"pH {acid.PHValue:0.0}: {acid.Get("protein"):0.000} g protein left");
        Assert.True(neutral.Get("protein") > 0.8 * p0, $"neutral: {neutral.Get("protein"):0.000} g left");
        Assert.True(acid.Cloudiness < neutral.Cloudiness);   // the cloudy albumen clears
    }

    [Fact]
    public void Lipase_turns_pink_phenolphthalein_milk_colourless()
    {
        Mixture Run(bool lipase)
        {
            var m = new Mixture(); With(m, "milk", 5); m.AddRecipe("Na2CO3", 0.05, 7); m.AddRecipe("phenolphthalein", 0, 0.15);
            if (lipase) m.AddRecipe("lipase", 0, 1);
            m.TemperatureC = 37; Step(m, 900, 0, 37);
            return m;
        }
        Assert.True(Run(true).PHValue < 8.2, $"with lipase pH {Run(true).PHValue:0.00}");
        Assert.True(Run(false).PHValue > 9, $"no lipase pH {Run(false).PHValue:0.00}");
    }

    [Fact]
    public void Disappearing_cross_takes_about_a_minute_at_room_temperature()
    {
        var w = World("ChemLab", ("flask", "conical_flask", new { solution = "Na2S2O3", conc = 0.15, volume = 50 }), ("acid", "beaker", new { solution = "HCl", conc = 2.0, volume = 50 }));
        w.Apply(Intent.Of(IntentType.Pour, "acid", "flask", 5));
        double t = 0;
        while (!w.Bool("flask", "crossHidden") && t < 900) { w.Tick(Dt); t += Dt; }
        Assert.InRange(t, 30, 150);
    }

    [Theory]
    [InlineData("NaCl", 2.0, 1.065, 1.09)]
    [InlineData("sucrose_sol", 1.0, 1.09, 1.13)]
    public void Hydrometer_reads_real_solution_densities(string solution, double conc, double lo, double hi)
    {
        var w = World("ChemLab", ("c", "measuring_cylinder", new { solution, conc, volume = 100 }), ("h", "hydrometer", null));
        w.Apply(Intent.Of(IntentType.Connect, "h", "c"));
        RunAt(w, 3, 30);
        Assert.InRange(w.Num("h", "reading"), lo, hi);
    }

    [Fact]
    public void A_stone_in_a_beaker_raises_the_level_like_in_a_measuring_cylinder()
    {
        var w = World("PhysLab", ("b", "beaker", new { solution = "water", volume = 100 }), ("blk", "metal_block", new { volumeCm3 = 20 }));
        RunAt(w, 0.2, 30);
        double v0 = w.MixtureOf("b").VolumeMl;
        w.Apply(Intent.Of(IntentType.Grab, "blk", "b"));
        RunAt(w, 0.2, 30);
        Assert.InRange(w.MixtureOf("b").VolumeMl - v0, 19, 21);
    }

    // ─── Light and living things ─────────────────────────────────────────────

    [Fact]
    public void Leaves_turn_hydrogencarbonate_indicator_purple_in_light_and_yellow_in_the_dark()
    {
        var w = World("BioLab",
            ("lit", "test_tube", new { solution = "hydrogencarbonate_ind", volume = 10 }), ("leaf1", "leaf_specimen", null),
            ("dark", "test_tube", new { solution = "hydrogencarbonate_ind", volume = 10 }), ("leaf2", "leaf_specimen", null),
            ("ctrl", "test_tube", new { solution = "hydrogencarbonate_ind", volume = 10 }),
            ("box", "light_proof_box", null), ("lamp", "lamp", new { distanceCm = 15 }));
        double pH0 = w.MixtureOf("ctrl").PHValue;
        w.Apply(Intent.Of(IntentType.Grab, "leaf1", "lit"));
        w.Apply(Intent.Of(IntentType.Grab, "leaf2", "dark"));
        w.Apply(Intent.Of(IntentType.Grab, "dark", "box"));
        w.Apply(Intent.Of(IntentType.Toggle, "lamp"));
        RunAt(w, 900, 10); // 15 minutes
        double lit = w.MixtureOf("lit").PHValue, dark = w.MixtureOf("dark").PHValue, ctrl = w.MixtureOf("ctrl").PHValue;
        Assert.True(lit > 8.8, $"light {lit:0.00}");         // purple
        Assert.True(dark < 7.6, $"dark {dark:0.00}");        // yellow
        Assert.InRange(ctrl, pH0 - 0.15, pH0 + 0.15);        // no leaf: stays red
    }

    [Fact]
    public void An_LDR_and_a_solar_cell_in_the_light_proof_box_are_in_the_dark()
    {
        var w = World("PhysLab", ("meter", "light_meter", null), ("box", "light_proof_box", null));
        RunAt(w, 1, 30);
        double room = w.Num("meter", "reading");
        w.Apply(Intent.Of(IntentType.Grab, "meter", "box"));
        RunAt(w, 1, 30);
        Assert.True(room > 100, $"room {room}");
        Assert.True(w.Num("meter", "reading") < 1, $"in the box {w.Num("meter", "reading")}");
    }

    [Fact]
    public void Milk_is_slightly_acidic_and_sours_slowly_when_warm_unless_boiled()
    {
        var milk = new Mixture(); With(milk, "milk", 50);
        Assert.InRange(milk.PHValue, 6.5, 6.9);
        var boiled = new Mixture(); With(boiled, "milk", 50);
        Step(boiled, 120, 0, 100); Step(boiled, 120, 0, 30);
        double p0 = milk.PHValue, b0 = boiled.PHValue;
        for (int h = 0; h < 8 * 60; h++) { milk.Step(60, 0, 0.004, 30); boiled.Step(60, 0, 0.004, 30); } // 8 hours at 30 °C
        Assert.True(milk.PHValue < p0 - 0.5, $"8 h warm: {p0:0.00} → {milk.PHValue:0.00}");
        Assert.True(Math.Abs(boiled.PHValue - b0) < 0.1, $"boiled: {b0:0.00} → {boiled.PHValue:0.00}");
    }

    [Fact]
    public void Sugar_takes_time_to_dissolve_and_stirring_speeds_it_up()
    {
        var still = Mix("water", 90); With(still, "sucrose", 10);
        var stirred = Mix("water", 90); With(stirred, "sucrose", 10); stirred.Shaken = true;
        Step(still, 20); Step(stirred, 20);
        Assert.True(BrixOf(still) < 3, $"unstirred {BrixOf(still):0.0} °Bx");
        Assert.True(BrixOf(stirred) > 5, $"stirred {BrixOf(stirred):0.0} °Bx");
        Step(still, 900);
        Assert.InRange(BrixOf(still), 9.5, 10.5);
    }
}
