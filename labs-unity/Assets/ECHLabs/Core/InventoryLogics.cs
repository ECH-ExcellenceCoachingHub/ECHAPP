// ECH Labs — behaviour of the inventory items, one logic per archetype (pure C#).
// The item's data (Core/Inventory) says which kind it is and how it behaves; the
// physics, chemistry and biology here are school-level but quantitatively right.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using ECHLabs.Sim;

namespace ECHLabs.Core
{
    /// <summary>Something that heats whatever sits on/in it (hot plate, spirit lamp, mantle…).</summary>
    public interface IHeatSource { double HeatW(LabWorld w); }
    /// <summary>Something that holds what sits in it at a temperature (water bath, incubator, oven, ice bath).</summary>
    public interface IBathSource { double BathC(LabWorld w); }

    public static class InventoryLogics
    {
        public static IEquipmentLogic Create(InventoryItem it)
        {
            switch (it.Arch)
            {
                case "vessel": return new InvVesselLogic(it);
                case "tool": return new ToolLogic(it);
                case "support": return new SupportLogic();
                case "heater": return new HeaterLogic(it);
                case "bath": return new BathLogic(it);
                case "sensor": return new SensorLogic(it);
                case "meter": return new MeterLogic(it);
                case "component": return new CircuitPartLogic(it);
                case "device": return new DeviceLogic(it);
                case "wearable": return new WearableLogic();
                case "specimen": return new SpecimenLogic(it);
                case "culture": return new CultureLogic(it);
                case "optics": return new OpticsLogic(it);
                case "balance": return new BalanceLogic((int)it.SimNumber("decimals", 2));
                case "patient": return new PatientLogic(it);
                case "clinical": return new ClinicalLogic(it);
                case "syringe": return new SyringeLogic(it);
                case "medicine": return new MedicineLogic(it);
                case "infusion": return new InfusionLogic(it);
                case "hygiene": return new HygieneLogic(it);
                case "disposal": return new DisposalLogic(it);
                case "store": return new StoreLogic();
                default: return new StaticLogic();
            }
        }

        internal static string F(double v, int decimals) => Math.Round(v, decimals).ToString("F" + Math.Max(0, decimals), CultureInfo.InvariantCulture);
        internal static double Gauss(LabWorld w, double sd) { double u1 = 1 - w.Rng.NextDouble(), u2 = w.Rng.NextDouble(); return sd * Math.Sqrt(-2 * Math.Log(u1)) * Math.Cos(2 * Math.PI * u2); }
        internal static string InitStr(EquipmentSpec s, InventoryItem it, string key, string fallback) => s.InitString(key, null) ?? (s.Init != null && s.Init.TryGetValue(key, out var t) && t != null ? t.ToString() : null) ?? it.DefaultString(key, fallback);
        internal static double InitNum(EquipmentSpec s, InventoryItem it, string key, double fallback)
        {
            if (s.Init != null && s.Init.TryGetValue(key, out var t) && t != null)
            {
                if (t.Type == Newtonsoft.Json.Linq.JTokenType.Float || t.Type == Newtonsoft.Json.Linq.JTokenType.Integer) return (double)t;
                if (double.TryParse(t.ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d)) return d;
            }
            return it.DefaultNumber(key, fallback);
        }
        /// <summary>Is a flame lit anywhere on the bench (Bunsen burner, spirit lamp)?</summary>
        internal static bool FlameLit(LabWorld w)
            => w.Definition.Equipment.Any(e => (e.Type == "bunsen_burner" && w.Bool(e.Id, "lit")) || (Inventory.Get(e.Type)?.SimBool("flame") == true && w.Bool(e.Id, "lit")));
        /// <summary>Light reaching the bench (relative lux): a lamp that is on, or the room.</summary>
        internal static double Lux(LabWorld w, string at = null)
        {
            // Inside a light-proof box (or anything inside something inside it) it is dark.
            for (string on = at, hop = null; on != null && hop != on; hop = on, on = w.Str(on, "placedIn"))
                if (Inventory.Get(w.Spec(on)?.Type ?? "")?.SimBool("dark") == true) return 0.2;
            double lux = 320;
            foreach (var lamp in w.OfType("lamp")) if (w.Bool(lamp.Id, "on")) { double d = w.Num(lamp.Id, "distanceCm", 20); lux += 2.5e6 / Math.Max(d * d, 25); }
            return lux;
        }
    }

    // ─── Containers ──────────────────────────────────────────────────────────

