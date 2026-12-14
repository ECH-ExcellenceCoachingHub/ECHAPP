// ECH Labs — the open lab ("free" mode). The student walks in, opens the store
// cupboard, takes what they need (it is set out on a free bench), works however they
// like, records readings and notes in a lab notebook and writes a conclusion.
// Safety is watched live (eye protection, hand hygiene, gloves, sharps, medicine
// checks, short circuits). Engine-independent; mirrors backend scoring.service.js.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace ECHLabs.Core
{
    public sealed class Notebook
    {
        [JsonProperty("taken")] public List<TakenItem> Taken = new List<TakenItem>();
        [JsonProperty("readings")] public List<NotebookReading> Readings = new List<NotebookReading>();
        [JsonProperty("notes")] public List<NotebookNote> Notes = new List<NotebookNote>();
        [JsonProperty("safety")] public List<SafetySlip> Safety = new List<SafetySlip>();
        [JsonProperty("conclusion")] public string Conclusion;
    }
    public sealed class TakenItem
    {
        [JsonProperty("id")] public string Id;
        [JsonProperty("type")] public string Type;
        [JsonProperty("t")] public double T;
        [JsonProperty("returned")] public bool Returned;
    }
    public sealed class NotebookReading
    {
        [JsonProperty("label")] public string Label;
        [JsonProperty("unit")] public string Unit;
        [JsonProperty("value")] public double Value;
        [JsonProperty("item")] public string Item;
        [JsonProperty("key")] public string Key;
        [JsonProperty("truth", NullValueHandling = NullValueHandling.Ignore)] public double? Truth;
        [JsonProperty("ok")] public bool Ok;
        [JsonProperty("t")] public double T;
    }
    public sealed class NotebookNote
    {
        [JsonProperty("text")] public string Text;
        [JsonProperty("t")] public double T;
    }
    public sealed class SafetySlip
    {
        [JsonProperty("id")] public string Id;
        [JsonProperty("message")] public string Message;
        [JsonProperty("t")] public double T;
    }

    /// <summary>Something that can be read off an item and written in the notebook.</summary>
    public sealed class ReadingOption
    {
        public string Item, Key, Label, Unit, Truth;
        public double Tolerance;
        public override string ToString() => $"{Label}{(string.IsNullOrEmpty(Unit) ? "" : " (" + Unit + ")")}";
    }

    /// <summary>Where items go when taken from the cupboard: large items need a free place, small ones share (up to 4 a place).</summary>
    public static class BenchPlanner
    {
        public const int PlaceCapacity = 4;
        static readonly string[] NotBench = { "store.", "shelf.", "ppe.", "sink", "bed.", "floor." };
        public static bool IsBench(string slot) => !NotBench.Any(p => slot.StartsWith(p, StringComparison.Ordinal));

        static int Weight(string type)
        {
            var it = Inventory.Get(type);
            if (it == null) return 1;
            if (it.Arch == "wearable") return 0;
            return it.Small ? 1 : PlaceCapacity;
        }

        public static string SlotFor(LabWorld w, string type)
        {
            var it = Inventory.Get(type);
            var slots = Inventory.Slots(w.Definition.Environment);
            string place = it?.Place ?? "bench";
            string prefix = place == "ppe" ? "ppe." : place == "bed" ? "bed." : place == "floor" ? "floor." : null;
            var used = new Dictionary<string, int>();
            foreach (var e in w.Definition.Equipment) if (e.Slot != null) used[e.Slot] = (used.TryGetValue(e.Slot, out var n) ? n : 0) + Weight(e.Type);
            int Used(string s) => used.TryGetValue(s, out var n) ? n : 0;
            if (prefix == "ppe.") return slots.FirstOrDefault(s => s.StartsWith("ppe.", StringComparison.Ordinal)) ?? slots.FirstOrDefault(IsBench);
            var preferred = prefix != null ? slots.Where(s => s.StartsWith(prefix, StringComparison.Ordinal)).ToList() : new List<string>();
            int need = Weight(type);
            // Beds hold one patient; floor places one large item.
            if (prefix == "bed.") return preferred.FirstOrDefault(s => !w.Definition.Equipment.Any(e => e.Slot == s && Inventory.ArchOf(e.Type) == "patient")) ?? preferred.FirstOrDefault() ?? slots.FirstOrDefault(IsBench);
            foreach (var s in preferred) if (Used(s) + need <= PlaceCapacity) return s;
            var bench = slots.Where(IsBench).ToList();
            foreach (var s in bench) if (Used(s) + need <= PlaceCapacity) return s;
            // Full: the least crowded bench place (items will be packed closer together).
            return bench.OrderBy(Used).FirstOrDefault() ?? slots.FirstOrDefault();
        }
    }

    /// <summary>An open-lab session: cupboard, notebook and live safety watch.</summary>
    public sealed class OpenLab
    {
        public const int SlipPenalty = 15;
        public const int MaxTaken = 39;

        readonly LabWorld w;
        public readonly Notebook Notebook;
        readonly Dictionary<string, double> sharpUsedAt = new Dictionary<string, double>();
        readonly HashSet<string> slipped = new HashSet<string>();

        public event Action<SafetySlip> Slip;

        public OpenLab(LabWorld world, Notebook notebook = null)
        {
            w = world;
            Notebook = notebook ?? new Notebook();
            foreach (var s in Notebook.Safety) slipped.Add(s.Id);
            w.OnEvent += OnWorldEvent;
        }

        public string Environment => w.Definition.Environment;
        public IReadOnlyList<string> Store => Inventory.Store(Environment);
        public int TakenCount => w.Definition.Equipment.Count(e => e.Type != "store_cupboard");

        // ─── Cupboard ────────────────────────────────────────────────────────

        /// <summary>Takes an item from the store with the chosen settings (e.g. solution and volume); returns its id.</summary>
        public string Take(string type, IDictionary<string, JToken> choices = null)
        {
            if (!Inventory.TryGet(type, out var it)) return null;
            if (TakenCount >= MaxTaken) { w.Emit("info", "store", "Your bench is full — put something back first."); return null; }
            int same = w.Definition.Equipment.Count(e => e.Type == type);
            var spec = new EquipmentSpec
            {
                Type = type,
                Slot = BenchPlanner.SlotFor(w, type),
                Label = same > 0 ? $"{it.Title} {same + 1}" : it.Title,
                Init = it.InitFor(choices),
            };
            // Choices described in the label: "Beaker (250 mL) — copper sulfate 0.5 M".
            string detail = Describe(it, spec.Init);
            if (detail != null) spec.Label += " — " + detail;
            w.AddEquipment(spec);
            Notebook.Taken.Add(new TakenItem { Id = spec.Id, Type = type, T = Math.Round(w.Time, 1) });
            if (w.Definition.FindEquipment("store") != null) w.Set("store", "taken", (double)Notebook.Taken.Count(t => !t.Returned));
            return spec.Id;
        }

        static string Describe(InventoryItem it, Dictionary<string, JToken> init)
        {
            var parts = new List<string>();
            if (init.TryGetValue("solution", out var sol) && sol.Type == JTokenType.String && (string)sol != "water" && (string)sol != "")
            {
                string id = (string)sol;
                if (id == Materials.Empty) parts.Add("empty");
                else
                {
                    bool known = ECHLabs.Sim.Chem.Recipes.TryGetValue(id, out var recipe);
                    // The store's own wording ("Hydrochloric acid (HCl)"), else the recipe name.
                    string shown = it.Params?.FirstOrDefault(p => (string)p["key"] == "solution")?["options"] is JArray opts
                        ? opts.OfType<JObject>().Where(o => (string)o["value"] == id).Select(o => (string)o["label"]).FirstOrDefault() : null;
                    shown ??= known ? recipe.Name : id.Replace('_', ' ');
                    string s = char.ToLowerInvariant(shown[0]) + shown.Substring(1);
                    bool fixedStrength = known && (recipe.FixedStrength || recipe.Solid && recipe.WaterMlPerUnit > 0);
                    if (!fixedStrength && init.TryGetValue("conc", out var c) && (c.Type == JTokenType.Float || c.Type == JTokenType.Integer)) s += $" {(double)c:0.##} M";
                    parts.Add(s);
                }
            }
            foreach (var k in new[] { "drug", "fluid", "condition", "specimen", "organism", "material" })
                if (init.TryGetValue(k, out var v) && v.Type == JTokenType.String && !string.IsNullOrEmpty((string)v) && (it.Params?.Count ?? 0) > 0) parts.Add(((string)v).Replace('_', ' '));
            return parts.Count > 0 ? string.Join(", ", parts) : null;
        }

        /// <summary>Puts an item back in the store.</summary>
        public bool Return(string id)
        {
            var spec = w.Spec(id);
            if (spec == null || spec.Type == "store_cupboard") return false;
            if (Inventory.ArchOf(spec.Type) == "patient") { w.Emit("info", id, "The patient stays in bed."); }
            if (!w.RemoveEquipment(id)) return false;
            var t = Notebook.Taken.LastOrDefault(x => x.Id == id && !x.Returned);
            if (t != null) t.Returned = true;
            if (w.Definition.FindEquipment("store") != null) w.Set("store", "taken", (double)Notebook.Taken.Count(x => !x.Returned));
            return true;
        }

        /// <summary>After a resume: puts the items that were out back on the bench (state is restored separately).</summary>
        public void Reinstate()
        {
            foreach (var t in Notebook.Taken.Where(x => !x.Returned))
                if (w.Spec(t.Id) == null && Inventory.TryGet(t.Type, out var it))
                    w.AddEquipment(new EquipmentSpec { Id = t.Id, Type = t.Type, Slot = BenchPlanner.SlotFor(w, t.Type), Label = it.Title, Init = it.InitFor() });
        }

        // ─── Notebook ────────────────────────────────────────────────────────

        public List<ReadingOption> ReadingOptions(string id)
        {
            var list = new List<ReadingOption>();
            var spec = w.Spec(id);
            var it = spec != null ? Inventory.Get(spec.Type) : null;
            if (it?.Readings == null) return list;
            foreach (var r in it.Readings)
                list.Add(new ReadingOption
                {
                    Item = id,
                    Key = (string)r["key"],
                    Label = (string)r["label"],
                    Unit = (string)r["unit"] ?? "",
                    Truth = ((string)r["truth"])?.Replace("{id}", id),
                    Tolerance = (double?)r["tolerance"] ?? 0,
                });
            return list;
        }

        public double? TruthOf(ReadingOption o)
        {
            if (string.IsNullOrEmpty(o?.Truth)) return null;
            try { double v = Expr.Number(o.Truth, w); return double.IsNaN(v) || double.IsInfinity(v) ? (double?)null : v; }
            catch (ExprException) { return null; }
        }

        /// <summary>Writes a reading in the notebook. It is checked against what the instrument really shows.</summary>
        public NotebookReading Record(ReadingOption o, double value)
        {
            double? truth = TruthOf(o);
            bool ok = truth.HasValue && Math.Abs(value - truth.Value) <= o.Tolerance + Math.Max(1e-9, Math.Abs(truth.Value) * 0.005);
            var r = new NotebookReading
            {
                Label = $"{w.Label(o.Item)}: {o.Label}", Unit = o.Unit, Value = value, Item = o.Item, Key = o.Key,
                Truth = truth.HasValue ? Math.Round(truth.Value, 4) : (double?)null, Ok = ok, T = Math.Round(w.Time, 1),
            };
            Notebook.Readings.Add(r);
            if (Notebook.Readings.Count > 200) Notebook.Readings.RemoveAt(0);
            return r;
        }
        /// <summary>A free-form reading (no instrument behind it, e.g. counted bubbles): not checked.</summary>
        public NotebookReading RecordFree(string label, string unit, double value)
        {
            var r = new NotebookReading { Label = label, Unit = unit ?? "", Value = value, T = Math.Round(w.Time, 1) };
            Notebook.Readings.Add(r);
            return r;
        }
        public void AddNote(string text)
        {
            if (string.IsNullOrWhiteSpace(text)) return;
            Notebook.Notes.Add(new NotebookNote { Text = text.Trim().Length > 1000 ? text.Trim().Substring(0, 1000) : text.Trim(), T = Math.Round(w.Time, 1) });
        }
        public void SetConclusion(string text) => Notebook.Conclusion = text == null ? null : text.Length > 2000 ? text.Substring(0, 2000) : text;

        // ─── Safety ──────────────────────────────────────────────────────────

        bool Worn(params string[] types) => w.Definition.Equipment.Any(e => types.Contains(e.Type) && w.Bool(e.Id, "worn"));
        bool EyesProtected => Worn("goggles", "face_shield");
        bool Gloved => Worn("gloves", "sterile_gloves");

        static readonly HashSet<string> WaterLike = new HashSet<string> { "water", "distilled_water", "tap_water", "rain_water", "bottled_water", "empty", "" };

        public void CheckSafety()
        {
            bool nursing = Environment == "NursingLab";
            var eq = w.Definition.Equipment;
            if (!nursing)
            {
                bool flame = eq.Any(e => (e.Type == "bunsen_burner" || (Inventory.Get(e.Type)?.SimBool("flame") ?? false)) && w.Bool(e.Id, "lit"));
                bool chemicals = eq.Any(e => w.Bool(e.Id, "poured") && !WaterLike.Contains(w.Str(e.Id, "solution") ?? ""));
                if ((flame || chemicals) && !EyesProtected)
                    Raise("eye_protection", flame ? "A flame is lit and you are not wearing eye protection. Put your goggles on." : "You are handling chemicals without eye protection. Put your goggles on.");
                if (eq.Any(e => e.Type == "breadboard" && w.Bool(e.Id, "shortCircuit")))
                    Raise("short_circuit", "Short circuit! Wires get hot — switch off and always include a resistor or a lamp.");
                if (flame && eq.Any(e => (e.Type == "reagent_bottle" || Inventory.ArchOf(e.Type) == "vessel") && (w.Str(e.Id, "solution") ?? "").Contains("ethanol") && w.Bool(e.Id, "poured")))
                    Raise("flammable", "Ethanol is flammable — never use it near a naked flame. Heat it in a water bath.");
            }
            else
            {
                var patient = eq.FirstOrDefault(e => Inventory.ArchOf(e.Type) == "patient");
                bool handsDone = eq.Any(e => Inventory.KindOf(e.Type) == "hands" && w.Num(e.Id, "lastUsedS", -1) >= 0);
                if (patient != null && w.Bool(patient.Id, "touched") && !handsDone)
                    Raise("hand_hygiene", "Clean your hands before touching the patient (WHO moment 1): hand rub for 20–30 s or wash with soap.");
                foreach (var e in eq)
                {
                    var it = Inventory.Get(e.Type);
                    if (it == null) continue;
                    bool sharp = (it.Arch == "syringe" && !it.SimBool("oral") && w.Bool(e.Id, "given")) || (it.SimBool("sharp") && w.Bool(e.Id, "used"));
                    if (sharp && !sharpUsedAt.ContainsKey(e.Id)) { sharpUsedAt[e.Id] = w.Time; if (!Gloved) Raise("gloves", "Wear gloves for injections, cannulas and blood tests."); }
                    if (sharp && !w.Bool(e.Id, "disposed") && w.Time - sharpUsedAt[e.Id] > 90)
                        Raise("sharps", "A used needle has been left out. Put sharps straight into the sharps bin — never re-sheath.");
                    if (it.Arch == "medicine" && w.Bool(e.Id, "poured") && !w.Bool(e.Id, "checked"))
                        Raise("medicine_check", "Check the medicine label (right drug, dose, route, time, patient; expiry) before you draw it up.");
                }
            }
        }

        /// <summary>When the student finishes: anything still unsafe is noted.</summary>
        public void CheckOnFinish()
        {
            foreach (var kv in sharpUsedAt) if (w.Spec(kv.Key) != null && !w.Bool(kv.Key, "disposed")) { Raise("sharps", "A used needle was left out at the end. Sharps go straight into the sharps bin."); break; }
            if (w.Definition.Equipment.Any(e => (e.Type == "bunsen_burner" || (Inventory.Get(e.Type)?.SimBool("flame") ?? false)) && w.Bool(e.Id, "lit")))
                Raise("flame_left", "A flame was left burning. Turn off the burner before you leave.");
        }

        void OnWorldEvent(WorldEvent e)
        {
            if (e.Type == "hazard") Raise("hz_" + Key(e.Message), e.Message);
            else if (e.Type == "shortCircuit") Raise("short_circuit", "Short circuit! Switch off the supply.");
            else if (e.Type == "overflow") Raise("overflow", e.Message + " Don't overfill containers.");
        }
        static string Key(string message)
        {
            var s = new string((message ?? "").ToLowerInvariant().Where(char.IsLetter).Take(24).ToArray());
            return s.Length > 0 ? s : "hazard";
        }

        void Raise(string id, string message)
        {
            if (!slipped.Add(id)) return;
            var s = new SafetySlip { Id = id, Message = message, T = Math.Round(w.Time, 1) };
            Notebook.Safety.Add(s);
            Slip?.Invoke(s);
        }

        // ─── Score (same rules as backend scoreOpenLab) ──────────────────────

        public static ScoreBreakdown Score(ScenarioDefinition def, AttemptProgress a)
        {
            var nb = a.Notebook ?? new Notebook();
            var checkedR = nb.Readings.Where(r => r.Truth.HasValue).ToList();
            int accuracy = checkedR.Count > 0 ? JsRound(checkedR.Count(r => r.Ok) / (double)checkedR.Count * 100) : 100;
            int slips = nb.Safety.Select(h => h.Id).Distinct().Count();
            int safety = Clamp(100 - slips * SlipPenalty);
            var parts = new[] { nb.Taken.Count > 0, nb.Readings.Count + nb.Notes.Count > 0, nb.Conclusion != null && nb.Conclusion.Length >= 10 };
            int procedure = Clamp(JsRound(parts.Count(p => p) / (double)parts.Length * 100) - Math.Min(a.Mistakes * 1, 15));
            int total = JsRound(accuracy * 0.4 + procedure * 0.4 + safety * 0.2);
            var res = new ScoreBreakdown { Accuracy = accuracy, Procedure = procedure, Safety = safety, Total = total, AllStepsDone = true, Passed = total >= def.PassScore };
            int n = 0;
            foreach (var r in checkedR.Take(20)) res.Results.Add(new ResultGrade { Key = $"n{++n}", Label = r.Label, Unit = r.Unit, Actual = r.Value, Expected = r.Truth.Value, Grade = r.Ok ? 100 : 0 });
            return res;
        }
        static int Clamp(double v) => (int)Math.Min(Math.Max(v, 0), 100);
        static int JsRound(double v) => (int)Math.Floor(v + 0.5);

        public static string Format(double v) => v.ToString("0.###", CultureInfo.InvariantCulture);
    }
}
