// The lab inventory (store cupboard) and the open lab: every stocked item can be
// created, used with every action it offers and simulated without errors; items are
// set out on the bench; the notebook and live safety rules score like the backend;
// the nursing patient responds to care (hypoglycaemia, cardiac arrest); the new
// chemistry (manganate(VII), bromine water, DCPIP…) behaves.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using ECHLabs.Core;
using ECHLabs.Sim;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using Xunit;

// The inventory registers types in shared tables once; keep tests sequential.
[assembly: CollectionBehavior(DisableTestParallelization = true)]

public class InventoryTests
{
    static readonly object gate = new object();
    static void EnsureLoaded()
    {
        lock (gate)
        {
            if (Inventory.Loaded) return;
            Inventory.Load(JObject.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "catalog.json"))));
        }
    }

    static ScenarioDefinition Def(string env, string mode, params (string id, string type, object init)[] items)
    {
        var def = new
        {
            id = "inv-test", version = 1, title = "t", summary = "t", subject = "chemistry", environment = env, mode,
            objectives = new[] { "t" },
            equipment = items.Select(i => new { id = i.id, type = i.type, slot = "benchA.center", init = i.init ?? new { } }).ToArray(),
            variables = new { },
            steps = mode == "free" ? new object[0] : new object[] { new { id = "s1", kind = "info", instruction = "x" } },
        };
        return ScenarioDefinition.FromJson(JsonConvert.SerializeObject(def));
    }
    static void Run(LabWorld w, double seconds) { for (double t = 0; t < seconds; t += 0.1) w.Tick(0.1); }
    static void Run(ScenarioRuntime r, double seconds) { for (double t = 0; t < seconds; t += 0.1) r.Tick(0.1); }

    [Fact]
    public void Catalog_loads_with_stores_for_all_four_rooms()
    {
        EnsureLoaded();
        foreach (var env in new[] { "ChemLab", "BioLab", "PhysicsLab", "NursingLab" })
            Assert.True(Inventory.Store(env).Count >= 80, $"{env} store has {Inventory.Store(env).Count} items");
        Assert.Contains("patient_manikin", Inventory.Store("NursingLab"));
        Assert.Contains("analytical_balance", Inventory.Store("ChemLab"));
        Assert.All(Inventory.All.Where(i => i.Arch != null), i => Assert.False(string.IsNullOrEmpty(i.Title)));
    }

    [Fact]
    public void Every_stocked_item_works_with_every_action_it_offers()
    {
        EnsureLoaded();
        var types = new[] { "ChemLab", "BioLab", "PhysicsLab", "NursingLab" }.SelectMany(Inventory.Store).Distinct().ToList();
        var failures = new List<string>();
        foreach (var type in types)
        {
            try
            {
                var w = new LabWorld(Def("ChemLab", "guided",
                    ("b", "beaker", new { solution = "water", volume = 100 }),
                    ("p", "patient_manikin", new { condition = "fever" }),
                    ("board", "breadboard", null),
                    ("x", type, null)), 3);
                var it = Inventory.Get(type);
                foreach (var intent in it.Intents)
                {
                    if (!Enum.TryParse<IntentType>(intent, out var t)) { failures.Add($"{type}: unknown intent {intent}"); continue; }
                    string into = t switch
                    {
                        IntentType.Pour => "b",
                        IntentType.Grab => "b",
                        IntentType.Connect => it.Arch == "component" || it.Arch == "meter" ? "board" : it.Arch == "clinical" || it.Arch == "syringe" || it.Arch == "infusion" || it.Arch == "device" && NursingDevices.Handles(it.Kind) ? "p" : "b",
                        _ => null,
                    };
                    w.Apply(Intent.Of(t, "x", into, t == IntentType.Rotate ? 50 : (double?)null));
                    Run(w, 1);
                }
                Run(w, 5);
                foreach (var kv in w.Equipment["x"])
                    if (kv.Value is double d && (double.IsNaN(d) || double.IsInfinity(d))) failures.Add($"{type}.{kv.Key} = {d}");
            }
            catch (Exception e) { failures.Add($"{type}: {e.GetType().Name} {e.Message} {e.StackTrace?.Split('\n').FirstOrDefault()}"); }
        }
        Assert.True(failures.Count == 0, string.Join("\n", failures));
    }

    [Fact]
    public void Open_lab_take_items_record_readings_and_score_like_the_backend()
    {
        EnsureLoaded();
        var def = Def("ChemLab", "free");
        var w = new LabWorld(def, 5);
        var r = new ScenarioRuntime(def, w);
        r.Start();
        Assert.NotNull(r.Open);
        Assert.Contains(def.Equipment, e => e.Type == "store_cupboard" && e.Slot == "store.cupboard");

        string beaker = r.Open.Take("beaker_100", new Dictionary<string, JToken> { { "solution", "HCl" }, { "conc", 1.0 }, { "volume", 50 } });
        string burner = r.Open.Take("bunsen_burner");
        string thermo = r.Open.Take("digital_thermometer");
        Assert.NotNull(beaker); Assert.NotNull(burner); Assert.NotNull(thermo);
        Assert.Contains("HCl", w.Spec(beaker).Label);
        Assert.InRange(w.Num(beaker, "volumeMl"), 49, 51);
        Assert.InRange(w.Num(beaker, "pH"), -0.2, 0.2);

        // Lighting a flame without goggles is a safety slip (once).
        r.Handle(Intent.Of(IntentType.Toggle, burner));
        Run(r, 1);
        Assert.Contains(r.Open.Notebook.Safety, s => s.Id == "eye_protection");
        int slips = r.Open.Notebook.Safety.Count;
        Run(r, 1);
        Assert.Equal(slips, r.Open.Notebook.Safety.Count);
        r.Handle(Intent.Of(IntentType.Toggle, burner)); // off

        r.Handle(Intent.Of(IntentType.Connect, thermo, beaker));
        Run(r, 10);
        var opt = r.Open.ReadingOptions(thermo).First();
        double truth = r.Open.TruthOf(opt).Value;
        Assert.InRange(truth, 15, 30);
        Assert.True(r.Open.Record(opt, truth).Ok);
        Assert.False(r.Open.Record(opt, truth + 10).Ok);
        r.Open.AddNote("The acid is at room temperature.");
        r.Open.SetConclusion("Hydrochloric acid stays at room temperature on the bench.");

        // Returning an item takes it off the bench.
        Assert.True(r.Open.Return(thermo));
        Assert.Null(w.Spec(thermo));
        Assert.True(r.Open.Notebook.Taken.Single(t => t.Id == thermo).Returned);

        r.Finish();
        Assert.True(r.IsComplete);
        var s = r.LiveScore;
        Assert.Equal(50, s.Accuracy);   // 1 of 2 readings right
        Assert.Equal(100, s.Procedure); // took items, recorded, concluded
        Assert.Equal(100 - 15 * r.Open.Notebook.Safety.Select(x => x.Id).Distinct().Count(), s.Safety);
        Assert.Equal((int)Math.Floor(s.Accuracy * 0.4 + s.Procedure * 0.4 + s.Safety * 0.2 + 0.5), s.Total);

        // The notebook travels with the progress payload in the backend's shape.
        var json = JObject.Parse(JsonConvert.SerializeObject(r.Snapshot(false)));
        Assert.Equal(3, ((JArray)json["notebook"]["taken"]).Count);
        Assert.Equal(2, ((JArray)json["notebook"]["readings"]).Count);
        Assert.NotNull(json["notebook"]["readings"][0]["truth"]);
    }

    [Fact]
    public void Open_lab_resume_puts_the_taken_items_back()
    {
        EnsureLoaded();
        var def = Def("ChemLab", "free");
        var r = new ScenarioRuntime(def, new LabWorld(def, 5));
        r.Start();
        string b = r.Open.Take("beaker", new Dictionary<string, JToken> { { "solution", "CuSO4" }, { "conc", 0.5 }, { "volume", 80 } });
        Run(r, 1);
        var saved = JsonConvert.DeserializeObject<AttemptProgress>(JsonConvert.SerializeObject(r.Snapshot(true)));

        var def2 = Def("ChemLab", "free");
        var w2 = new LabWorld(def2, 5);
        var r2 = new ScenarioRuntime(def2, w2);
        r2.Resume(saved);
        Assert.NotNull(w2.Spec(b));
        Assert.InRange(w2.Num(b, "volumeMl"), 79, 81);
        Assert.Equal("blue", w2.Str(b, "colour"));
        Assert.False(r2.IsComplete);
    }

    [Fact]
    public void Bench_planner_spreads_items_and_gives_large_ones_their_own_place()
    {
        EnsureLoaded();
        var def = Def("PhysicsLab", "free");
        var w = new LabWorld(def, 1);
        var r = new ScenarioRuntime(def, w);
        r.Start();
        for (int i = 0; i < 9; i++) r.Open.Take("diode");
        var bySlot = def.Equipment.Where(e => e.Type == "diode").GroupBy(e => e.Slot).ToList();
        Assert.All(bySlot, g => Assert.True(g.Count() <= BenchPlanner.PlaceCapacity));
        Assert.All(bySlot, g => Assert.True(BenchPlanner.IsBench(g.Key)));
        string bench = r.Open.Take("optical_bench");
        Assert.DoesNotContain(def.Equipment, e => e.Id != bench && e.Slot == w.Spec(bench).Slot);
        string goggles = r.Open.Take("goggles");
        Assert.StartsWith("ppe.", w.Spec(goggles).Slot);
    }

    [Fact]
    public void Nursing_hypoglycaemia_iv_dextrose_raises_the_glucose_with_safe_practice()
    {
        EnsureLoaded();
        var def = Def("NursingLab", "free");
        var w = new LabWorld(def, 11);
        var r = new ScenarioRuntime(def, w);
        r.Start();
        string p = r.Open.Take("patient_manikin", new Dictionary<string, JToken> { { "condition", "hypoglycaemia" }, { "name", "Mr Habimana" } });
        Assert.StartsWith("bed.", w.Spec(p).Slot);
        string rub = r.Open.Take("hand_rub"), gloves = r.Open.Take("gloves"), tq = r.Open.Take("tourniquet");
        string can = r.Open.Take("iv_cannula"), gluc = r.Open.Take("glucometer"), bin = r.Open.Take("sharps_bin");
        string vial = r.Open.Take("medicine_vial", new Dictionary<string, JToken> { { "drug", "dextrose50" }, { "volume", 50 } });
        string syr = r.Open.Take("syringe", new Dictionary<string, JToken> { { "sizeMl", 50 }, { "route", "IV" } });

        r.Handle(Intent.Of(IntentType.Select, rub));
        r.Handle(Intent.Of(IntentType.Grab, gloves));
        r.Handle(Intent.Of(IntentType.Connect, gluc, p));
        Run(r, 8);
        Assert.InRange(w.Num(gluc, "reading"), 2.0, 3.2);
        Assert.Contains("Hypoglycaemia", w.Str(gluc, "observation"));

        r.Handle(Intent.Of(IntentType.Connect, tq, p));
        r.Handle(Intent.Of(IntentType.Connect, can, p));
        r.Handle(Intent.Of(IntentType.Release, tq));
        Assert.True(w.Bool(p, "ivAccess"));

        r.Handle(Intent.Of(IntentType.Inspect, vial));
        r.Handle(Intent.Of(IntentType.Pour, vial, syr, 50));
        Assert.Equal("dextrose50", w.Str(syr, "drug"));
        Assert.Equal(25000, w.Num(syr, "doseMg"), 0);
        r.Handle(Intent.Of(IntentType.Connect, syr, p));
        Assert.True(w.Bool(syr, "given"));
        r.Handle(Intent.Of(IntentType.Grab, syr, bin));
        r.Handle(Intent.Of(IntentType.Grab, can, bin));
        r.Handle(Intent.Of(IntentType.Grab, gluc, bin)); // the lancet
        Run(r, 20);
        Assert.True(w.Num(p, "glucose") > 5, $"glucose {w.Num(p, "glucose")}");
        Assert.Equal("A", w.Str(p, "avpu"));
        r.Finish();
        Assert.True(r.Open.Notebook.Safety.Count == 0, string.Join("; ", r.Open.Notebook.Safety.Select(s => s.Id + ": " + s.Message)));
    }

    [Fact]
    public void Nursing_unsafe_practice_is_caught()
    {
        EnsureLoaded();
        var def = Def("NursingLab", "free");
        var w = new LabWorld(def, 11);
        var r = new ScenarioRuntime(def, w);
        r.Start();
        string p = r.Open.Take("patient_manikin", new Dictionary<string, JToken> { { "condition", "fever" } });
        string vial = r.Open.Take("medicine_vial", new Dictionary<string, JToken> { { "drug", "paracetamol_oral" }, { "volume", 100 } });
        string syr = r.Open.Take("syringe", new Dictionary<string, JToken> { { "sizeMl", 20 }, { "route", "IV" } });
        r.Handle(Intent.Of(IntentType.Pour, vial, syr, 20));         // not checked
        r.Handle(Intent.Of(IntentType.Connect, syr, p));              // no hand hygiene, no IV access
        Run(r, 2);
        var ids = r.Open.Notebook.Safety.Select(s => s.Id).ToList();
        Assert.Contains("medicine_check", ids);
        Assert.Contains("hand_hygiene", ids);
        Assert.Contains(ids, id => id.StartsWith("hz_noivaccess"));
        Assert.False(w.Bool(syr, "given"));
    }

    [Fact]
    public void Nursing_cardiac_arrest_good_cpr_and_a_shock_restore_circulation()
    {
        EnsureLoaded();
        var w = new LabWorld(Def("NursingLab", "guided", ("p", "patient_manikin", new { condition = "cardiac_arrest" }), ("cpr", "cpr_feedback", null), ("aed", "aed", null)), 2);
        Assert.Equal("VF", w.Str("p", "rhythm"));
        Assert.Equal(0, w.Num("p", "hr"));
        w.Apply(Intent.Of(IntentType.Connect, "cpr", "p"));
        w.Apply(Intent.Of(IntentType.Rotate, "cpr", null, 110));
        w.Apply(Intent.Of(IntentType.Toggle, "cpr"));
        Run(w, 100); // 100 clinical minutes is plenty; 1.5 min of good CPR is needed
        Assert.True(w.Num("p", "compressions") > 150);
        w.Apply(Intent.Of(IntentType.Toggle, "cpr"));        // hands off
        w.Apply(Intent.Of(IntentType.Connect, "aed", "p"));
        w.Apply(Intent.Of(IntentType.Toggle, "aed"));        // on → analysing
        Run(w, 6);
        Assert.Equal("shock advised", w.Str("aed", "aedState"));
        w.Apply(Intent.Of(IntentType.Toggle, "aed"));        // shock
        Assert.Equal("sinus", w.Str("p", "rhythm"));
        Run(w, 20);
        Assert.True(w.Num("p", "hr") > 60);
    }

    [Fact]
    public void Nursing_news2_matches_the_rcp_chart()
    {
        Assert.Equal(0, PatientLogic.News2(16, 97, false, 120, 75, "A", 37.0));
        // RR 24 (2), SpO2 92 (2), on O2 (2), SBP 95 (2), HR 115 (2), A (0), T 39.2 (2) = 12
        Assert.Equal(12, PatientLogic.News2(24, 92, true, 95, 115, "A", 39.2));
        Assert.Equal(3, PatientLogic.News2(16, 97, false, 120, 75, "C", 37.0));
    }

    [Fact]
    public void Sepsis_patient_improves_with_fluids_and_antibiotics()
    {
        EnsureLoaded();
        var w = new LabWorld(Def("NursingLab", "guided", ("p", "patient_manikin", new { condition = "sepsis" }), ("can", "iv_cannula", null), ("bag", "iv_fluid_bag", new { fluid = "NS", volume = 1000 }), ("stand", "iv_stand", null)), 4);
        Run(w, 10);
        double hr0 = w.Num("p", "hr"), sbp0 = w.Num("p", "sbp");
        w.Apply(Intent.Of(IntentType.Connect, "can", "p"));
        w.Apply(Intent.Of(IntentType.Grab, "bag", "stand"));
        w.Apply(Intent.Of(IntentType.Connect, "bag", "p"));
        w.Apply(Intent.Of(IntentType.Rotate, "bag", null, 999));
        w.Apply(Intent.Of(IntentType.Toggle, "bag"));
        Run(w, 70); // 999 mL/h for 70 ward minutes: the whole 1 L bag (real rate, no hidden speed-up)
        Assert.True(w.Num("p", "fluidInMl") > 990, $"{w.Num("p", "fluidInMl")}");
        Assert.True(w.Num("p", "hr") < hr0 - 5, $"hr {hr0} → {w.Num("p", "hr")}");
        Assert.True(w.Num("p", "sbp") > sbp0 + 4, $"sbp {sbp0} → {w.Num("p", "sbp")}");
    }

    // ─── New chemistry ───────────────────────────────────────────────────

    static Mixture Mix(string recipe, double volume, double conc = 0.1) { var m = new Mixture(); m.AddRecipe(recipe, conc, volume); return m; }
    static Mixture Pour(Mixture a, Mixture b) { a.PourInto(b, 1); b.Step(2, 0, 0.004, null); return b; }

    [Fact]
    public void Acidified_manganate_is_decolourised_by_iron_II_and_by_an_alkene()
    {
        var m = Mix("KMnO4", 10);
        Assert.Matches("purple|pink", m.ColourName());
        Assert.DoesNotMatch("purple|pink", Pour(Mix("FeSO4", 20, 0.5), m).ColourName());
        var b = Mix("bromine_water", 10);
        Assert.Contains("orange", b.ColourName());
        Assert.DoesNotContain("orange", Pour(Mix("cyclohexene", 2, 1), b).ColourName());
    }

    [Fact]
    public void Vitamin_C_decolourises_DCPIP_and_flame_tests_show_metal_colours()
    {
        var d = Mix("dcpip", 2);
        Assert.Contains("blue", d.ColourName());
        Assert.DoesNotContain("blue", Pour(Mix("vitc_sol", 5, 0.1), d).ColourName());
        Assert.Contains("lilac", Mix("KCl", 5, 0.5).FlameColour());
        Assert.Contains("crimson", Mix("LiCl", 5, 0.5).FlameColour() + Mix("SrCl2", 5, 0.5).FlameColour());
        Assert.True(Mix("NaCl", 10, 0.1).ConductivityUScm() > Mix("water", 10).ConductivityUScm() * 10);
    }
}