    /// <summary>Glassware and other containers: simulated contents, placement, graduated scales, filters, membranes.</summary>
    public sealed class InvVesselLogic : ContainerLogic
    {
        readonly InventoryItem it;
        public InvVesselLogic(InventoryItem it) { this.it = it; }
        bool Filter => it.SimBool("filter");
        bool Membrane => it.SimBool("membrane");

        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            // Fixed defaults (a wash bottle comes full of water) when the scenario says nothing.
            if (it.Defaults != null) foreach (var kv in it.Defaults) if (spec.Init != null && !spec.Init.ContainsKey(kv.Key)) spec.Init[kv.Key] = kv.Value;
            base.Init(spec, w);
            if (Filter || Membrane) w.Mixtures[Id] = new Mixture();
            w.Set(Id, "swirled", false);
            Materials.Sync(w, Id);
            Publish(w);
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Grab)
            {
                w.Set(Id, "placedIn", i.Into);
                if (i.Into != null) w.Emit("place", Id, $"{w.Label(Id)} placed in/on the {w.Label(i.Into)}.");
                return true;
            }
            if (i.Type == IntentType.Release) { w.Set(Id, "placedIn", null); return true; }
            if (i.Type == IntentType.Rotate)
            {
                w.Set(Id, "swirled", true);
                var mx = w.MixtureOf(Id);
                if (mx != null) { mx.Shaken = true; mx.Equilibrate(); Materials.Sync(w, Id); }
                return true;
            }
            return base.Apply(i, w);
        }
        public override void Tick(double dt, LabWorld w)
        {
            var m = w.MixtureOf(Id);
            if (m == null) return;
            string below = w.Str(Id, "placedIn");
            if (Filter && m.LiquidMl > 0.01)
            {
                // Filtrate runs through into whatever is underneath; solids and precipitates stay on the paper.
                var dst = w.MixtureOf(below);
                double flow = Math.Min(m.LiquidMl, 2.0 * dt);
                var keep = new Dictionary<string, double>();
                foreach (var kv in m.Amount.ToList()) { var s = Chem.Get(kv.Key); if (s != null && (s.Kind == SpeciesKind.Precipitate || s.Kind == SpeciesKind.Solid)) { keep[kv.Key] = kv.Value; m.Amount.Remove(kv.Key); } }
                m.PourInto(dst ?? new Mixture(), flow / m.LiquidMl);
                foreach (var kv in keep) m.Add(kv.Key, kv.Value);
                if (dst == null) w.Emit("spill", Id, "The filtrate ran onto the bench — put a beaker or flask under the funnel.");
                else Materials.Sync(w, below);
                w.Set(Id, "observation", keep.Count > 0 ? "Residue left on the filter paper: " + string.Join(", ", keep.Keys.Select(k => Chem.Get(k)?.Name ?? k)) : "Clear filtrate runs through");
            }
            if (Membrane && m.LiquidMl > 0.01)
            {
                // Visking tubing in a beaker: small molecules (glucose, ions, water) diffuse out; starch and proteins stay in.
                var outside = w.MixtureOf(below);
                if (outside != null && outside.LiquidMl > 1)
                {
                    foreach (var kv in m.Amount.ToList())
                    {
                        var s = Chem.Get(kv.Key);
                        bool small = s != null && (s.Kind == SpeciesKind.Ion || s.Kind == SpeciesKind.Molecule || s.Kind == SpeciesKind.Weak || s.Kind == SpeciesKind.Indicator) && kv.Key != "benedict" && kv.Key != "biuret";
                        if (!small) continue;
                        double inside = m.Conc(kv.Key), outC = outside.Conc(kv.Key);
                        double moved = (inside - outC) * 0.004 * dt * Math.Min(m.LiquidMl, outside.LiquidMl) / 1000;
                        if (moved > 0) { m.Add(kv.Key, -moved); outside.Add(kv.Key, moved); }
                    }
                    // Osmosis: water moves towards the more concentrated side.
                    double osmIn = m.Conc("sucrose") + m.Conc("glucose") + m.Conc("starch") / 100, osmOut = outside.Conc("sucrose") + outside.Conc("glucose");
                    double water = (osmIn - osmOut) * 0.4 * dt;
                    water = Math.Max(-m.WaterMl * 0.01, Math.Min(water, outside.WaterMl * 0.01));
                    m.WaterMl += water; outside.WaterMl -= water;
                    m.Equilibrate(); outside.Equilibrate();
                    Materials.Sync(w, below);
                }
            }
            if (it.SimBool("eureka"))
            {
                // Eureka can: water above the spout overflows into whatever is under it.
                double spout = (it.CapacityMl > 0 ? it.CapacityMl : 600) * 0.8;
                if (m.VolumeMl > spout && m.LiquidMl > 0)
                {
                    double over = m.VolumeMl - spout;
                    var dst = w.MixtureOf(below);
                    m.PourInto(dst ?? new Mixture(), Math.Min(1, over / m.LiquidMl));
                    w.SetExact(Id, "overflowMl", w.Exact(Id, "overflowMl") + over, 1);
                    if (dst != null) Materials.Sync(w, below);
                }
            }
            Publish(w);
        }
        void Publish(LabWorld w)
        {
            var m = w.MixtureOf(Id);
            if (m == null) return;
            if (it.SimString("graduated") != null)
            {
                double res = it.SimNumber("resolution", 0.5);
                double mark = it.SimNumber("mark", 0);
                // Volumetric flasks are read at the mark only: below / at / above.
                w.Set(Id, "reading", mark > 0 ? Math.Round(m.VolumeMl, 2) : Math.Round(Math.Round(m.VolumeMl / res) * res, 2));
                if (mark > 0) w.Set(Id, "observation", Math.Abs(m.VolumeMl - mark) <= mark * 0.0015 ? "Bottom of the meniscus exactly on the mark" : m.VolumeMl < mark ? "Below the mark — add water drop by drop" : "Above the mark — too much water; start again");
            }
        }
    }

    // ─── Tools and supports ──────────────────────────────────────────────────

    /// <summary>Tripod, gauze, clamp, rack, trolley…: things sit on them (heat passes up from a burner below).</summary>
    public sealed class SupportLogic : PlaceableLogic { }

    /// <summary>Hand tools: test papers, flame-test loop, inoculating loop, stirring rod, lens, compass…</summary>
    public sealed class ToolLogic : PlaceableLogic
    {
        readonly InventoryItem it;
        public ToolLogic(InventoryItem it) { this.it = it; }
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "observation", "");
            if (it.Kind == "loop" || it.Kind == "swab") { w.Set(Id, "sterile", it.Kind == "swab"); w.Set(Id, "loaded", null); }
            if (it.Kind == "ph_paper" || it.Kind == "litmus") w.Set(Id, "colour", it.Kind == "litmus" ? it.SimString("from", "red") : "yellow");
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Inspect || i.Type == IntentType.Select)
            {
                string obs = Observe(w);
                if (!string.IsNullOrEmpty(obs)) { w.Set(Id, "observation", obs); w.Emit("observe", Id, obs); }
                return true;
            }
            return base.Apply(i, w);
        }
        string Observe(LabWorld w)
        {
            switch (it.Kind)
            {
                case "compass":
                    {
                        var magnet = w.Definition.Equipment.FirstOrDefault(e => e.Type == "bar_magnet" || e.Type == "horseshoe_magnet");
                        var coil = w.Definition.Equipment.FirstOrDefault(e => e.Type == "coil" && Math.Abs(w.Num(e.Id, "currentA")) > 0.01);
                        if (coil != null) return "The needle swings to line up with the coil's magnetic field (it reverses if the current reverses).";
                        return magnet != null ? "The needle points along the field lines: away from the magnet's N pole, towards its S pole." : "The needle points to magnetic north (the Earth's field).";
                    }
                case "lens":
                    {
                        var on = w.Definition.Equipment.FirstOrDefault(e => w.Str(e.Id, "placedIn") == Id || w.Str(Id, "placedIn") == e.Id);
                        var spec = on != null ? Inventory.Get(on.Type) : null;
                        return spec?.SimString("observe") ?? "Everything looks about 10× bigger.";
                    }
                case "uv":
                    {
                        var lotion = w.Definition.Equipment.FirstOrDefault(e => Inventory.KindOf(e.Type) == "glo" && w.Bool(e.Id, "applied"));
                        if (lotion == null) return "Under the UV torch your hands look normal — put the germ lotion on first.";
                        return HygieneLogic.GlowReport(w.Num(lotion.Id, "residue"), w.Num(lotion.Id, "cleanedS"));
                    }
                case "ruler":
                    return "Line the 0 mark up with one end and read the other end at eye level, to the nearest millimetre.";
                case "blot":
                    return "Press the filter paper on wet crystals to dry them, or fold it into a cone to line a funnel.";
                default:
                    return it.SimString("observe") ?? "";
            }
        }
        protected override void OnPlaced(string into, LabWorld w)
        {
            if (into == null) return;
            var m = w.MixtureOf(into);
            var intoType = w.Spec(into)?.Type;
            switch (it.Kind)
            {
                case "ph_paper":
                    if (m == null || m.LiquidMl < 0.05) { Say(w, "Dip the paper into a liquid (or hold it damp over a gas)."); break; }
                    double ph = Math.Round(m.PHValue);
                    string col = ph <= 2 ? "red" : ph <= 4 ? "orange" : ph <= 6 ? "yellow" : ph <= 7.5 ? "green" : ph <= 10 ? "blue" : "purple";
                    w.Set(Id, "colour", col); w.Set(Id, "reading", ph);
                    Say(w, $"The paper turns {col} — about pH {ph:0}.");
                    break;
                case "litmus":
                    {
                        if (m == null) { Say(w, "Dip the litmus into a liquid, or hold it damp at the mouth of a tube to test a gas."); break; }
                        string from = it.SimString("from", "red");
                        bool ammonia = m.RecentGas.ContainsKey("NH3"), acidGas = m.RecentGas.ContainsKey("SO2") || m.RecentGas.ContainsKey("HCl");
                        bool chlorine = m.RecentGas.ContainsKey("Cl2");
                        string now = chlorine ? "white (bleached — chlorine)" : from == "red" ? (m.PHValue > 8.3 || ammonia ? "blue" : "red") : (m.PHValue < 4.5 || acidGas ? "red" : "blue");
                        w.Set(Id, "colour", now);
                        Say(w, now == from ? $"The {from} litmus stays {from}." : $"The {from} litmus turns {now}" + (ammonia ? " — ammonia gas (alkaline)." : m.PHValue > 8.3 ? " — the solution is alkaline." : m.PHValue < 4.5 ? " — the solution is acidic." : "."));
                        break;
                    }
                case "flame_loop":
                    {
                        Mixture sample = m;
                        if (sample == null && intoType == "solid_jar") { sample = new Mixture(); sample.AddRecipe(w.Str(into, "substance"), 0, 0.2, solidAmount: true); }
                        if (sample == null) { Say(w, "Dip the clean loop into a solution or solid sample first."); break; }
                        w.Set(Id, "sample", into);
                        string flame = sample.FlameColour();
                        w.Set(Id, "colour", flame);
                        Say(w, JsLabFlameLit(w) ? $"In the blue flame the loop gives a {flame} flame." : "Now hold the loop in a blue Bunsen flame (light the burner first).");
                        w.Set(Id, "placedIn", null);
                        break;
                    }
                case "loop":
                case "swab":
                    {
                        if (intoType == "bunsen_burner" || Inventory.Get(intoType)?.SimBool("flame") == true)
                        {
                            if (!w.Bool(into, "lit")) { Say(w, "Light the burner first — then heat the loop until it glows red."); break; }
                            w.Set(Id, "sterile", true); w.Set(Id, "loaded", null); Say(w, "The loop glows red hot — it is now sterile. Let it cool for a few seconds."); break;
                        }
                        var target = w.Logic.TryGetValue(into, out var l) ? l as CultureLogic : null;
                        if (target != null) target.Touch(w, Id, w.Str(Id, "loaded"), w.Bool(Id, "sterile"));
                        else Say(w, "Touch the loop onto a culture or an agar plate.");
                        break;
                    }
                case "stir":
                    if (m != null) { m.Shaken = true; m.Equilibrate(); w.Set(into, "swirled", true); Materials.Sync(w, into); Say(w, $"You stir the {w.Label(into)}."); }
                    break;
            }
        }
        static bool JsLabFlameLit(LabWorld w) => InventoryLogics.FlameLit(w);
        void Say(LabWorld w, string text) { w.Set(Id, "observation", text); w.Emit("observe", Id, text); }
    }

    /// <summary>Dissection specimens, models, organisms: examine them, weigh them, put them under a lens.</summary>
    public sealed class SpecimenLogic : PlaceableLogic
    {
        readonly InventoryItem it;
        public SpecimenLogic(InventoryItem it) { this.it = it; }
        public override void Init(EquipmentSpec spec, LabWorld w) { base.Init(spec, w); w.Set(Id, "examined", false); w.Set(Id, "observation", ""); w.Set(Id, "massG", it.MassG); }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Inspect || i.Type == IntentType.Select)
            {
                w.Set(Id, "examined", true);
                string obs = it.SimString("observe") ?? it.Desc ?? "";
                w.Set(Id, "observation", obs);
                if (i.Type == IntentType.Inspect) w.Emit("observe", Id, obs);
                return true;
            }
            return base.Apply(i, w);
        }
    }

    /// <summary>The store cupboard itself: opening it shows everything the lab stocks.</summary>
    public sealed class StoreLogic : StaticLogic
    {
        public override void Init(EquipmentSpec spec, LabWorld w) { base.Init(spec, w); w.Set(Id, "open", false); w.Set(Id, "taken", 0.0); }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Select || i.Type == IntentType.Inspect || i.Type == IntentType.Toggle) { w.Set(Id, "open", true); w.Emit("store", Id, "open"); return true; }
            return base.Apply(i, w);
        }
    }

    // ─── Heat ────────────────────────────────────────────────────────────────

    /// <summary>Spirit lamp, heating mantle, magnetic stirrer hot plate, immersion heater.</summary>
    public sealed class HeaterLogic : StaticLogic, IHeatSource
    {
        readonly InventoryItem it;
        double fuelUsedG;
        public HeaterLogic(InventoryItem it) { this.it = it; }
        bool Flame => it.SimBool("flame");
        double MaxW => it.SimNumber("maxW", 300);
        static readonly Dictionary<string, double> FuelKJPerG = new Dictionary<string, double> { { "methanol", 22.7 }, { "ethanol", 29.7 }, { "propan1ol", 33.6 }, { "butan1ol", 36.1 }, { "paraffin", 46.0 } };

        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "on", false); w.Set(Id, "lit", false);
            w.Set(Id, "powerW", Flame ? MaxW : InventoryLogics.InitNum(spec, it, "powerW", MaxW / 2));
            w.Set(Id, "energyJ", 0.0); w.Set(Id, "surfaceC", Chem.RoomC);
            w.Set(Id, "in", null);
            if (Flame) { w.Set(Id, "fuel", InventoryLogics.InitStr(spec, it, "fuel", "ethanol")); w.Set(Id, "massG", it.MassG > 0 ? it.MassG : 150); }
            Display(w);
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            switch (i.Type)
            {
                case IntentType.Toggle:
                    bool on = !(w.Bool(Id, "on") || w.Bool(Id, "lit"));
                    w.Set(Id, "on", on); if (Flame) w.Set(Id, "lit", on);
                    Display(w); return true;
                case IntentType.Rotate:
                    if (Flame) { w.Set(Id, "powerW", Math.Round(Math.Min(Math.Max(i.Value ?? MaxW, MaxW * 0.3), MaxW))); return true; } // wick height
                    w.Set(Id, "powerW", Math.Round(Math.Min(Math.Max(i.Value ?? MaxW / 2, 0), MaxW))); Display(w); return true;
                case IntentType.Connect:
                    if (!it.SimBool("immersion")) return base.Apply(i, w);
                    if (w.MixtureOf(i.Into) == null && !(w.Logic.TryGetValue(i.Into ?? "", out var l) && l is DeviceLogic)) { w.Emit("info", Id, "Put the immersion heater into a liquid or a metal block."); return false; }
                    w.Set(Id, "in", i.Into); w.Set(Id, "connected", true); return true;
                case IntentType.Release: w.Set(Id, "in", null); w.Set(Id, "connected", false); return true;
            }
            return base.Apply(i, w);
        }
        public double HeatW(LabWorld w) => (w.Bool(Id, "on") || w.Bool(Id, "lit")) && !it.SimBool("immersion") ? w.Num(Id, "powerW") * it.SimNumber("efficiency", 0.7) : 0;
        public override void Tick(double dt, LabWorld w)
        {
            bool on = w.Bool(Id, "on") || w.Bool(Id, "lit");
            double p = w.Num(Id, "powerW");
            if (on)
            {
                w.SetExact(Id, "energyJ", w.Exact(Id, "energyJ") + p * dt, 1);
                if (Flame)
                {
                    // Burning fuel: power = burn rate × energy content. The lamp gets lighter (weigh it before and after).
                    double kj = FuelKJPerG.TryGetValue(w.Str(Id, "fuel") ?? "ethanol", out var v) ? v : 29.7;
                    fuelUsedG += p * dt / (kj * 1000);
                    w.Set(Id, "massG", Math.Round((it.MassG > 0 ? it.MassG : 150) - fuelUsedG, 3));
                    w.Set(Id, "fuelUsedG", Math.Round(fuelUsedG, 3));
                }
                if (it.SimBool("immersion"))
                {
                    var into = w.Str(Id, "in");
                    var m = w.MixtureOf(into);
                    double q = p * it.SimNumber("efficiency", 0.95) * dt;
                    if (m != null && m.LiquidMl > 1) m.TemperatureC += q / m.HeatCapacityJPerK;
                    else if (into != null && w.Logic.TryGetValue(into, out var l) && l is DeviceLogic d) d.AddHeat(w, q);
                    else w.SetExact(Id, "surfaceC", Math.Min(400, w.Exact(Id, "surfaceC") + p * dt * 0.05), 1); // dry: dangerously hot
                }
                if (it.SimBool("stirs")) foreach (var e in w.Definition.Equipment) if (w.Str(e.Id, "placedIn") == Id) w.Set(e.Id, "swirled", true);
            }
            if (!it.SimBool("immersion"))
            {
                double target = on ? Chem.RoomC + p * (Flame ? 3 : 0.8) : Chem.RoomC;
                { double sc = w.Exact(Id, "surfaceC", Chem.RoomC); w.SetExact(Id, "surfaceC", sc + (target - sc) * Math.Min(1, 0.1 * dt), 1); }
            }
            Display(w);
        }
        void Display(LabWorld w)
        {
            bool on = w.Bool(Id, "on") || w.Bool(Id, "lit");
            w.Set(Id, "display", Flame ? (on ? "Lit" : "Out") : on ? $"{w.Num(Id, "powerW"):0} W" : "OFF");
        }
    }

    /// <summary>Sand bath, ice bath, incubator, drying oven: holds what is in it at a temperature.</summary>
    public sealed class BathLogic : StaticLogic, IBathSource
    {
        readonly InventoryItem it;
        public BathLogic(InventoryItem it) { this.it = it; }
        bool Fixed => it.Sim != null && it.Sim["fixed"] != null;
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            double set = Fixed ? it.SimNumber("fixed", 0) : InventoryLogics.InitNum(spec, it, "setpointC", 37);
            w.Set(Id, "on", Fixed);
            w.Set(Id, "setpointC", set);
            w.Set(Id, "temperatureC", Fixed ? set : Chem.RoomC);
            w.Set(Id, "reading", Math.Round(w.Num(Id, "temperatureC"), 1));
            w.Set(Id, "display", $"{w.Num(Id, "temperatureC"):0.0} °C");
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (Fixed && (i.Type == IntentType.Toggle || i.Type == IntentType.Rotate)) { w.Emit("info", Id, "The ice bath stays at about 0 °C while there is ice in it."); return true; }
            if (i.Type == IntentType.Toggle) { w.Set(Id, "on", !w.Bool(Id, "on")); return true; }
            if (i.Type == IntentType.Rotate) { w.Set(Id, "setpointC", Math.Round(Math.Min(Math.Max(i.Value ?? 37, it.SimNumber("min", 5)), it.SimNumber("max", 100)))); w.Set(Id, "on", true); return true; }
            return base.Apply(i, w);
        }
        public double BathC(LabWorld w) => w.Num(Id, "temperatureC", Chem.RoomC);
        public override void Tick(double dt, LabWorld w)
        {
            double t = w.Exact(Id, "temperatureC", Chem.RoomC);
            double target = w.Bool(Id, "on") ? w.Num(Id, "setpointC") : Chem.RoomC;
            double rate = w.Bool(Id, "on") ? it.SimNumber("rate", 0.5) : 0.02;
            if (Fixed) { target = it.SimNumber("fixed", 0) + 0.4; rate = 1; }
            t += Math.Sign(target - t) * Math.Min(Math.Abs(target - t), rate * dt);
            w.SetExact(Id, "temperatureC", t, 2);
            w.Set(Id, "reading", Math.Round(t, 1));
            w.Set(Id, "display", $"{t:0.0} °C");
        }
    }

    // ─── Sensors and meters ──────────────────────────────────────────────────

    /// <summary>Digital thermometer, conductivity meter, colorimeter, hydrometer, refractometer, gas syringe, calipers, colony counter.</summary>
    public sealed class SensorLogic : StaticLogic
    {
        readonly InventoryItem it;
        double gasBase;
        public SensorLogic(InventoryItem it) { this.it = it; }
        string Kind => it.Kind;
        int Decimals => (int)it.SimNumber("decimals", 1);
        string Unit => it.SimString("unit", "");

        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "connected", false); w.Set(Id, "in", null);
            w.Set(Id, "reading", Kind == "temperature" ? Chem.RoomC : 0.0);
            Display(w);
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Connect || (i.Type == IntentType.Grab && i.Into != null))
            {
                if (i.Into == null) return false;
                if (!Accepts(i.Into, w)) { w.Emit("info", Id, Kind == "length" ? "Close the jaws on a solid object." : Kind == "colonies" ? "Put an agar plate on the colony counter." : "Put the probe into a liquid."); return false; }
                w.Set(Id, "in", i.Into); w.Set(Id, "connected", true);
                if (Kind == "gas") gasBase = w.MixtureOf(i.Into)?.TotalGasMl ?? 0;
                return true;
            }
            if (i.Type == IntentType.Release) { w.Set(Id, "in", null); w.Set(Id, "connected", false); return true; }
            if (i.Type == IntentType.Toggle || i.Type == IntentType.Select) { if (Kind == "gas") gasBase = w.MixtureOf(w.Str(Id, "in"))?.TotalGasMl ?? gasBase; return true; } // zero
            return base.Apply(i, w);
        }
        bool Accepts(string into, LabWorld w)
        {
            if (Kind == "length") return w.Spec(into) != null;
            if (Kind == "colonies") return w.Logic.TryGetValue(into, out var l) && l is CultureLogic;
            if (Kind == "temperature") return w.MixtureOf(into) != null || w.Logic.TryGetValue(into, out var b) && (b is IBathSource || b is DeviceLogic) || w.Spec(into)?.Type == "water_bath";
            return w.MixtureOf(into) != null;
        }
        public override void Tick(double dt, LabWorld w)
        {
            string into = w.Str(Id, "in");
            var m = w.MixtureOf(into);
            double target;
            switch (Kind)
            {
                case "temperature":
                    target = m != null ? m.TemperatureC : into != null ? w.Num(into, "temperatureC", Chem.RoomC) : Chem.RoomC;
                    target = Smooth(w, target, 0.6, dt); break;
                case "conductivity": target = Smooth(w, m != null ? m.ConductivityUScm() : 0, 1.5, dt); break;
                case "absorbance": target = m != null ? m.Absorbance() : 0; break;
                case "density": target = m != null && m.VolumeMl > 0.5 ? m.MassG / (m.VolumeMl + m.DissolvedVolumeMl) : 0; break;
                case "brix":
                    target = m != null && m.MassG > 0.1 ? (m.Get("glucose") * 180 + (m.Get("sucrose") + m.Get("maltose") + m.Get("lactose")) * 342) / m.MassG * 100 : 0; break;
                case "gas": target = m != null ? Math.Min(100, Math.Max(0, m.TotalGasMl - gasBase)) : w.Num(Id, "reading"); break;
                case "length": target = into != null ? LengthMm(w, into) : 0; break;
                case "colonies": target = into != null ? w.Num(into, "colonies") : 0; break;
                default: target = 0; break;
            }
            w.SetExact(Id, "reading", target, Decimals);
            Display(w);
        }
        double Smooth(LabWorld w, double target, double k, double dt) { double r = w.Exact(Id, "reading", target); return r + (target - r) * Math.Min(1, k * dt); }
        void Display(LabWorld w) => w.Set(Id, "display", $"{InventoryLogics.F(w.Num(Id, "reading"), Decimals)} {Unit}".Trim());

        /// <summary>What calipers/micrometers measure on the things in the lab (mm).</summary>
        static double LengthMm(LabWorld w, string id)
        {
            var type = w.Spec(id)?.Type;
            switch (type)
            {
                case "metal_block": return Math.Pow(w.Num(id, "volumeCm3", 20), 1.0 / 3) * 10;
                case "resistance_wire": return w.Num(id, "swg", 0.32);
                case "coverslips": return 0.17;
                case "glass_block": return 20.0;
                case "semicircular_block": return 50.0;
                case "potato_cylinder": return w.Num(id, "lengthMm", 30);
                case "test_tube": return 16.0;
                case "boiling_tube": return 25.0;
                case "slotted_masses": return 47.0;
                case "capillary_tubes": return 1.5;
                default:
                    var it = Inventory.Get(type);
                    return it?.Model?["inspect"] != null ? Math.Round((double)it.Model["inspect"] * 100, 1) : 25.4;
            }
        }
    }

    /// <summary>Multimeter, galvanometer, joulemeter: read the circuit board.</summary>
    public sealed class MeterLogic : StaticLogic
    {
        readonly InventoryItem it;
        public MeterLogic(InventoryItem it) { this.it = it; }
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "connected", false); w.Set(Id, "reading", 0.0);
            w.Set(Id, "mode", InventoryLogics.InitStr(spec, it, "mode", it.Kind == "energy" ? "J" : it.Kind == "microamps" ? "µA" : "V"));
            w.Set(Id, "energyJ", 0.0);
            w.Set(Id, "display", "0");
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Connect) { w.Set(Id, "connected", i.Into != null); return true; }
            if (i.Type == IntentType.Release) { w.Set(Id, "connected", false); return true; }
            if (i.Type == IntentType.Toggle)
            {
                if (it.Kind == "multi") { var modes = new[] { "V", "A", "ohm" }; int k = Array.IndexOf(modes, w.Str(Id, "mode")); w.Set(Id, "mode", modes[(k + 1) % modes.Length]); }
                else w.Set(Id, "energyJ", 0.0); // reset the joulemeter
                return true;
            }
            return base.Apply(i, w);
        }
        public override void Tick(double dt, LabWorld w)
        {
            var board = w.OfType("breadboard").FirstOrDefault();
            bool c = w.Bool(Id, "connected") && board != null;
            double I = c ? w.Num(board.Id, "currentA") : 0, V = c ? w.Num(board.Id, "voltageV") : 0, R = c ? w.Num(board.Id, "totalOhms") : 0;
            double reading; string unit;
            switch (it.Kind)
            {
                case "microamps": reading = Math.Round(Math.Max(-500, Math.Min(500, I * 1e6))); unit = "µA"; break;
                case "energy":
                    if (c) w.Set(Id, "energyJ", w.Num(Id, "energyJ") + I * V * dt);
                    reading = Math.Round(w.Num(Id, "energyJ"), 1); unit = "J"; break;
                default:
                    var mode = w.Str(Id, "mode") ?? "V";
                    if (mode == "A") { reading = Math.Round(I, 3); unit = "A"; }
                    else if (mode == "ohm") { reading = Math.Round(R, 1); unit = "Ω"; }
                    else { reading = Math.Round(V, 2); unit = "V"; }
                    break;
            }
            w.Set(Id, "reading", reading);
            w.Set(Id, "display", $"{reading.ToString("0.###", CultureInfo.InvariantCulture)} {unit}");
        }
    }

    /// <summary>
    /// Circuit components from the inventory (thermistor, LDR, diode, fuse, motor, buzzer, wire, capacitor,
    /// push switch, solar/lemon cell, coil): the circuit board treats them as resistances, sources or breaks.
    /// </summary>
    public sealed class CircuitPartLogic : StaticLogic
    {
        readonly InventoryItem it;
        public CircuitPartLogic(InventoryItem it) { this.it = it; }
        public string Kind => it.Kind;
        public bool IsSource => Kind == "cell" || Kind == "solar";

        static readonly Dictionary<string, double> Resistivity = new Dictionary<string, double> { { "constantan", 4.9e-7 }, { "nichrome", 1.1e-6 }, { "copper", 1.7e-8 } };

        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "connected", false); w.Set(Id, "currentA", 0.0); w.Set(Id, "voltageV", 0.0);
            w.Set(Id, "on", Kind != "switch"); w.Set(Id, "blown", false); w.Set(Id, "spinning", false); w.Set(Id, "sounding", false);
            w.Set(Id, "in", null);
            switch (Kind)
            {
                case "wire": w.Set(Id, "lengthCm", 50.0); w.Set(Id, "material", InventoryLogics.InitStr(spec, it, "material", "constantan")); w.Set(Id, "swg", InventoryLogics.InitNum(spec, it, "swg", 0.32)); break;
                case "thermistor": w.Set(Id, "r25", InventoryLogics.InitNum(spec, it, "r25", 4700)); break;
                case "cell": w.Set(Id, "emfV", InventoryLogics.InitNum(spec, it, "emf", 0.9)); break;
                case "fuse": w.Set(Id, "ratingA", InventoryLogics.InitNum(spec, it, "ratingA", 1)); break;
                case "diode": w.Set(Id, "direction", InventoryLogics.InitStr(spec, it, "direction", "forward")); break;
                case "capacitor": w.Set(Id, "uf", InventoryLogics.InitNum(spec, it, "uf", 1000)); w.Set(Id, "chargeV", 0.0); break;
                case "coil": w.Set(Id, "turns", InventoryLogics.InitNum(spec, it, "turns", 100)); w.Set(Id, "core", InventoryLogics.InitStr(spec, it, "core", "air")); break;
            }
            w.Set(Id, "ohms", Math.Round(Ohms(w), 3));
            w.Set(Id, "display", "");
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            switch (i.Type)
            {
                case IntentType.Connect:
                    if (Kind == "thermistor" && i.Into != null && w.Spec(i.Into)?.Type != "breadboard") { w.Set(Id, "in", i.Into); return true; } // dip it into a beaker
                    w.Set(Id, "connected", i.Into != null); w.Set(Id, "to", i.Into); w.Set(Id, "join", ComponentLogic.Join(i)); return true;
                case IntentType.Release: w.Set(Id, "connected", false); w.Set(Id, "in", null); w.Set(Id, "to", null); return true;
                case IntentType.Toggle:
                    if (Kind == "switch") { w.Set(Id, "on", !w.Bool(Id, "on")); return true; }
                    if (Kind == "fuse" && w.Bool(Id, "blown")) { w.Set(Id, "blown", false); w.Emit("info", Id, "New fuse wire fitted."); return true; }
                    return base.Apply(i, w);
                case IntentType.Rotate:
                    if (Kind == "wire") { w.Set(Id, "lengthCm", Math.Round(Math.Min(Math.Max(i.Value ?? 50, 5), 100), 1)); w.Set(Id, "ohms", Math.Round(Ohms(w), 3)); return true; }
                    return base.Apply(i, w);
            }
            return base.Apply(i, w);
        }
        public double Emf(LabWorld w) => Kind == "cell" ? w.Num(Id, "emfV", 0.9) : Kind == "solar" ? Math.Min(2.0, 0.45 * Math.Log10(1 + InventoryLogics.Lux(w, Id) / 50)) : 0;
        public bool Blocks(LabWorld w) => (Kind == "switch" && !w.Bool(Id, "on")) || (Kind == "diode" && w.Str(Id, "direction") == "reverse") || (Kind == "fuse" && w.Bool(Id, "blown")) || Kind == "capacitor";
        public double ForwardV => Kind == "diode" ? 0.7 : 0;
        public double Ohms(LabWorld w)
        {
            switch (Kind)
            {
                case "wire":
                    {
                        double rho = Resistivity.TryGetValue(w.Str(Id, "material") ?? "constantan", out var r) ? r : 4.9e-7;
                        double d = w.Num(Id, "swg", 0.32) / 1000, area = Math.PI * d * d / 4;
                        return Math.Max(0.01, rho * w.Num(Id, "lengthCm", 50) / 100 / area);
                    }
                case "thermistor":
                    {
                        string into = w.Str(Id, "in");
                        var m = w.MixtureOf(into);
                        double t = m != null ? m.TemperatureC : into != null ? w.Num(into, "temperatureC", Chem.RoomC) : Chem.RoomC;
                        return w.Num(Id, "r25", 4700) * Math.Exp(3950 * (1 / (t + 273.15) - 1 / 298.15));
                    }
                case "ldr": return 100 + 1e6 / (1 + InventoryLogics.Lux(w, Id) / 2);
                case "diode": return 2;
                case "fuse": return 0.05;
                case "motor": return 6;
                case "buzzer": return 40;
                case "coil": return 0.02 * w.Num(Id, "turns", 100);
                case "cell": return 400; // lemon cells have a large internal resistance
                case "solar": return 30;
                case "switch": return 0.01;
                default: return 1;
            }
        }
        /// <summary>Called by the circuit board with this part's current and voltage.</summary>
        public void Publish(LabWorld w, double i, double v)
        {
            w.Set(Id, "currentA", Math.Round(i, 4)); w.Set(Id, "voltageV", Math.Round(v, 3)); w.Set(Id, "ohms", Math.Round(Ohms(w), 3));
            switch (Kind)
            {
                case "fuse":
                    if (i > w.Num(Id, "ratingA", 1) && !w.Bool(Id, "blown")) { w.Set(Id, "blown", true); w.Emit("observe", Id, "The fuse wire melted — the current was too large. The circuit is broken."); }
                    break;
                case "motor": w.Set(Id, "spinning", i > 0.05); w.Set(Id, "display", i > 0.05 ? $"{Math.Round(i * 2400)} rpm" : "stopped"); break;
                case "buzzer": w.Set(Id, "sounding", i > 0.005); break;
                case "diode": w.Set(Id, "lit", false); break;
                case "coil": w.Set(Id, "display", $"B ≈ {CoilFieldMt(w, i, 0):0.00} mT"); break;
            }
            if (Kind == "thermistor" || Kind == "ldr" || Kind == "wire") w.Set(Id, "display", $"{Ohms(w):0.0} Ω");
        }
        public override void Tick(double dt, LabWorld w)
        {
            if (Kind == "capacitor")
            {
                // Charges through the board's resistance when connected to a supply; shows the RC curve.
                var board = w.OfType("breadboard").FirstOrDefault();
                double supply = board != null && w.Bool(Id, "connected") ? w.Num(board.Id, "supplyV") : 0;
                double r = Math.Max(board != null ? w.Num(board.Id, "seriesOhms", 1000) : 1000, 10);
                double tau = r * w.Num(Id, "uf", 1000) * 1e-6;
                double vc = w.Num(Id, "chargeV");
                vc += (supply - vc) * (1 - Math.Exp(-dt / Math.Max(tau, 1e-3)));
                w.Set(Id, "chargeV", Math.Round(vc, 3)); w.Set(Id, "voltageV", Math.Round(vc, 3));
                w.Set(Id, "display", $"{vc:0.00} V");
            }
            if (!w.Bool(Id, "connected")) { w.Set(Id, "currentA", 0.0); w.Set(Id, "voltageV", Kind == "capacitor" ? w.Num(Id, "chargeV") : 0.0); w.Set(Id, "spinning", false); w.Set(Id, "sounding", false); }
            if (Kind == "thermistor" || Kind == "ldr" || Kind == "wire") w.Set(Id, "ohms", Math.Round(Ohms(w), 2));
        }
        /// <summary>Field of a flat coil of radius 3 cm at distance x (cm) on its axis, in mT.</summary>
        public double CoilFieldMt(LabWorld w, double i, double xCm)
        {
            double n = w.Num(Id, "turns", 100), R = 0.03, x = xCm / 100;
            double b = 4e-7 * Math.PI * n * Math.Abs(i) / (2 * R) * Math.Pow(R * R / (R * R + x * x), 1.5);
            if (w.Str(Id, "core") == "iron") b *= 40;
            return b * 1000;
        }
    }

    // ─── Optics ──────────────────────────────────────────────────────────────

    /// <summary>Glass blocks, prisms, mirrors, lenses, gratings, polarisers, filters. Rotate sets the angle (or object distance / order).</summary>
    public sealed class OpticsLogic : StaticLogic
    {
        readonly InventoryItem it;
        public OpticsLogic(InventoryItem it) { this.it = it; }
        const double Deg = Math.PI / 180;
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "angleDeg", it.Range != null ? it.RangeNumber("default", 30) : 30.0);
            foreach (var k in new[] { "material", "focalLengthCm", "apexDeg", "linesPerMm", "colour" })
            {
                var d = it.Default(k);
                if (d == null && (spec.Init == null || !spec.Init.ContainsKey(k))) continue;
                if (k == "colour") w.Set(Id, k, InventoryLogics.InitStr(spec, it, k, "red")); else w.Set(Id, k, InventoryLogics.InitNum(spec, it, k, 0));
            }
            Update(w);
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Rotate)
            {
                double min = it.Range != null ? it.RangeNumber("min", 0) : 0, max = it.Range != null ? it.RangeNumber("max", 89) : 89;
                w.Set(Id, "angleDeg", Math.Round(Math.Min(Math.Max(i.Value ?? 30, min), max), 1));
                Update(w);
                return true;
            }
            if (i.Type == IntentType.Inspect) { Update(w); w.Emit("observe", Id, w.Str(Id, "observation")); return true; }
            return base.Apply(i, w);
        }
        public override void Tick(double dt, LabWorld w) => Update(w);
        void Update(LabWorld w)
        {
            double a = w.Num(Id, "angleDeg", 30), n = w.Num(Id, "material", 1.5);
            if (n < 1) n = 1.5;
            double r = double.NaN, r2 = double.NaN; string obs;
            switch (it.Kind)
            {
                case "block":
                    r = Math.Asin(Math.Sin(a * Deg) / n) / Deg;
                    obs = $"The ray bends towards the normal entering the block (i = {a:0}°, r = {r:0.0}°) and away from it leaving; it comes out parallel to the incident ray.";
                    r2 = Math.Sin(a * Deg) / Math.Max(Math.Sin(r * Deg), 1e-9);
                    break;
                case "semicircle":
                    {
                        double c = Math.Asin(1 / n) / Deg;
                        r2 = c;
                        if (a > c + 1e-6) { r = a; obs = $"Total internal reflection! The angle inside the glass ({a:0}°) is bigger than the critical angle ({c:0.0}°)."; }
                        else { r = Math.Asin(Math.Min(1, n * Math.Sin(a * Deg))) / Deg; obs = Math.Abs(a - c) < 0.6 ? $"At the critical angle ({c:0.0}°) the refracted ray runs along the flat face." : $"The ray leaves the flat face bent away from the normal at {r:0.0}° (a weak reflection too)."; }
                        break;
                    }
                case "prism":
                    {
                        double A = w.Num(Id, "apexDeg", 60);
                        double r1 = Math.Asin(Math.Sin(a * Deg) / n) / Deg, rr2 = A - r1;
                        double s = n * Math.Sin(rr2 * Deg);
                        if (s >= 1) { obs = "The ray is totally internally reflected inside the prism."; r = double.NaN; }
                        else { double e = Math.Asin(s) / Deg; r = a + e - A; obs = $"Deviation {r:0.0}°. White light spreads into a spectrum: red bends least, violet most."; }
                        r2 = 2 * Math.Asin(n * Math.Sin(A / 2 * Deg)) / Deg - A; // minimum deviation
                        break;
                    }
                case "mirror": r = a; obs = $"Angle of reflection = angle of incidence = {a:0}°."; break;
                case "concave_mirror":
                case "diverging_lens":
                    {
                        double f = w.Num(Id, "focalLengthCm", 15), u = a;
                        if (it.Kind == "diverging_lens") { r = -1 / (1 / f + 1 / u); r2 = Math.Abs(r) / u; obs = $"Virtual, upright, diminished image {Math.Abs(r):0.0} cm from the lens on the same side as the object."; }
                        else if (Math.Abs(u - f) < 0.3) { r = double.PositiveInfinity; obs = "Object at the focal point: the reflected rays are parallel (no image)."; }
                        else { r = 1 / (1 / f - 1 / u); r2 = Math.Abs(r / u); obs = u > f ? $"Real, inverted image {r:0.0} cm in front of the mirror (magnification {r2:0.00})." : $"Virtual, upright, magnified image behind the mirror (magnification {r2:0.00})."; }
                        break;
                    }
                case "grating":
                    {
                        var laser = w.OfType("laser").FirstOrDefault();
                        double lambda = laser != null ? w.Num(laser.Id, "wavelength", 650) : 650;
                        double d = 1e-3 / Math.Max(w.Num(Id, "linesPerMm", 300), 1);
                        int order = (int)Math.Round(a);
                        double s = order * lambda * 1e-9 / d;
                        if (s > 1) { obs = $"There is no order {order} for this grating."; }
                        else { r = Math.Asin(s) / Deg; obs = $"Order {order} bright spot at {r:0.0}° (d sin θ = nλ, λ = {lambda:0} nm)."; }
                        r2 = lambda;
                        break;
                    }
                case "polariser":
                    r = Math.Pow(Math.Cos(a * Deg), 2) * 100;
                    obs = $"Light through two polarisers at {a:0}° to each other: {r:0}% gets through (I = I₀cos²θ).";
                    break;
                case "filter":
                    {
                        string c = w.Str(Id, "colour") ?? "red";
                        obs = $"White light through the {c} filter looks {c}: the filter absorbs the other colours."; r = 0; break;
                    }
                default: obs = ""; break;
            }
            w.Set(Id, "reading", double.IsNaN(r) || double.IsInfinity(r) ? 0.0 : Math.Round(r, 1));
            w.Set(Id, "reading2", double.IsNaN(r2) || double.IsInfinity(r2) ? 0.0 : Math.Round(r2, 2));
            w.Set(Id, "observation", obs);
            w.Set(Id, "display", double.IsNaN(r) ? "—" : it.Kind == "polariser" ? $"{r:0}%" : it.Kind == "concave_mirror" || it.Kind == "diverging_lens" ? $"v = {r:0.0} cm" : $"{r:0.0}°");
        }
    }

    // ─── Cultures ────────────────────────────────────────────────────────────

    /// <summary>Agar plates, broth cultures and germination dishes: they grow with time at their temperature.</summary>
    public sealed class CultureLogic : PlaceableLogic
    {
        readonly InventoryItem it;
        double inoculum, contaminants, germinated;
        public CultureLogic(InventoryItem it) { this.it = it; }
        string Kind => it.Kind;

        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "hours", 0.0); w.Set(Id, "colonies", 0.0); w.Set(Id, "zoneMm", 0.0); w.Set(Id, "growth", 0.0);
            w.Set(Id, "sterile", Kind != "broth"); w.Set(Id, "inoculated", Kind == "broth");
            w.Set(Id, "observation", Kind == "plate" ? "Clear, sterile agar." : Kind == "broth" ? "Cloudy broth culture." : "Seeds on damp cotton wool.");
            foreach (var k in new[] { "antibiotic", "organism", "seed", "water" }) if (it.Default(k) != null) w.Set(Id, k, InventoryLogics.InitStr(spec, it, k, ""));
            if (Kind == "germination") w.Set(Id, "count", InventoryLogics.InitNum(spec, it, "count", 20));
            if (Kind == "broth") w.Set(Id, "growth", 1.0);
        }

        /// <summary>A loop or swab touches this culture: picks bacteria up from a broth, or streaks them onto a plate.</summary>
        public void Touch(LabWorld w, string toolId, string loaded, bool sterile)
        {
            if (Kind == "broth")
            {
                if (!sterile) w.Emit("observe", toolId, "Careful — the loop was not flamed first, so it may carry other microbes.");
                w.Set(toolId, "loaded", w.Str(Id, "organism") ?? "ecoli");
                // "sterile" = carries no stray microbes. A flamed loop dipped in the culture carries only that culture,
                // so it stays clean for the streak (it used to be marked dirty here, contaminating every plate).
                w.Emit("observe", toolId, "The loop picked up a drop of the culture.");
                return;
            }
            if (Kind != "plate") return;
            if (loaded == null) { w.Emit("observe", toolId, sterile ? "Nothing on the loop yet — dip it into a culture first." : "The unsterile loop touched the agar."); if (!sterile) contaminants += 3 + w.Rng.Next(6); return; }
            w.Set(Id, "organism", loaded);
            w.Set(Id, "inoculated", true);
            w.Set(Id, "sterile", false);
            inoculum += 60 + w.Rng.Next(80);
            if (!sterile) contaminants += 2 + w.Rng.Next(5);
            w.Set(toolId, "loaded", null);
            w.Set(toolId, "sterile", false); // used: flame it again before it touches anything else
            w.Emit("observe", Id, "Streaked onto the agar. Flame the loop again before you put it down. Tape the lid (don't seal it all round), label it and incubate it upside-down at 25 °C.");
        }

        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Pour && Kind == "broth" && i.Into != null && w.Logic.TryGetValue(i.Into, out var l) && l is CultureLogic plate) { plate.Touch(w, Id, w.Str(Id, "organism") ?? "ecoli", true); return true; }
            if (i.Type == IntentType.Pour && Kind == "germination" && i.Into == null) { w.Set(Id, "water", "damp"); return true; }
            if (i.Type == IntentType.Inspect) { w.Emit("observe", Id, w.Str(Id, "observation")); return true; }
            return base.Apply(i, w);
        }

        double Temperature(LabWorld w)
        {
            string on = w.Str(Id, "placedIn");
            if (on != null && w.Logic.TryGetValue(on, out var l) && l is IBathSource b) return b.BathC(w);
            if (on != null && w.Spec(on)?.Type == "water_bath") return w.Num(on, "temperatureC", Chem.RoomC);
            return Chem.RoomC + 2;
        }

        public override void Tick(double dt, LabWorld w)
        {
            double t = Temperature(w);
            double hours = w.Exact(Id, "hours") + dt * Inventory.MinutesPerSecond * 0.2; // 1 s ≈ 12 culture-minutes
            w.SetExact(Id, "hours", hours, 2);
            w.Set(Id, "clock", $"Incubated {Math.Floor(hours):0} h {Math.Floor(hours % 1 * 60):00} min (fast: 1 s = 12 min)");
            // Autoclaved (121 °C) or hot oven: everything dies.
            if (t > 100) { inoculum = 0; contaminants = 0; w.Set(Id, "sterile", true); w.Set(Id, "colonies", 0.0); w.Set(Id, "observation", "Sterilised."); return; }
            if (Kind == "germination") { Germinate(w, t, dt); return; }
            string org = w.Str(Id, "organism") ?? "ecoli";
            double opt = org == "yeast" ? 30 : org == "mluteus" ? 30 : 37;
            double rate = t < 5 || t > 47 ? 0 : Math.Exp(-Math.Pow((t - opt) / 9, 2));
            double g = w.Exact(Id, "growth");
            if (Kind == "broth") { w.SetExact(Id, "growth", Math.Min(1, g + rate * 0.02 * dt), 3); return; }
            if (!w.Bool(Id, "inoculated") && contaminants <= 0) return;
            g = Math.Min(1, g + rate * 0.012 * dt * (1 - g) + (g < 0.01 ? rate * 0.003 * dt : 0));
            w.SetExact(Id, "growth", g, 3);
            double visible = Math.Max(0, (g - 0.15) / 0.85);
            double colonies = Math.Round((inoculum + contaminants) * visible);
            w.Set(Id, "colonies", colonies);
            string ab = w.Str(Id, "antibiotic") ?? "none";
            double zone = ZoneMm(ab, org) * Math.Min(1, visible * 1.5);
            w.Set(Id, "zoneMm", Math.Round(zone, 1));
            string obs = visible <= 0 ? (hours < 2 ? "No growth yet — incubate it." : "Too cold for growth.")
                : $"{colonies:0} colonies" + (contaminants > 0 && visible > 0.3 ? " (some look different — contamination)" : "")
                + (zone > 0.5 ? $"; clear zone {zone:0} mm across around the {ab} disc" : ab != "none" && visible > 0.5 ? $"; no clear zone — resistant to {ab}" : "");
            w.Set(Id, "observation", obs);
        }

        static double ZoneMm(string antibiotic, string organism)
        {
            bool gramNeg = organism == "ecoli";
            switch (antibiotic)
            {
                case "penicillin": return gramNeg ? 0 : 24;
                case "streptomycin": return gramNeg ? 17 : 19;
                case "tetracycline": return gramNeg ? 20 : 23;
                case "garlic": return gramNeg ? 9 : 13;
                case "antiseptic": return 15;
                case "yeast": return 0;
                default: return 0;
            }
        }

        void Germinate(LabWorld w, double t, double dt)
        {
            string water = w.Str(Id, "water") ?? "damp";
            string seed = w.Str(Id, "seed") ?? "cress";
            int count = (int)w.Num(Id, "count", 20);
            double hours = w.Num(Id, "hours");
            double needH = seed == "cress" ? 18 : seed == "bean" ? 36 : seed == "maize" ? 48 : 40;
            double finalFrac = water == "dry" ? 0 : water == "flooded" ? 0.1 : t < 5 ? 0 : t > 40 ? 0.05 : 0.9 * Math.Exp(-Math.Pow((t - 25) / 12, 2)) + 0.05;
            double speed = Math.Max(0.15, Math.Exp(-Math.Pow((t - 25) / 10, 2)));
            // Salt water: osmosis makes it hard for seeds to take up water — fewer and slower (cress ~50% at 0.1 M).
            double salt = water == "salt_low" ? 0.05 : water == "salt_mid" ? 0.1 : water == "salt_high" ? 0.2 : 0;
            if (salt > 0) { finalFrac *= Math.Exp(-Math.Pow(salt / 0.12, 2)); speed *= Math.Exp(-salt / 0.15); }
            double progress = Math.Max(0, (hours * speed - needH * 0.5) / needH);
            germinated = Math.Round(count * finalFrac * Math.Min(1, progress));
            w.Set(Id, "colonies", germinated);
            w.Set(Id, "growth", Math.Round(Math.Min(1, progress) * finalFrac, 3));
            w.Set(Id, "observation", germinated > 0 ? $"{germinated:0} of {count} seeds have germinated (white roots showing)." : water == "dry" ? "Nothing happens without water." : salt >= 0.2 && hours > needH * 2 ? "No seeds have germinated — the salt water stops them taking up water." : "No seeds have germinated yet.");
        }
    }
}
