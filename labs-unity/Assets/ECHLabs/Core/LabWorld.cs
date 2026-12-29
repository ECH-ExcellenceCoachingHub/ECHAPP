// ECH Labs — the simulated lab: equipment state + behaviour, engine-independent.
// Unity components (ECHLabs.Runtime) render this state; they never own the science.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace ECHLabs.Core
{
    /// <summary>
    /// Move: put anything anywhere — on a spot of the bench (Text = "x,y,z") or in / on another item (Into).
    /// Empty: tip a container's contents into the sink and rinse it.
    /// (Appended at the end: saved attempts and the backend store intents by name.)
    /// </summary>
    public enum IntentType { Select, Grab, Release, Pour, Rotate, Inspect, Toggle, Connect, Type, Move, Empty }

    /// <summary>
    /// Everything a student can do, independent of input device: a mouse click, a tap,
    /// a 1.2 s gaze dwell in Cardboard and an XR controller trigger all become Intents.
    /// </summary>
    public struct Intent
    {
        public IntentType Type;
        public string Target;  // equipment acted on
        public string Into;    // receiver (pour into, place onto, connect to)
        public double? Value;  // knob/tap position, amount in mL, angle…
        public string Text;    // typed command (terminals)

        public static Intent Of(IntentType type, string target, string into = null, double? value = null, string text = null)
            => new Intent { Type = type, Target = target, Into = into, Value = value, Text = text };

        public override string ToString()
            => $"{Type} {Target}{(Into != null ? " → " + Into : "")}{(Value.HasValue ? " = " + Value.Value.ToString("0.###", CultureInfo.InvariantCulture) : "")}";
    }

    public sealed class WorldEvent
    {
        public string Type;    // spill, overflow, reaction, shortCircuit…
        public string Source;
        public string Message;
    }

    public interface IEquipmentLogic
    {
        void Init(EquipmentSpec spec, LabWorld world);
        /// <summary>Applies an intent targeting this equipment. Returns false if the action is impossible.</summary>
        bool Apply(Intent intent, LabWorld world);
        void Tick(double dt, LabWorld world);
    }

    /// <summary>Equipment that can receive liquid (burette, flask, beaker…).</summary>
    public interface ILiquidReceiver
    {
        void Receive(LabWorld world, string solution, double conc, double volumeMl);
    }

    public sealed class LabWorld : IExprScope
    {
        public readonly ScenarioDefinition Definition;
        public readonly Dictionary<string, Dictionary<string, object>> Equipment = new Dictionary<string, Dictionary<string, object>>();
        public readonly Dictionary<string, Dictionary<string, object>> Variables = new Dictionary<string, Dictionary<string, object>>();
        public readonly Dictionary<string, double> Records = new Dictionary<string, double>();
        public readonly HashSet<string> Done = new HashSet<string>();
        public readonly Dictionary<string, IEquipmentLogic> Logic = new Dictionary<string, IEquipmentLogic>();
        /// <summary>Simulated contents of containers (beakers, tubes, flasks…), keyed by equipment id.</summary>
        public readonly Dictionary<string, ECHLabs.Sim.Mixture> Mixtures = new Dictionary<string, ECHLabs.Sim.Mixture>();
        public readonly Random Rng;
        public double Time;
        public int Mistakes;
        public int HintsUsed;

        public event Action<WorldEvent> OnEvent;

        public LabWorld(ScenarioDefinition def, int seed = 0)
        {
            Definition = def;
            Rng = new Random(seed == 0 ? Environment.TickCount : seed);
            foreach (var eq in def.Equipment) Equipment[eq.Id] = StateFromInit(eq);
            foreach (var eq in def.Equipment)
            {
                var logic = EquipmentLogics.Create(eq.Type);
                Logic[eq.Id] = logic;
                logic.Init(eq, this);
            }
            foreach (var kv in def.Variables) Variables[kv.Key] = new Dictionary<string, object>();
            VariableModels.UpdateAll(this);
        }

        static Dictionary<string, object> StateFromInit(EquipmentSpec eq)
        {
            var state = new Dictionary<string, object>();
            if (eq.Init != null)
                foreach (var kv in eq.Init)
                {
                    if (kv.Value == null || kv.Value.Type == Newtonsoft.Json.Linq.JTokenType.Null) { state[kv.Key] = null; continue; }
                    state[kv.Key] = kv.Value.Type == Newtonsoft.Json.Linq.JTokenType.String ? (object)kv.Value.ToString()
                                  : kv.Value.Type == Newtonsoft.Json.Linq.JTokenType.Boolean ? (object)kv.Value.ToObject<bool>()
                                  : kv.Value.Type == Newtonsoft.Json.Linq.JTokenType.Array || kv.Value.Type == Newtonsoft.Json.Linq.JTokenType.Object ? (object)kv.Value.ToString()
                                  : kv.Value.ToObject<double>();
                }
            return state;
        }

        // ─── Open lab: equipment taken from / returned to the store ──────────

        /// <summary>A free id for a new item of this type ("beaker", "beaker_2", …).</summary>
        public string NewId(string type)
        {
            string id = type; int n = 1;
            while (Logic.ContainsKey(id) || Definition.FindEquipment(id) != null) id = $"{type}_{++n}";
            return id;
        }

        /// <summary>Adds a piece of equipment while the lab is running (taken from the store cupboard).</summary>
        public EquipmentSpec AddEquipment(EquipmentSpec spec)
        {
            if (spec == null || string.IsNullOrEmpty(spec.Type)) return null;
            if (string.IsNullOrEmpty(spec.Id)) spec.Id = NewId(spec.Type);
            if (Logic.ContainsKey(spec.Id)) return Definition.FindEquipment(spec.Id);
            if (Definition.FindEquipment(spec.Id) == null) Definition.Equipment.Add(spec);
            Equipment[spec.Id] = StateFromInit(spec);
            var logic = EquipmentLogics.Create(spec.Type);
            Logic[spec.Id] = logic;
            logic.Init(spec, this);
            VariableModels.UpdateAll(this);
            Emit("added", spec.Id, $"{Label(spec.Id)} taken from the store.");
            return spec;
        }

        /// <summary>Puts an item back (or throws it away): anything resting in or connected to it is let go.</summary>
        public bool RemoveEquipment(string id)
        {
            var spec = Definition.FindEquipment(id);
            if (spec == null) return false;
            Definition.Equipment.Remove(spec);
            Logic.Remove(id); Equipment.Remove(id); Mixtures.Remove(id); exact.Remove(id);
            foreach (var s in Equipment.Values)
                foreach (var k in new[] { "placedIn", "in", "from", "to" })
                    if (s.TryGetValue(k, out var v) && v as string == id) s[k] = null;
            VariableModels.UpdateAll(this);
            Emit("removed", id, $"{spec.Label ?? spec.Type.Replace('_', ' ')} put away.");
            return true;
        }

        // ─── State access ────────────────────────────────────────────────────

        public double Num(string eq, string key, double fallback = 0)
            => Equipment.TryGetValue(eq, out var s) && s.TryGetValue(key, out var v) && v != null ? Expr.Num(v) : fallback;
        public bool Bool(string eq, string key)
            => Equipment.TryGetValue(eq, out var s) && s.TryGetValue(key, out var v) && Expr.Truthy(v);
        public string Str(string eq, string key)
            => Equipment.TryGetValue(eq, out var s) && s.TryGetValue(key, out var v) ? v as string : null;
        public void Set(string eq, string key, object value)
        {
            if (!Equipment.TryGetValue(eq, out var s)) Equipment[eq] = s = new Dictionary<string, object>();
            s[key] = value;
            if (exact.Count > 0 && exact.TryGetValue(eq, out var ex)) ex.Remove(key); // set from outside: forget the exact value
        }

        // Exact values behind rounded readings. Slow changes (a probe settling, SpO₂ rising 0.003 % per
        // frame, a culture growing) must accumulate on the exact number: rounding the stored state every
        // frame would throw them away and make results depend on the frame rate. Only what students see
        // (the state) is rounded.
        readonly Dictionary<string, Dictionary<string, double>> exact = new Dictionary<string, Dictionary<string, double>>();
        /// <summary>The exact value of a state key last written with <see cref="SetExact"/> (else the state value).</summary>
        public double Exact(string eq, string key, double fallback = 0)
            => exact.TryGetValue(eq, out var ex) && ex.TryGetValue(key, out var v) ? v : Num(eq, key, fallback);
        /// <summary>Keeps the exact value and publishes it rounded to <paramref name="decimals"/>.</summary>
        public void SetExact(string eq, string key, double value, int decimals)
        {
            Set(eq, key, Math.Round(value, Math.Max(0, decimals)));
            if (!exact.TryGetValue(eq, out var ex)) exact[eq] = ex = new Dictionary<string, double>();
            ex[key] = value;
        }
        public double Var(string name, string output)
            => Variables.TryGetValue(name, out var v) && v.TryGetValue(output, out var o) ? Expr.Num(o) : 0;

        public EquipmentSpec Spec(string id) => Definition.FindEquipment(id);
        public ECHLabs.Sim.Mixture MixtureOf(string id) => id != null && Mixtures.TryGetValue(id, out var m) ? m : null;
        /// <summary>Human name of a piece of equipment (its label, or its type).</summary>
        public string Label(string id)
        {
            var s = Spec(id);
            if (s == null) return id ?? "";
            return WithContents(id, !string.IsNullOrEmpty(s.Label) ? s.Label : s.Type.Replace('_', ' '));
        }

        const string EmptyTag = " — empty";

        /// <summary>
        /// A container taken "empty" from the store is named by what is in it now ("Test tube — hydrochloric
        /// acid", "— mixture" once different things are mixed, "— empty" again after it is emptied).
        /// </summary>
        public string WithContents(string id, string label)
        {
            if (label == null) return null;
            int k = label.IndexOf(EmptyTag, StringComparison.Ordinal);
            if (k < 0) return label;
            var m = MixtureOf(id);
            if (m == null || m.MassG < 1e-4) return label;
            var parts = (Str(id, "contents") ?? Str(id, "solution") ?? "").Split(new[] { '|' }, StringSplitOptions.RemoveEmptyEntries)
                .Select(p => { var n = ECHLabs.Sim.Chem.NameOf(p) ?? p; n = System.Text.RegularExpressions.Regex.Replace(n, @"\s*\(.*\)$", ""); return n.Length > 1 && char.IsUpper(n[0]) && !char.IsUpper(n[1]) ? char.ToLowerInvariant(n[0]) + n.Substring(1) : n; })
                .ToList();
            string what = parts.Count == 0 ? "contents" : parts.Count > 3 ? "mixture" : string.Join(" + ", parts);
            return label.Substring(0, k) + " — " + what + label.Substring(k + EmptyTag.Length);
        }

        static bool WaterLike(string s) => s == null || s == "water" || s == "distilled_water" || s == "tap_water" || s == Materials.Empty;

        /// <summary>Notes what went into a container (for its name): water only counts when it is all there is.</summary>
        public void NoteContents(string id, string added)
        {
            if (added == null || added == Materials.Empty) return;
            var list = (Str(id, "contents") ?? "").Split(new[] { '|' }, StringSplitOptions.RemoveEmptyEntries).ToList();
            if (WaterLike(added) && list.Count > 0) return;
            list.RemoveAll(x => WaterLike(x) && !WaterLike(added));
            if (!list.Contains(added)) list.Add(added);
            Set(id, "contents", string.Join("|", list));
            if (Str(id, "solution") == null || WaterLike(Str(id, "solution"))) Set(id, "solution", added);
        }
        public IEnumerable<EquipmentSpec> OfType(string type)
        {
            foreach (var e in Definition.Equipment) if (e.Type == type) yield return e;
        }

        public void Emit(string type, string source, string message) => OnEvent?.Invoke(new WorldEvent { Type = type, Source = source, Message = message });

        // ─── IExprScope ──────────────────────────────────────────────────────

        public object Resolve(IReadOnlyList<string> path)
        {
            if (path.Count == 0) return null;
            string head = path[0];
            if (path.Count == 1)
            {
                switch (head)
                {
                    case "time": return Time;
                    case "mistakes": return (double)Mistakes;
                    case "hintsUsed": return (double)HintsUsed;
                }
                return null;
            }
            if (path.Count != 2) return null;
            if (head == "record") return Records.TryGetValue(path[1], out var r) ? (object)r : null;
            if (Equipment.TryGetValue(head, out var eq)) return eq.TryGetValue(path[1], out var v) ? v : null;
            if (Variables.TryGetValue(head, out var vars)) return vars.TryGetValue(path[1], out var o) ? o : null;
            return null;
        }

        public bool IsDone(string stepId) => Done.Contains(stepId);

        // ─── Simulation ──────────────────────────────────────────────────────

        /// <summary>Executes an intent physically (sandbox: anything possible happens, right or wrong).</summary>
        public bool Apply(Intent intent)
        {
            if (intent.Target == null || !Logic.TryGetValue(intent.Target, out var logic)) return false;
            // Nothing can be put inside itself, or inside something that is resting in / on it.
            if ((intent.Type == IntentType.Grab || intent.Type == IntentType.Move || intent.Type == IntentType.Pour) && intent.Into != null)
            {
                if (intent.Into == intent.Target) return false;
                if ((intent.Type != IntentType.Pour) && Holds(intent.Target, intent.Into))
                {
                    Emit("info", intent.Target, $"The {Label(intent.Into)} is in / on the {Label(intent.Target)} — take it off first.");
                    return false;
                }
            }
            bool ok = intent.Type == IntentType.Move ? Move(intent, logic)
                    : intent.Type == IntentType.Empty ? EmptyOut(intent.Target, logic)
                    : logic.Apply(intent, this);
            VariableModels.UpdateAll(this);
            return ok;
        }

        /// <summary>Is <paramref name="other"/> resting in / on <paramref name="holder"/> (directly or on something that is)?</summary>
        public bool Holds(string holder, string other)
        {
            for (int hop = 0; other != null && hop < 16; hop++)
            {
                other = Str(other, "placedIn");
                if (other == holder) return true;
            }
            return false;
        }

        /// <summary>A spot on a bench or the floor ("x,y,z" in metres), as stored in the "at" state key.</summary>
        public static bool TryParseSpot(string text, out double x, out double y, out double z)
        {
            x = y = z = 0;
            var p = text?.Split(',');
            return p != null && p.Length == 3
                && double.TryParse(p[0], NumberStyles.Float, CultureInfo.InvariantCulture, out x)
                && double.TryParse(p[1], NumberStyles.Float, CultureInfo.InvariantCulture, out y)
                && double.TryParse(p[2], NumberStyles.Float, CultureInfo.InvariantCulture, out z)
                && !double.IsNaN(x + y + z) && !double.IsInfinity(x + y + z);
        }

        /// <summary>
        /// Moves an item: onto a spot of the bench (it is lifted out of / off whatever held it, probes are
        /// taken out, parts are unplugged), or into / onto another item. Whatever rests on it goes with it.
        /// </summary>
        bool Move(Intent i, IEquipmentLogic logic)
        {
            string id = i.Target;
            if (i.Into != null)
            {
                if (!Equipment.ContainsKey(i.Into)) return false;
                Set(id, "placedIn", i.Into);
                if (Logic.TryGetValue(i.Into, out var host) && host is DisposalLogic bin) bin.Receive(this, id);
                Emit("place", id, $"{Label(id)} put in / on the {Label(i.Into)}.");
                return true;
            }
            if (!TryParseSpot(i.Text, out _, out _, out _)) return false;
            // Take it off / out of what holds it, the way its own logic does (flask off the tile, paper out…).
            if (Str(id, "placedIn") != null)
            {
                if (logic is ContainerLogic || logic is FlaskLogic || logic is PlaceableLogic) logic.Apply(Intent.Of(IntentType.Grab, id), this);
                Set(id, "placedIn", null);
            }
            if (Str(id, "in") != null) logic.Apply(Intent.Of(IntentType.Release, id), this);
            if (Bool(id, "connected") || Bool(id, "inPlace") || Bool(id, "onStage"))
            {
                logic.Apply(Intent.Of(IntentType.Release, id), this);
                if (Bool(id, "connected") || Bool(id, "inPlace") || Bool(id, "onStage"))
                {
                    Emit("info", id, $"Disconnect the {Label(id)} first.");
                    return false;
                }
            }
            Set(id, "at", i.Text);
            return true;
        }

        /// <summary>Tips the contents into the sink and rinses the container with distilled water.</summary>
        bool EmptyOut(string id, IEquipmentLogic logic)
        {
            if (!Mixtures.TryGetValue(id, out var m) || logic is BuretteLogic) return logic.Apply(Intent.Of(IntentType.Empty, id), this);
            if (m.LiquidMl < 1e-6 && m.VolumeMl < 1e-6) { Emit("info", id, $"The {Label(id)} is already empty."); return true; }
            Mixtures[id] = new ECHLabs.Sim.Mixture();
            Set(id, "solution", null);
            Set(id, "conc", 0.0);
            Set(id, "filled", false);
            Set(id, "contents", null);
            Set(id, "hasIndicator", false);
            Set(id, "indicator", null);
            if (logic is FlaskLogic) { Set(id, "volumeMl", 0.0); Set(id, "baseAddedMl", 0.0); Set(id, "baseMol", 0.0); }
            if (Equipment.TryGetValue(id, out var st)) st.Remove("lastReaction");
            Materials.Sync(this, id);
            Emit("info", id, $"The {Label(id)} was emptied into the sink and rinsed with distilled water.");
            return true;
        }

        public void Tick(double dt)
        {
            Time += dt;
            foreach (var kv in Logic.ToArray()) kv.Value.Tick(dt, this); // a tick may add or remove equipment
            Materials.Tick(this, dt);
            VariableModels.UpdateAll(this);
        }

        /// <summary>
        /// Moves liquid from a container into a receiver. The contents (Sim.Mixture) move with it,
        /// so reactions happen in the receiver; legacy receivers (burette, flask) also get Receive().
        /// </summary>
        public bool Transfer(string intoId, string solution, double conc, double volumeMl, string fromId)
        {
            if (volumeMl <= 0) return false;
            ILiquidReceiver receiver = intoId != null && Logic.TryGetValue(intoId, out var target) ? target as ILiquidReceiver : null;
            var src = MixtureOf(fromId);
            var dst = receiver != null ? MixtureOf(intoId) : null;
            if (src != null && src.LiquidMl > 1e-9)
                src.PourInto(dst ?? new ECHLabs.Sim.Mixture(), Math.Min(1, volumeMl / src.LiquidMl));
            else if (dst != null)
                dst.AddRecipe(solution, conc, volumeMl);
            if (receiver != null)
            {
                receiver.Receive(this, solution, conc, volumeMl);
                Materials.Sync(this, fromId);
                Materials.Sync(this, intoId);
                return true;
            }
            Materials.Sync(this, fromId);
            Emit("spill", fromId, "Liquid spilled on the bench.");
            return false;
        }

        // ─── Save / resume ───────────────────────────────────────────────────

        static ECHLabs.Sim.Mixture MixtureFrom(object value)
        {
            IDictionary<string, object> d = value as IDictionary<string, object>;
            if (d == null && value is Newtonsoft.Json.Linq.JObject jo)
            {
                d = new Dictionary<string, object>();
                foreach (var p in jo.Properties())
                    d[p.Name] = p.Value is Newtonsoft.Json.Linq.JObject inner ? inner.ToObject<Dictionary<string, double>>() : (object)p.Value.ToObject<double>();
            }
            return d != null ? ECHLabs.Sim.Mixture.FromSnapshot(d) : null;
        }

        public Dictionary<string, Dictionary<string, object>> SnapshotEquipment()
        {
            var copy = new Dictionary<string, Dictionary<string, object>>();
            foreach (var kv in Equipment) copy[kv.Key] = new Dictionary<string, object>(kv.Value);
            foreach (var kv in Mixtures) if (copy.TryGetValue(kv.Key, out var st)) st["_mix"] = kv.Value.Snapshot();
            return copy;
        }

        public void RestoreEquipment(Dictionary<string, Dictionary<string, object>> snapshot)
        {
            if (snapshot == null) return;
            foreach (var kv in snapshot)
            {
                if (!Equipment.ContainsKey(kv.Key)) continue;
                foreach (var s in kv.Value)
                {
                    if (s.Key == "_mix") { var mix = MixtureFrom(s.Value); if (mix != null) Mixtures[kv.Key] = mix; continue; }
                    Equipment[kv.Key][s.Key] = s.Value is long l ? (double)l : s.Value;
                }
            }
            VariableModels.UpdateAll(this);
        }
    }
}
