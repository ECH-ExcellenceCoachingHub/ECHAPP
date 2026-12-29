// A "robot student" that tries every way of pouring one thing into another, putting one thing
// in / on another and dipping probes in, for every item in every room's store cupboard, and
// reports the combinations that do not do what a student would expect.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using ECHLabs.Core;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using Xunit;
using Xunit.Abstractions;

public class ActionSweepTests
{
    readonly ITestOutputHelper output;
    public ActionSweepTests(ITestOutputHelper output) { this.output = output; }

    const double Dt = 1.0 / 30;
    static readonly string[] Rooms = { "ChemLab", "BioLab", "PhysicsLab", "NursingLab" };

    static void EnsureLoaded()
    {
        lock (typeof(Inventory))
            if (!Inventory.Loaded) Inventory.Load(JObject.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "catalog.json"))));
    }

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
                id = "sweep", version = 1, title = "Open lab", summary = "s", subject = "chemistry", environment = room, mode = "free",
                objectives = new[] { "o" }, equipment = new object[0], variables = new { }, steps = new object[0],
            }));
            W = new LabWorld(def, 7);
            R = new ScenarioRuntime(def, W);
            R.Start();
            W.OnEvent += e => Events.Add(e);
        }
        public string Take(string type, Dictionary<string, JToken> choices = null) => R.Open.Take(type, choices);
        public Feedback Do(IntentType t, string target, string into = null, double? value = null, string text = null) => R.Handle(Intent.Of(t, target, into, value, text));
        public void Wait(double s) { for (double t = 0; t < s - 1e-9; t += Dt) R.Tick(Dt); }
        /// <summary>Takes the first store item of one of these types that the room stocks.</summary>
        public string Store(params string[] types) { foreach (var t in types) if (Inventory.Store(W.Definition.Environment).Contains(t)) return Take(t); return null; }
    }

    static bool IsLiquidVessel(InventoryItem it) => it.Arch == "vessel" && !it.SimBool("filter") && !it.SimBool("membrane") && it.Intents.Contains("Pour");

    static Dictionary<string, JToken> Filled(InventoryItem it)
    {
        var p = it.Params?.FirstOrDefault(x => (string)x["key"] == "solution");
        if (p == null) return null;
        double cap = it.CapacityMl > 0 ? it.CapacityMl : 100;
        return new Dictionary<string, JToken> { ["solution"] = "water", ["volume"] = Math.Round(cap * 0.5, 1) };
    }

    [Fact]
    public void Every_liquid_container_pours_into_every_other_container()
    {
        var problems = new List<string>();
        foreach (var room in Rooms)
        {
            var store = Inventory.Store(room).Select(Inventory.Get).ToList();
            var vessels = store.Where(IsLiquidVessel).ToList();
            foreach (var src in vessels)
            {
                var b = new Bench(room);
                var s = b.Take(src.Type, Filled(src));
                if (s == null) { problems.Add($"{room}: cannot take {src.Type}"); continue; }
                if (b.W.MixtureOf(s) == null || b.W.MixtureOf(s).LiquidMl < 0.01) { problems.Add($"{room}: {src.Type} filled with water has no liquid"); continue; }
                foreach (var dst in vessels.Take(30))
                {
                    if (b.R.Open.TakenCount >= OpenLab.MaxTaken - 1) break;
                    var d = b.Take(dst.Type);
                    var choice = Materials.PourAmount(b.W, s, d);
                    double before = b.W.MixtureOf(d)?.LiquidMl ?? 0;
                    double srcBefore = b.W.MixtureOf(s).LiquidMl;
                    if (srcBefore < 0.05) break;
                    if (choice == null) { problems.Add($"{room}: no amount offered pouring {src.Type} → {dst.Type}"); continue; }
                    var fb = b.Do(IntentType.Pour, s, d, Math.Min(choice.Default, choice.Max) * choice.ToValue);
                    double after = b.W.MixtureOf(d)?.LiquidMl ?? 0;
                    if (fb.Kind == FeedbackKind.Impossible || after <= before + 1e-6)
                        problems.Add($"{room}: pour {src.Type} → {dst.Type}: {fb.Kind}, receiver {before:0.##} → {after:0.##} mL");
                }
            }
        }
        foreach (var p in problems.Distinct()) output.WriteLine(p);
        Assert.True(problems.Count == 0, $"{problems.Count} pour problems:\n" + string.Join("\n", problems.Distinct().Take(80)));
    }

    /// <summary>Things that hold or carry other things.</summary>
    static bool IsHost(InventoryItem it) => it.Arch == "support" || it.Arch == "heater" || it.Arch == "bath" || it.Arch == "balance" || it.Arch == "vessel" || it.Arch == "disposal";

    /// <summary>Inventory items whose "Place in / on…" action is a Grab (same rule as the prefabs / ContainerView).</summary>
    static bool GrabPlaces(InventoryItem it)
        => it.Arch == "vessel" ? it.Intents.Contains("Grab")
         : it.Arch != null && it.Intents.Contains("Grab") && !Inventory.GrabIsUse(it.Arch);

    static bool Movable(InventoryItem it) => it.Arch != "patient" && it.Arch != "store" && it.Arch != "wearable" && it.Place != "bed";

    [Fact]
    public void Everything_can_be_put_in_or_on_every_holder_and_moved_back_onto_the_bench()
    {
        var problems = new List<string>();
        foreach (var room in Rooms)
        {
            var store = Inventory.Store(room).Select(Inventory.Get).ToList();
            var hosts = store.Where(IsHost).ToList();
            foreach (var item in store.Where(Movable))
            {
                var b = new Bench(room);
                var id = b.Take(item.Type);
                if (id == null) { problems.Add($"{room}: cannot take {item.Type}"); continue; }
                var how = GrabPlaces(item) ? IntentType.Grab : IntentType.Move;
                foreach (var host in hosts.Take(30))
                {
                    if (host.Type == item.Type) continue;
                    if (b.R.Open.TakenCount >= OpenLab.MaxTaken - 1) break;
                    var h = b.Take(host.Type);
                    var fb = b.Do(how, id, h);
                    // Things the loop dips and brings back (flame-test loop) or that are "used" on the host stay out by design.
                    bool comesBack = item.Kind == "flame_loop" || item.Kind == "glucose";
                    string at = b.W.Str(id, "placedIn") ?? b.W.Str(id, "in") ?? b.W.Str(id, "from");
                    if (fb.Kind == FeedbackKind.Impossible) { if (how == IntentType.Move) problems.Add($"{room}: move {item.Type} into {host.Type} refused"); }
                    else if (at != h && !comesBack)
                        problems.Add($"{room}: {how} {item.Type} ({item.Arch}) in/on {host.Type} ({host.Arch}): said OK but it is at '{at ?? "nowhere"}'");
                    // Lift it off onto a spot of the bench.
                    var back = b.Do(IntentType.Move, id, null, null, "0.4,0.92,-1.2");
                    if (back.Kind == FeedbackKind.Impossible || (b.W.Str(id, "placedIn") ?? b.W.Str(id, "in")) != null || b.W.Str(id, "at") != "0.4,0.92,-1.2")
                        problems.Add($"{room}: {item.Type} cannot be moved off the {host.Type} onto the bench ({back.Kind})");
                }
            }
        }
        foreach (var p in problems.Distinct()) output.WriteLine(p);
        Assert.True(problems.Count == 0, $"{problems.Count} placement problems:\n" + string.Join("\n", problems.Distinct().Take(80)));
    }

    [Fact]
    public void Lifting_a_beaker_off_the_hot_plate_takes_it_off()
    {
        var b = new Bench("ChemLab");
        var beaker = b.Take("beaker");
        var plate = b.Take("hot_plate");
        b.Do(IntentType.Grab, beaker, plate);
        Assert.Equal(plate, b.W.Str(beaker, "placedIn"));
        b.Do(IntentType.Grab, beaker, null); // "Place in / on…" then nothing chosen: back on the bench
        Assert.Null(b.W.Str(beaker, "placedIn"));
    }

    [Fact]
    public void Nothing_goes_inside_itself_or_inside_what_it_holds()
    {
        var b = new Bench("ChemLab");
        var tripod = b.Take("tripod");
        var beaker = b.Take("beaker");
        Assert.NotEqual(FeedbackKind.Impossible, b.Do(IntentType.Grab, beaker, tripod).Kind);
        Assert.Equal(FeedbackKind.Impossible, b.Do(IntentType.Move, tripod, beaker).Kind);
        Assert.Null(b.W.Str(tripod, "placedIn"));
        Assert.Equal(FeedbackKind.Impossible, b.Do(IntentType.Grab, beaker, beaker).Kind);
        Assert.Equal(tripod, b.W.Str(beaker, "placedIn"));
    }

    [Fact]
    public void A_container_can_be_emptied_into_the_sink_and_used_again()
    {
        var b = new Bench("ChemLab");
        var beaker = b.Take("beaker", new Dictionary<string, JToken> { ["solution"] = "HCl", ["conc"] = 1.0, ["volume"] = 100 });
        Assert.True(b.W.MixtureOf(beaker).LiquidMl > 99);
        Assert.NotEqual(FeedbackKind.Impossible, b.Do(IntentType.Empty, beaker).Kind);
        Assert.Equal(0, b.W.MixtureOf(beaker).LiquidMl, 6);
        Assert.Equal(0, b.W.Num(beaker, "volumeMl"), 6);
        Assert.InRange(b.W.Num(beaker, "pH"), 6.5, 7.5);
        var water = b.Take("wash_bottle");
        b.Do(IntentType.Pour, water, beaker, 20);
        Assert.InRange(b.W.MixtureOf(beaker).LiquidMl, 19.9, 20.1);
    }

    [Fact]
    public void A_test_tube_in_a_beaker_of_hot_water_warms_up_to_the_water()
    {
        var b = new Bench("ChemLab");
        var beaker = b.Take("beaker", new Dictionary<string, JToken> { ["solution"] = "water", ["volume"] = 150, ["temperature"] = 80 });
        var tube = b.Take("test_tube", new Dictionary<string, JToken> { ["solution"] = "water", ["volume"] = 10 });
        double start = b.W.MixtureOf(tube).TemperatureC;
        b.Do(IntentType.Grab, tube, beaker);
        b.Wait(120);
        double t = b.W.MixtureOf(tube).TemperatureC, water = b.W.MixtureOf(beaker).TemperatureC;
        Assert.True(t > start + 25, $"tube {start:0.0} → {t:0.0} °C in water at {water:0.0} °C");
        Assert.True(t <= water + 2, $"tube {t:0.0} °C hotter than the water {water:0.0} °C");
    }

    [Fact]
    public void A_balance_weighs_what_is_inside_the_beaker_on_it()
    {
        var b = new Bench("PhysicsLab");
        var bal = b.Take("balance");
        var beaker = b.Take("beaker_100");
        b.Do(IntentType.Grab, beaker, bal);
        b.Wait(0.2);
        double empty = b.W.Num(bal, "reading");
        var block = b.Take("metal_block");
        b.Do(IntentType.Grab, block, beaker);
        b.Wait(0.2);
        Assert.Equal(b.W.Num(block, "massG"), b.W.Num(bal, "reading") - empty, 1);
    }

    [Fact]
    public void Pouring_into_something_that_cannot_hold_liquid_is_refused_before_anything_spills()
    {
        var b = new Bench("ChemLab");
        var beaker = b.Take("beaker", new Dictionary<string, JToken> { ["solution"] = "water", ["volume"] = 100 });
        var tube = b.Take("test_tube");
        var tripod = b.Take("tripod");
        var plate = b.Take("hot_plate");
        var jar = b.Take("solid_jar");
        Assert.True(Materials.CanPourInto(b.W, beaker, tube));
        Assert.False(Materials.CanPourInto(b.W, beaker, tripod));
        Assert.False(Materials.CanPourInto(b.W, beaker, plate));
        Assert.False(Materials.CanPourInto(b.W, beaker, beaker));
        Assert.True(Materials.CanPourInto(b.W, jar, beaker));
        Assert.False(Materials.CanPourInto(b.W, jar, tripod));
    }

    [Fact]
    public void Every_liquid_container_can_receive_from_every_other_according_to_CanPourInto()
    {
        foreach (var room in Rooms)
        {
            var b = new Bench(room);
            var vessels = Inventory.Store(room).Select(Inventory.Get).Where(IsLiquidVessel).Take(20).Select(it => b.Take(it.Type)).Where(x => x != null).ToList();
            foreach (var x in vessels) foreach (var y in vessels) if (x != y) Assert.True(Materials.CanPourInto(b.W, x, y), $"{room}: {x} → {y}");
        }
    }

    /// <summary>
    /// A student's own experiment as the backend builder compiles it (custom-experiment-move-empty.json,
    /// from project.service compileProject): a tube in a beaker of hot water, a thermometer in the tube,
    /// a beaker carried into another with Move, pours between original and store glassware and into a
    /// burette, then both beakers emptied. Every step must complete.
    /// </summary>
    [Fact]
    public void A_custom_experiment_with_placing_moving_pouring_and_emptying_runs_to_the_end()
    {
        EnsureLoaded();
        var def = ScenarioDefinition.FromJson(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "custom-experiment-move-empty.json")));
        var w = new LabWorld(def, 3);
        var rt = new ScenarioRuntime(def, w);
        rt.Start();
        void Do(Intent i) { var fb = rt.Handle(i); Assert.True(fb.Kind != FeedbackKind.Impossible && fb.Kind != FeedbackKind.WrongAction, $"{i}: {fb.Kind} {fb.Message}"); for (int k = 0; k < 15; k++) rt.Tick(Dt); }
        Do(Intent.Of(IntentType.Grab, "t", "b"));
        Do(Intent.Of(IntentType.Connect, "th", "t"));
        Do(Intent.Of(IntentType.Move, "b2", "b"));   // carried there with Move: counts as placing it
        Do(Intent.Of(IntentType.Pour, "b", "b2", 20));
        Do(Intent.Of(IntentType.Pour, "b2", "bur"));
        Do(Intent.Of(IntentType.Empty, "b"));
        Do(Intent.Of(IntentType.Empty, "b2"));
        Assert.True(rt.IsComplete, "stopped at " + rt.Current?.Id);
        Assert.Equal(0, w.Mistakes);
    }

    [Fact]
    public void A_container_taken_empty_is_named_by_what_is_in_it()
    {
        var b = new Bench("ChemLab");
        var acid = b.Take("reagent_bottle", new Dictionary<string, JToken> { ["solution"] = "HCl", ["conc"] = 1.0, ["volume"] = 500 });
        var tube = b.Take("boiling_tube");
        var jar = b.Take("solid_jar", new Dictionary<string, JToken> { ["substance"] = "Mg" });
        Assert.EndsWith("— empty", b.W.Label(tube));
        b.Do(IntentType.Pour, acid, tube, 10);
        Assert.EndsWith("— hydrochloric acid", b.W.Label(tube));
        b.Do(IntentType.Pour, jar, tube, 0.1);
        Assert.Contains("hydrochloric acid + magnesium", b.W.Label(tube));
        b.Do(IntentType.Empty, tube);
        Assert.EndsWith("— empty", b.W.Label(tube));
    }

    [Fact]
    public void Failed_actions_in_the_open_lab_are_reported_as_failed()
    {
        var b = new Bench("ChemLab");
        var empty = b.Take("beaker_100");
        var other = b.Take("test_tube");
        var fb = b.Do(IntentType.Pour, empty, other, 5);
        Assert.Equal(FeedbackKind.Impossible, fb.Kind); // nothing to pour: no animation, a message instead
    }
}
