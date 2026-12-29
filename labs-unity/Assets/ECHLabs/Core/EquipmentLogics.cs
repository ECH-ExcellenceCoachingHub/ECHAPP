// ECH Labs — behaviour of each equipment type (pure C#).
// State keys match backend/src/services/labs/catalog.json "state".
using System;
using System.Collections.Generic;
using System.Linq;
using ECHLabs.Sim;

namespace ECHLabs.Core
{
    public static class EquipmentLogics
    {
        public static IEquipmentLogic Create(string type)
        {
            switch (type)
            {
                case "goggles": case "labcoat": case "gloves": return new WearableLogic();
                case "reagent_bottle": case "beaker": case "pipette": return new ContainerLogic();
                case "test_tube": case "measuring_cylinder": case "evaporating_dish": return new VesselLogic();
                case "solid_jar": return new SolidJarLogic();
                case "dropper_bottle": return new DropperBottleLogic();
                case "hot_plate": return new HotPlateLogic();
                case "water_bath": return new WaterBathLogic();
                case "thermometer": return new ProbeLogic(false);
                case "ph_meter": return new ProbeLogic(true);
                case "balance": return new BalanceLogic();
                case "metal_block": return new BlockLogic();
                case "potato_cylinder": return new PotatoLogic();
                case "pondweed": return new PondweedLogic();
                case "splint": return new SplintLogic();
                case "delivery_tube": return new DeliveryTubeLogic();
                case "lamp": return new LampLogic();
                case "battery": case "switch": case "variable_resistor": case "bulb": case "led": return new ComponentLogic();
                case "spring": return new SpringLogic();
                case "ramp": return new RampLogic();
                case "light_gate": return new LightGateLogic();
                case "convex_lens": return new LensLogic();
                case "screen": return new ScreenLogic();
                case "burette": return new BuretteLogic();
                case "conical_flask": return new FlaskLogic();
                case "indicator": case "stain": return new DropperLogic();
                case "funnel": return new FunnelLogic();
                case "power_supply": return new PowerSupplyLogic();
                case "resistor": case "ammeter": case "voltmeter": case "patch_cable": return new ConnectableLogic();
                case "breadboard": return new CircuitBoardLogic();
                case "pendulum": return new PendulumLogic();
                case "stopwatch": return new StopwatchLogic();
                case "microscope": return new MicroscopeLogic();
                case "slide": return new SlideLogic();
                case "bunsen_burner": return new BunsenLogic();
                case "workstation": case "firewall": return new TerminalLogic();
                default: return Inventory.TryGet(type, out var it) && it.Arch != null ? InventoryLogics.Create(it) : new StaticLogic(); // inventory archetypes; retort stand, tile, rule…
            }
        }
    }

    public class StaticLogic : IEquipmentLogic
    {
        /// <summary>The equipment id (readable inside the core assembly, e.g. by device hooks).</summary>
        protected internal string Id;
        public virtual void Init(EquipmentSpec spec, LabWorld w) { Id = spec.Id; }
        public virtual bool Apply(Intent i, LabWorld w)
        {
            switch (i.Type)
            {
                case IntentType.Grab:
                    w.Set(Id, "held", true);
                    // Anything can be shut in a light-proof box (meters, LDRs, solar cells…).
                    if (i.Into != null && Inventory.Get(w.Spec(i.Into)?.Type ?? "")?.SimBool("dark") == true) w.Set(Id, "placedIn", i.Into);
                    else if (i.Into == null && w.Str(Id, "placedIn") != null && Inventory.Get(w.Spec(w.Str(Id, "placedIn"))?.Type ?? "")?.SimBool("dark") == true) w.Set(Id, "placedIn", null);
                    return true;
                case IntentType.Release: w.Set(Id, "held", false); return true;
                case IntentType.Toggle: w.Set(Id, "on", !w.Bool(Id, "on")); return true;
                case IntentType.Connect: w.Set(Id, "connected", true); return true;
                default: return i.Type == IntentType.Select || i.Type == IntentType.Inspect;
            }
        }
        public virtual void Tick(double dt, LabWorld w) { }
    }

    /// <summary>Goggles, lab coat, gloves: Grab = put on, Release = take off.</summary>
    public sealed class WearableLogic : StaticLogic
    {
        public override void Init(EquipmentSpec spec, LabWorld w) { base.Init(spec, w); w.Set(Id, "worn", false); }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Grab) { w.Set(Id, "worn", true); return true; }
            if (i.Type == IntentType.Release) { w.Set(Id, "worn", false); return true; }
            return base.Apply(i, w);
        }
    }

    /// <summary>Reagent bottle / beaker / pipette (and vessels): real contents (Sim.Mixture); pours into a receiver.</summary>
    public class ContainerLogic : StaticLogic, ILiquidReceiver
    {
        public const double DefaultPourMl = 10;
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            double v = Materials.StartVolume(spec);
            if (Materials.StartsEmpty(spec)) { w.Set(Id, "solution", null); w.Set(Id, "conc", 0.0); }
            w.Set(Id, "poured", false);
            w.Set(Id, "filled", v > 0);
            w.Set(Id, "placedIn", null);
            Materials.InitMixture(spec, w, v);
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Grab)
            {
                // Put in / on something, or (no receiver) lifted off it back onto the bench.
                if (i.Into == null && w.Str(Id, "placedIn") == null) return base.Apply(i, w);
                w.Set(Id, "placedIn", i.Into);
                if (i.Into != null) w.Emit("place", Id, $"{w.Label(Id)} placed in/on the {w.Label(i.Into)}.");
                return true;
            }
            if (i.Type == IntentType.Rotate) { var mx = w.MixtureOf(Id); if (mx != null) { mx.Shaken = true; mx.Equilibrate(); Materials.Sync(w, Id); } w.Set(Id, "swirled", true); return true; }
            if (i.Type != IntentType.Pour) return base.Apply(i, w);
            var m = w.MixtureOf(Id);
            double available = m != null ? m.LiquidMl : w.Num(Id, "volumeMl");
            if (available <= 1e-6) { w.Emit("empty", Id, "This container is empty."); return false; }
            // Receivers that know how much they want (e.g. a burette being filled) are given it.
            double amount = Math.Min(available, i.Value ?? Wanted(i.Into, w));
            bool ok = w.Transfer(i.Into, w.Str(Id, "solution"), w.Num(Id, "conc"), amount, Id);
            w.Set(Id, "poured", true);
            Materials.Sync(w, Id);
            return ok;
        }
        static double Wanted(string into, LabWorld w)
        {
            if (into != null && w.Logic.TryGetValue(into, out var l) && l is BuretteLogic b) return b.WantedMl(w);
            var type = into != null ? w.Spec(into)?.Type : null;
            return type == "test_tube" ? 5 : type == "evaporating_dish" ? 20 : DefaultPourMl;
        }

        public void Receive(LabWorld w, string solution, double conc, double volumeMl)
        {
            // The liquid itself already arrived through LabWorld.Transfer (mixtures); keep legacy keys.
            if (w.Str(Id, "solution") == null) w.Set(Id, "conc", conc);
            w.NoteContents(Id, solution);
            w.Set(Id, "filled", true);
            Materials.Sync(w, Id);
        }
    }

    /// <summary>
    /// 50 mL burette. Graduations read from the top (0.00) to the bottom (50.00):
    /// reading = capacity − volume. The first pour into an empty, un-rinsed burette is a rinse.
    /// Rotate sets the tap opening 0…1 (quadratic: fine drop-wise control near closed).
    /// </summary>
    public sealed class BuretteLogic : StaticLogic, ILiquidReceiver
    {
        public const double Capacity = 50;
        public const double RinseMl = 5;
        public const double MaxFlowMlPerS = 2.5;
        double fillTarget;

        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "volumeMl", 0.0);
            w.Set(Id, "dispensedMl", 0.0);
            w.Set(Id, "filled", false);
            w.Set(Id, "rinsed", false);
            w.Set(Id, "tapOpen", 0.0);
            w.Set(Id, "reading", Capacity);
            w.Mixtures[Id] = new ECHLabs.Sim.Mixture();
            // Students fill "to just above zero, then run down": the start reading is never exactly 0.00.
            fillTarget = Capacity - Math.Round((0.1 + w.Rng.NextDouble() * 0.8) * 20) / 20; // 0.10…0.90 in 0.05 steps
        }

        public double WantedMl(LabWorld w)
            => !w.Bool(Id, "rinsed") && w.Num(Id, "volumeMl") <= 0 ? RinseMl : Math.Max(fillTarget - w.Num(Id, "volumeMl"), 0.5);

        public void Receive(LabWorld w, string solution, double conc, double volumeMl)
        {
            if (!w.Bool(Id, "rinsed") && w.Num(Id, "volumeMl") <= 0)
            {
                w.Set(Id, "rinsed", true); // rinse portion drained to waste
                w.Emit("rinse", Id, "Burette rinsed with " + solution + ".");
                Rebuild(w);
                return;
            }
            double v = Math.Min(w.Num(Id, "volumeMl") + volumeMl, Capacity);
            if (w.Num(Id, "volumeMl") + volumeMl > Capacity + 0.01) w.Emit("overflow", Id, "The burette overflowed.");
            w.Set(Id, "solution", solution);
            w.Set(Id, "conc", conc);
            w.Set(Id, "volumeMl", v);
            w.Set(Id, "filled", v >= 45);
            w.Set(Id, "reading", Capacity - v);
            Rebuild(w);
        }

        /// <summary>The burette only ever holds one titrant: its contents follow its own volume.</summary>
        void Rebuild(LabWorld w)
        {
            var m = new ECHLabs.Sim.Mixture();
            double v = w.Num(Id, "volumeMl");
            if (v > 0) m.AddRecipe(w.Str(Id, "solution") ?? "water", w.Num(Id, "conc", 0.1), v);
            w.Mixtures[Id] = m;
        }

        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Rotate)
            {
                double open = i.Value.HasValue ? Math.Min(Math.Max(i.Value.Value, 0), 1) : (w.Num(Id, "tapOpen") > 0 ? 0 : 0.3);
                w.Set(Id, "tapOpen", open);
                return true;
            }
            return base.Apply(i, w);
        }

        public override void Tick(double dt, LabWorld w)
        {
            double open = w.Num(Id, "tapOpen");
            double v = w.Num(Id, "volumeMl");
            if (open <= 0 || v <= 0) return;
            double flow = Math.Min(MaxFlowMlPerS * open * open * dt, v);
            v -= flow;
            w.Set(Id, "volumeMl", v);
            w.Set(Id, "reading", Capacity - v);
            w.Set(Id, "dispensedMl", w.Num(Id, "dispensedMl") + flow);
            var receiver = w.Definition.Equipment.FirstOrDefault(e => w.Bool(e.Id, "underBurette"));
            w.Transfer(receiver?.Id, w.Str(Id, "solution"), w.Num(Id, "conc"), flow, Id);
            Rebuild(w);
            if (v <= 0) { w.Set(Id, "tapOpen", 0.0); w.Emit("empty", Id, "The burette is empty."); }
        }
    }

    /// <summary>Conical flask holding the analyte; tracks base added from the burette.</summary>
    public sealed class FlaskLogic : StaticLogic, ILiquidReceiver
    {
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "volumeMl", Materials.StartVolume(spec));
            w.Set(Id, "baseAddedMl", 0.0);
            w.Set(Id, "hasIndicator", false);
            w.Set(Id, "swirled", false);
            w.Set(Id, "underBurette", false);
            w.Set(Id, "placedIn", null);
            Materials.InitMixture(spec, w, Materials.StartVolume(spec));
            w.Set(Id, "volumeMl", Materials.StartVolume(spec));
        }

        public void Receive(LabWorld w, string solution, double conc, double volumeMl)
        {
            w.Set(Id, "volumeMl", w.Num(Id, "volumeMl") + volumeMl);
            if (solution != null && Chemistry.StrongBases.Contains(solution))
            {
                // Track moles of base as an equivalent volume at the burette concentration.
                w.Set(Id, "baseMol", w.Num(Id, "baseMol") + conc * volumeMl / 1000.0);
                w.Set(Id, "baseAddedMl", w.Num(Id, "baseAddedMl") + volumeMl);
            }
            if (w.Num(Id, "volumeMl") > 250) w.Emit("overflow", Id, "The flask overflowed.");
        }

        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Grab)
            {
                // Placing it on the white tile puts it under the burette.
                bool onTile = i.Into != null && w.Spec(i.Into)?.Type == "white_tile";
                w.Set(Id, "underBurette", onTile);
                w.Set(Id, "placedIn", i.Into);
                w.Set(Id, "swirled", true);
                return true;
            }
            if (i.Type == IntentType.Rotate) { w.Set(Id, "swirled", true); return true; }
            if (i.Type == IntentType.Pour)
            {
                var m = w.MixtureOf(Id);
                if (m == null || m.LiquidMl <= 1e-6) { w.Emit("empty", Id, "The flask is empty."); return false; }
                double amount = Math.Min(m.LiquidMl, i.Value ?? (w.Spec(i.Into ?? "")?.Type == "test_tube" ? 5 : 10));
                bool ok = w.Transfer(i.Into, w.Str(Id, "solution"), w.Num(Id, "conc"), amount, Id);
                Materials.Sync(w, Id);
                return ok;
            }
            return base.Apply(i, w);
        }
    }

    /// <summary>Indicator / stain dropper: pours drops into a flask or onto a slide.</summary>
    public sealed class DropperLogic : StaticLogic
    {
        public override void Init(EquipmentSpec spec, LabWorld w) { base.Init(spec, w); w.Set(Id, "dropsAdded", 0.0); }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type != IntentType.Pour) return base.Apply(i, w);
            if (i.Into == null || !w.Equipment.ContainsKey(i.Into)) { w.Emit("spill", Id, "The drops fell on the bench."); return false; }
            double drops = i.Value ?? 3;
            w.Set(Id, "dropsAdded", w.Num(Id, "dropsAdded") + drops);
            var type = w.Spec(i.Into).Type;
            if (type == "slide") { w.Set(i.Into, "stained", true); w.Set(i.Into, "stain", w.Str(Id, "name") ?? "iodine"); }
            else
            {
                w.Set(i.Into, "hasIndicator", true);
                w.Set(i.Into, "indicator", w.Str(Id, "name"));
                var mix = w.MixtureOf(i.Into);
                if (mix != null) { mix.AddRecipe(w.Str(Id, "name") ?? "universal", 0, 0.15); Materials.Sync(w, i.Into); }
            }
            return true;
        }
    }

    public sealed class FunnelLogic : StaticLogic
    {
        public override void Init(EquipmentSpec spec, LabWorld w) { base.Init(spec, w); w.Set(Id, "inPlace", false); }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Grab) { w.Set(Id, "inPlace", !w.Bool(Id, "inPlace")); return true; }
            if (i.Type == IntentType.Release) { w.Set(Id, "inPlace", false); return true; }
            return base.Apply(i, w);
        }
    }

    public sealed class PowerSupplyLogic : StaticLogic
    {
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "on", false);
            w.Set(Id, "voltageV", 0.0);
            w.Set(Id, "maxVoltage", spec.InitNumber("maxVoltage", 12));
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Rotate)
            {
                double v = i.Value ?? w.Num(Id, "voltageV") + 0.5;
                w.Set(Id, "voltageV", Math.Round(Math.Min(Math.Max(v, 0), w.Num(Id, "maxVoltage")) * 10) / 10);
                return true;
            }
            return base.Apply(i, w);
        }
    }

    public sealed class ConnectableLogic : StaticLogic
    {
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "connected", false);
            w.Set(Id, "reading", 0.0);
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            // A meter remembers what it was connected to: across / in series with one component, or the whole board.
            if (i.Type == IntentType.Connect) { w.Set(Id, "connected", i.Into != null); w.Set(Id, "across", i.Into); w.Set(Id, "join", ComponentLogic.Join(i)); return true; }
            if (i.Type == IntentType.Release) { w.Set(Id, "connected", false); w.Set(Id, "across", null); return true; }
            return base.Apply(i, w);
        }
    }

    /// <summary>
    /// The circuit board: a real series–parallel network.
    /// Anything connected to the board goes in the main loop (supply → … → back), in series.
    /// Anything connected to a component goes either across it (in parallel — the default) or
    /// in series with it in its own branch ("join" = "series"), so mixed circuits such as
    /// R1 + (R2 ∥ R3) or (R1 + R2) ∥ R3 work. Layout "parallel" keeps the classic board: the
    /// resistive loads connected to the board sit side by side; switches, LEDs and diodes stay in
    /// the main line. Each branch is reduced to its Thévenin equivalent (EMF, resistance) and the
    /// currents are shared back out. Filament bulbs are non-ohmic (hotter → more resistance);
    /// LEDs and diodes only conduct forwards, above their forward voltage. Cells side by side
    /// share the current. A main ammeter connected with no load — or a closed switch straight
    /// across the supply — is a short circuit.
    /// </summary>
    public sealed class CircuitBoardLogic : StaticLogic
    {
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "closed", false);
            w.Set(Id, "shortCircuit", false);
            w.Set(Id, "currentA", 0.0);
            w.Set(Id, "voltageV", 0.0);
            w.Set(Id, "powerW", 0.0);
            w.Set(Id, "totalOhms", 0.0);
            w.Set(Id, "layout", spec.InitString("layout", "series"));
        }

        /// <summary>One two-terminal element: a resistance with an EMF (sources) or a forward drop (LEDs, diodes).</summary>
        sealed class El
        {
            public string Id, Type, Target, Join;
            public double Ohms, Emf, ForwardV, RatedV, RatedW, I, V;
            public bool Open, Off, IsSource, IsLed, IsSwitch;
            public CircuitPartLogic Part;
            public bool Conducts => !Open && !Off;
        }

        abstract class Node { public Node Parent; public double E, R; public bool Open; public double I; }
        sealed class Leaf : Node { public El El; }
        sealed class Group : Node { public bool Parallel; public readonly List<Node> Kids = new List<Node>(); public void Add(Node n) { n.Parent = this; Kids.Add(n); } }

        static double BulbOhms(El b, double v)
        {
            double hot = b.RatedV * b.RatedV / Math.Max(b.RatedW, 0.01), cold = hot / 8;
            double x = Math.Min(Math.Abs(v) / Math.Max(b.RatedV, 0.01), 1.3);
            return cold + (hot - cold) * Math.Pow(x, 0.85);
        }

        /// <summary>Thévenin reduction: series adds EMFs and resistances; parallel combines conductances.</summary>
        static void Reduce(Node n)
        {
            if (n is Leaf l)
            {
                n.Open = !l.El.Conducts;
                n.E = l.El.Emf - l.El.ForwardV;
                n.R = Math.Max(l.El.Ohms, 1e-4);
                return;
            }
            var g = (Group)n;
            foreach (var k in g.Kids) Reduce(k);
            if (!g.Parallel)
            {
                n.Open = g.Kids.Count == 0 || g.Kids.Any(k => k.Open);
                n.E = g.Kids.Sum(k => k.E); n.R = g.Kids.Sum(k => k.R);
                return;
            }
            var live = g.Kids.Where(k => !k.Open).ToList();
            n.Open = live.Count == 0;
            if (n.Open) { n.E = 0; n.R = 0; return; }
            double cond = live.Sum(k => 1 / k.R);
            n.R = 1 / cond;
            n.E = live.Sum(k => k.E / k.R) / cond;
        }

        /// <summary>Share a node's current out to its parts.</summary>
        static void Share(Node n, double i)
        {
            n.I = n.Open ? 0 : i;
            if (n is Leaf l) { l.El.I = n.I; return; }
            var g = (Group)n;
            if (!g.Parallel) { foreach (var k in g.Kids) Share(k, n.I); return; }
            double drop = n.I * n.R - n.E; // the p.d. across the whole group, in the direction of the current
            foreach (var k in g.Kids) Share(k, k.Open ? 0 : (drop + k.E) / k.R);
        }

        /// <summary>A two-terminal part that can sit in the network (not a meter, not the supply).</summary>
        public static bool IsElement(LabWorld w, string id) { var s = id == null ? null : w.Spec(id); return s != null && IsElement(s, w); }

        static bool IsElement(EquipmentSpec e, LabWorld w) =>
            e.Type == "resistor" || e.Type == "variable_resistor" || e.Type == "bulb" || e.Type == "led" || e.Type == "battery" || e.Type == "switch"
            || w.Logic.TryGetValue(e.Id, out var pl) && pl is CircuitPartLogic;

        public override void Tick(double dt, LabWorld w)
        {
            var psu = w.OfType("power_supply").FirstOrDefault();
            bool Conn(EquipmentSpec e) => w.Bool(e.Id, "connected");
            // Meters on one component are "branch" meters; the first ammeter that is not on a component is in the main line.
            bool OnComponent(EquipmentSpec m) { var t = w.Str(m.Id, "across"); var ty = t == null ? null : w.Spec(t)?.Type; return ty != null && ty != "breadboard" && ty != "circuit_board" && ty != "power_supply" && ty != "battery"; }
            var ammeter = w.OfType("ammeter").FirstOrDefault(a => !OnComponent(a));
            var voltmeters = w.OfType("voltmeter").ToList();
            bool parallelLayout = (w.Str(Id, "layout") ?? "series") == "parallel";

            // ── The elements on the board ──
            var els = new List<El>();
            bool on = false;
            double supply = 0, srcOhms = 0;
            if (psu != null && w.Bool(psu.Id, "on"))
            {
                double v = w.Num(psu.Id, "voltageV");
                els.Add(new El { Id = psu.Id, Type = "psu", Emf = v, Ohms = 1e-3, IsSource = true });
                supply += v; on = true;
            }
            foreach (var e in w.Definition.Equipment.Where(e => IsElement(e, w) && Conn(e)))
            {
                var el = new El { Id = e.Id, Type = e.Type, Target = w.Str(e.Id, "to") ?? w.Str(e.Id, "across"), Join = w.Str(e.Id, "join") };
                switch (e.Type)
                {
                    case "resistor": el.Ohms = e.InitNumber("ohms", 10); break;
                    case "variable_resistor": el.Type = "rheostat"; el.Ohms = Math.Max(w.Num(e.Id, "ohms", 50), 0.5); break;
                    case "bulb": el.RatedV = e.InitNumber("ratedVoltage", 6); el.RatedW = e.InitNumber("ratedPower", 3); el.Ohms = BulbOhms(el, 0); break;
                    case "led": el.IsLed = true; el.ForwardV = ComponentLogic.LedForwardV(e.InitString("colour", "red")); el.Ohms = 15; break; // built-in series resistance
                    case "battery": el.IsSource = true; el.Emf = w.Num(e.Id, "emfV", 3); el.Ohms = 1e-3; supply += el.Emf; on = true; break;
                    case "switch": el.IsSwitch = true; el.Ohms = 0.01; el.Open = !w.Bool(e.Id, "closed"); break;
                    default:
                        {
                            var p = (CircuitPartLogic)w.Logic[e.Id];
                            el.Type = "part"; el.Part = p; el.Ohms = p.Ohms(w); el.Open = p.Blocks(w);
                            el.IsSwitch = p.Kind == "switch";
                            if (p.IsSource) { el.IsSource = true; el.Emf = p.Emf(w); supply += el.Emf; srcOhms += el.Ohms; on = true; }
                            el.ForwardV = p.ForwardV;
                            break;
                        }
                }
                els.Add(el);
            }

            // ── Build the network ──
            var main = new Group();
            var leaves = new Dictionary<string, Leaf>();
            Leaf LeafOf(El el) { var lf = new Leaf { El = el }; leaves[el.Id] = lf; return lf; }
            bool ToBoard(El el) => el.Target == null || !els.Any(o => o.Id == el.Target && o != el);
            Group classic = null;
            foreach (var el in els.Where(ToBoard))
            {
                bool sideBySide = parallelLayout && !el.IsSource && !el.IsSwitch && !el.IsLed && el.ForwardV == 0;
                if (!sideBySide) { main.Add(LeafOf(el)); continue; }
                if (classic == null) { classic = new Group { Parallel = true }; main.Add(classic); }
                classic.Add(LeafOf(el));
            }
            var waiting = els.Where(el => !ToBoard(el)).ToList();
            for (bool progress = true; progress && waiting.Count > 0;)
            {
                progress = false;
                foreach (var el in waiting.ToList())
                {
                    if (!leaves.TryGetValue(el.Target, out var at)) continue;
                    var parent = (Group)at.Parent;
                    var lf = LeafOf(el);
                    if (el.Join == "series")
                    {
                        // In series with the target, in the target's own branch.
                        if (!parent.Parallel) { parent.Kids.Insert(parent.Kids.IndexOf(at) + 1, lf); lf.Parent = parent; }
                        else Replace(parent, at, new Group { Parallel = false }, lf);
                    }
                    else
                    {
                        // Across the target (in parallel with it).
                        if (parent.Parallel && parent != main) parent.Add(lf);
                        else Replace(parent, at, new Group { Parallel = true }, lf);
                    }
                    waiting.Remove(el);
                    progress = true;
                }
            }
            foreach (var el in waiting) main.Add(LeafOf(el)); // connected to something not on the board: treat as the main line

            // ── Solve: bulbs settle by iteration; LEDs/diodes that would conduct backwards switch off ──
            bool ammeterIn = ammeter == null || w.Bool(ammeter.Id, "connected");
            bool hasLoad = els.Any(e => !e.IsSource && !e.IsSwitch);
            bool shortCircuit = on && supply > 0 && ammeter != null && w.Bool(ammeter.Id, "connected") && !hasLoad && !els.Any(e => e.IsSwitch && e.Open);
            bool run = on && hasLoad && ammeterIn && !shortCircuit;
            double current = 0;
            if (run)
            {
                for (int it = 0; it < 40; it++)
                {
                    foreach (var e in els) e.Off = false;
                    for (int d = 0; d < 8; d++)
                    {
                        Reduce(main);
                        current = main.Open || main.R <= 0 ? 0 : main.E / main.R;
                        Share(main, current);
                        var back = els.Where(e => e.ForwardV > 0 && e.Conducts && e.I < 1e-9).ToList();
                        if (back.Count == 0) break;
                        foreach (var e in back) e.Off = true;
                    }
                    bool settled = true;
                    foreach (var b in els.Where(e => e.Type == "bulb"))
                    {
                        double target = BulbOhms(b, b.I * b.Ohms);
                        if (Math.Abs(target - b.Ohms) > 1e-4 * target) settled = false;
                        b.Ohms += (target - b.Ohms) * 0.6;
                    }
                    if (settled) break;
                }
                // Nothing but wire and switches across the supply: the supply cuts out.
                if (!main.Open && main.R - els.Where(e => e.IsSource).Sum(e => e.Ohms) < 0.05) { shortCircuit = true; current = 0; Share(main, 0); }
            }
            if (!run || shortCircuit) foreach (var e in els) e.I = 0;
            foreach (var e in els)
                e.V = e.IsSource ? e.Emf - e.I * e.Ohms
                    : e.I > 1e-9 ? e.ForwardV + e.I * e.Ohms : 0;

            // The p.d. across the loads in the main loop (what a voltmeter across the board reads).
            double loadV = 0;
            foreach (var k in main.Kids)
            {
                if (k is Leaf lk && (lk.El.IsSource || lk.El.IsLed)) continue;
                loadV += k.Open ? 0 : k.I * k.R - k.E;
            }
            if (current == 0) loadV = 0;
            foreach (var e in els) e.Off = false;
            Reduce(main);
            bool closed = hasLoad && ammeterIn && !main.Open && !shortCircuit;

            // ── Publish ──
            foreach (var e in els.Where(e => e.Part != null)) e.Part.Publish(w, e.I, e.V);
            w.Set(Id, "supplyV", on ? supply : 0.0);
            // For capacitors (RC charging): the supply and the resistance in series with it.
            w.Set(Id, "seriesOhms", Math.Max(10, els.Where(e => e.Type != "bulb" && e.Type != "psu" && e.Type != "battery" && !e.IsSwitch).Sum(e => e.Ohms)));
            foreach (var e in els.Where(e => e.Part == null && !e.IsSource))
            {
                w.Set(e.Id, "currentA", Math.Round(e.I, 4));
                w.Set(e.Id, "voltageV", Math.Round(e.V, 3));
                if (e.Type == "bulb")
                {
                    double b = Math.Min(1.5, e.I * e.V / Math.Max(e.RatedW, 0.01));
                    w.Set(e.Id, "brightness", Math.Round(b, 3));
                    w.Set(e.Id, "lit", b > 0.04);
                    w.Set(e.Id, "ohms", Math.Round(e.Ohms, 2));
                }
                if (e.IsLed)
                {
                    w.Set(e.Id, "lit", e.I > 0.0001);
                    w.Set(e.Id, "brightness", Math.Round(Math.Min(1, Math.Sqrt(e.I / 0.02)), 3)); // the eye sees a dim glow at 0.1–1 mA
                    if (e.I > 0.05 && !w.Bool(e.Id, "blown")) { w.Set(e.Id, "blown", true); w.Emit("observe", e.Id, "The LED was given too much current — use a resistor in series to protect it."); }
                }
            }
            // Components that are no longer on the board go dark.
            foreach (var e in w.Definition.Equipment.Where(e => (e.Type == "bulb" || e.Type == "led") && !Conn(e)))
            {
                w.Set(e.Id, "lit", false); w.Set(e.Id, "brightness", 0.0); w.Set(e.Id, "currentA", 0.0); w.Set(e.Id, "voltageV", 0.0);
            }

            w.Set(Id, "closed", closed);
            if (shortCircuit && !w.Bool(Id, "shortCircuit")) w.Emit("shortCircuit", Id, "Short circuit! The power supply cut out.");
            w.Set(Id, "shortCircuit", shortCircuit);
            w.Set(Id, "currentA", current);
            w.Set(Id, "voltageV", loadV);
            w.Set(Id, "powerW", current * loadV);
            w.Set(Id, "totalOhms", Math.Round(run && !main.Open ? main.R : 0, 3));
            // Ammeters: in the main line read the total; one in series with a component reads the current through it.
            foreach (var a in w.OfType("ammeter"))
            {
                double i = 0;
                if (Conn(a))
                {
                    string t = w.Str(a.Id, "across");
                    var el = els.FirstOrDefault(e => e.Id == t);
                    i = OnComponent(a) ? (el != null ? Math.Abs(el.I) : 0) : current;
                }
                w.Set(a.Id, "reading", Math.Round(i * 1000) / 1000);
            }
            // Voltmeters: across one component read its p.d.; across a cell or the supply read its terminal voltage
            // (its EMF when no current flows — a lemon cell on its own reads ≈ 0.9 V); across the board read the loads.
            foreach (var v in voltmeters)
            {
                double u = 0;
                if (Conn(v))
                {
                    string t = w.Str(v.Id, "across");
                    var ty = t == null ? null : w.Spec(t)?.Type;
                    var el = els.FirstOrDefault(e => e.Id == t);
                    if (el != null && el.Type != "battery") u = el.IsSource ? el.Emf - el.I * el.Ohms : el.V;
                    else if (ty == "power_supply" || ty == "battery") u = on ? supply - current * srcOhms : 0;
                    else u = hasLoad ? loadV : on ? supply : 0; // nothing else on the board: the open-circuit EMF
                }
                w.Set(v.Id, "reading", Math.Round(u * 100) / 100);
            }
        }

        static void Replace(Group parent, Node old, Group with, Node added)
        {
            int at = parent.Kids.IndexOf(old);
            parent.Kids[at] = with; with.Parent = parent;
            with.Add(old); with.Add(added);
        }
    }

    public sealed class PendulumLogic : StaticLogic
    {
        double swingTime;
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "lengthM", spec.InitNumber("lengthM", 1));
            w.Set(Id, "amplitudeDeg", 0.0);
            w.Set(Id, "swinging", false);
            w.Set(Id, "oscillations", 0.0);
            w.Set(Id, "angleDeg", 0.0);
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            switch (i.Type)
            {
                case IntentType.Grab: w.Set(Id, "swinging", false); w.Set(Id, "held", true); return true;
                case IntentType.Rotate: w.Set(Id, "amplitudeDeg", Math.Min(Math.Max(i.Value ?? 8, 0), 60)); return true;
                case IntentType.Release:
                    if (i.Value.HasValue) w.Set(Id, "amplitudeDeg", Math.Min(Math.Max(i.Value.Value, 0), 60));
                    if (w.Num(Id, "amplitudeDeg") <= 0) w.Set(Id, "amplitudeDeg", 8.0);
                    w.Set(Id, "held", false);
                    w.Set(Id, "swinging", true);
                    w.Set(Id, "oscillations", 0.0);
                    swingTime = 0;
                    return true;
            }
            return base.Apply(i, w);
        }
        public override void Tick(double dt, LabWorld w)
        {
            if (!w.Bool(Id, "swinging")) return;
            swingTime += dt;
            double L = w.Num(Id, "lengthM"), amp = w.Num(Id, "amplitudeDeg");
            w.Set(Id, "oscillations", Math.Floor(swingTime / Physics.PendulumPeriod(L, amp)));
            w.Set(Id, "angleDeg", Physics.PendulumAngleDeg(L, amp, swingTime));
        }
    }

    public sealed class StopwatchLogic : StaticLogic
    {
        public override void Init(EquipmentSpec spec, LabWorld w) { base.Init(spec, w); w.Set(Id, "running", false); w.Set(Id, "elapsedS", 0.0); }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Toggle) { w.Set(Id, "running", !w.Bool(Id, "running")); return true; }
            if (i.Type == IntentType.Select && !w.Bool(Id, "running")) { w.Set(Id, "elapsedS", 0.0); return true; } // reset
            return base.Apply(i, w);
        }
        public override void Tick(double dt, LabWorld w) { if (w.Bool(Id, "running")) w.Set(Id, "elapsedS", w.Num(Id, "elapsedS") + dt); }
    }

    /// <summary>Rotate value ≤ 1 = focus knob; value in {4,10,40,100} = objective turret.
    /// Works out what the student sees: the specimen on the stage, its stain, the magnification and the focus.</summary>
    public sealed class MicroscopeLogic : StaticLogic
    {
        public const double IdealFocus = 0.62;
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "objective", 4.0);
            w.Set(Id, "focus", 0.0);
            w.Set(Id, "lightOn", false);
            w.Set(Id, "slideLoaded", false);
            w.Set(Id, "slide", null);
            w.Set(Id, "lastCommand", "");
            View(w);
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Toggle) { w.Set(Id, "lightOn", !w.Bool(Id, "lightOn")); View(w); return true; }
            if (i.Type == IntentType.Type && !string.IsNullOrEmpty(i.Text))
            {
                // Turret: "4x", "10x", "40x", "100x"
                var t = i.Text.Trim().ToLowerInvariant().TrimEnd('x', '×');
                if (!double.TryParse(t, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var obj) || obj <= 1) return false;
                w.Set(Id, "objective", obj);
                w.Set(Id, "lastCommand", i.Text.Trim());
                View(w);
                return true;
            }
            if (i.Type == IntentType.Rotate && i.Value.HasValue)
            {
                if (i.Value.Value > 1) w.Set(Id, "objective", i.Value.Value);
                else w.Set(Id, "focus", Math.Max(i.Value.Value, 0));
                View(w);
                return true;
            }
            if (i.Type == IntentType.Inspect) { View(w); w.Emit("observe", Id, w.Str(Id, "observation")); return true; }
            return base.Apply(i, w);
        }
        public override void Tick(double dt, LabWorld w) => View(w);

        /// <summary>Field of view across (mm) with a ×10 eyepiece (field number 18).</summary>
        public static double FieldMm(double objective) => 18.0 / Math.Max(objective, 1);

        void View(LabWorld w)
        {
            double obj = w.Num(Id, "objective", 4);
            string slide = w.Str(Id, "slide");
            if (slide != null && (w.Spec(slide) == null || !w.Bool(slide, "onStage"))) { slide = null; w.Set(Id, "slide", null); w.Set(Id, "slideLoaded", false); }
            bool light = w.Bool(Id, "lightOn");
            double q = light && slide != null ? ECHLabs.Sim.Biology.FocusQuality(w.Num(Id, "focus"), IdealFocus, obj) : 0;
            w.Set(Id, "focusQuality", Math.Round(q, 2));
            w.Set(Id, "magnification", ECHLabs.Sim.Biology.TotalMagnification(obj));
            w.Set(Id, "fieldMm", Math.Round(FieldMm(obj), 2));
            string specimen = slide != null ? w.Str(slide, "specimen") ?? "onion" : null;
            w.Set(Id, "specimen", specimen);
            string view = Describe(specimen, slide != null ? w.Str(slide, "stain") : null, slide != null && w.Bool(slide, "coverslip"), obj, light, q);
            // Tell the student when the picture becomes sharp, or changes (new objective, light, slide).
            bool sharp = q >= 0.8;
            string key = $"{specimen}|{obj}|{light}|{sharp}|{(slide != null ? w.Str(slide, "stain") : null)}";
            if (shown != null && key != shown)
            {
                var a = shown.Split('|'); var b = key.Split('|'); // specimen, objective, light, sharp, stain
                bool becameSharp = sharp && (a[3] != "True" || a[0] != b[0] || a[1] != b[1] || a[4] != b[4]);
                bool slideOrLight = a[0] != b[0] || a[2] != b[2];
                if (becameSharp || slideOrLight) w.Emit("observe", Id, view);
            }
            shown = key;
            w.Set(Id, "observation", view);
        }
        string shown;

        /// <summary>What a student sees down the eyepiece. Real school-microscope views, by magnification.</summary>
        public static string Describe(string specimen, string stain, bool coverslip, double objective, bool lightOn, double focusQuality)
        {
            double mag = ECHLabs.Sim.Biology.TotalMagnification(objective);
            if (specimen == null) return lightOn ? "A bright, empty circle of light. Put a slide on the stage." : "Dark. Put a slide on the stage and switch on the light.";
            if (!lightOn) return "Dark. Switch on the light.";
            if (focusQuality < 0.3) return $"×{mag:0}: only a blur. Turn the focus knob slowly" + (objective >= 40 ? " (at high power use only the fine focus)." : ".");
            string blur = focusQuality < 0.8 ? "Slightly blurred — keep focusing. " : "";
            bool low = objective < 10, high = objective >= 40, oil = objective >= 100;
            bool wet = specimen != "blood" && specimen != "root_tip" && specimen != "pollen" && specimen != "hair";
            string warn = high && wet && !coverslip ? " Careful: with no coverslip the objective touches the liquid — add a coverslip." : "";
            string s;
            switch (specimen)
            {
                case "onion":
                    s = stain == null ? (low ? "Very pale sheet of tissue — hard to see. Add a drop of iodine." : "Faint outlines of long, box-shaped cells. Too pale to see inside: stain it with iodine.")
                        : low ? "A sheet of long, brick-shaped cells in neat rows."
                        : high ? $"Each cell: a thick cell wall, a {(stain == "methylene_blue" ? "blue" : "dark brown")} round nucleus near the edge, thin cytoplasm round a large vacuole. No chloroplasts (onion bulb is underground). Cells are about 0.2–0.3 mm long."
                        : $"Rows of brick-shaped cells with clear cell walls; a darker nucleus in many cells. About {Math.Round(FieldMm(objective) / 0.25)} cells fit across the field.";
                    break;
                case "cheek":
                    s = stain == null ? "Almost nothing — cheek cells are colourless. Add methylene blue."
                        : low ? "Scattered small specks. Move to a higher objective."
                        : high ? $"Flat, irregular cells, each with a {(stain == "methylene_blue" ? "dark blue" : "darker")} nucleus in the middle and a thin cell membrane. No cell wall, no vacuole, no chloroplasts — an animal cell. About 0.05–0.06 mm across."
                        : "Flat, irregular cells lying singly or in small clumps, each with a dark dot (the nucleus).";
                    break;
                case "leaf":
                    s = low ? "A thin green leaf made of one or two layers of cells."
                        : high ? "Rectangular cells with cell walls, packed with small green chloroplasts. In some cells the chloroplasts move slowly round the edge (cytoplasmic streaming)."
                          + (stain == "iodine" ? " Iodine has turned the chloroplasts blue-black: they contain starch." : "")
                        : "Rows of rectangular cells, each with many green chloroplasts.";
                    break;
                case "blood":
                    s = low ? "A thin pink film; tiny dots too small to make out."
                        : oil ? "Red cells: round, pale-centred discs (biconcave), no nucleus, about 0.007 mm. A white cell with a large lobed purple nucleus. Tiny fragments between the cells: platelets."
                        : high ? "Thousands of small round red cells with pale centres and no nucleus; here and there a larger white cell with a purple, lobed nucleus."
                        : "A field crowded with tiny pink dots (red blood cells).";
                    break;
                case "pond_water":
                    s = stain == "methylene_blue" || stain == "iodine" ? (low ? "Still, stained specks and green threads." : "Stained cells, no longer moving (the stain killed them): a slipper-shaped Paramecium with a dark nucleus, green algae threads.")
                        : low ? "Green threads of algae and small moving specks. Use a higher objective."
                        : high ? "Paramecium (slipper-shaped, covered in beating cilia) darting about; green filaments of Spirogyra with a spiral chloroplast; small green round algae."
                        : "Moving single-celled organisms and green filaments of algae.";
                    break;
                case "hair":
                    s = low ? "A dark strand running across the field."
                        : high ? "The hair shaft: overlapping scales (the cuticle) on the outside, a pigmented cortex and sometimes a darker central medulla. About 0.07 mm wide."
                        : "A smooth strand with a darker core. Use ×400 to see the scales.";
                    break;
                case "root_tip":
                    s = stain == null ? "Pale, small square cells; chromosomes cannot be seen. Stain the root tip."
                        : low ? "The tip of the root: small, densely packed cells."
                        : high ? "Small square cells packed tightly. Most are in interphase (one round nucleus), but some show stained chromosomes: lined up in the middle (metaphase), pulled apart (anaphase) or two new nuclei (telophase)."
                        : "Small square cells; some nuclei look darker and grainy (dividing cells).";
                    break;
                case "pollen":
                    s = low ? "Fine yellow dust." : high ? "Round pollen grains about 0.02–0.05 mm across with a thick sculptured wall (spiky or ridged, depending on the plant) and pores." : "Many small yellow round grains.";
                    break;
                default:
                    s = "The specimen.";
                    break;
            }
            return $"×{mag:0}: {blur}{s}{warn}";
        }
    }

    public sealed class SlideLogic : StaticLogic
    {
        public override void Init(EquipmentSpec spec, LabWorld w) { base.Init(spec, w); w.Set(Id, "stained", false); w.Set(Id, "coverslip", false); w.Set(Id, "onStage", false); if (w.Str(Id, "specimen") == null) w.Set(Id, "specimen", "onion"); }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Grab && i.Into != null && w.Spec(i.Into)?.Type == "microscope")
            {
                foreach (var e in w.Definition.Equipment) if (e.Id != Id && w.Spec(e.Id)?.Type == "slide" && w.Str(i.Into, "slide") == e.Id) w.Set(e.Id, "onStage", false);
                w.Set(Id, "onStage", true);
                w.Set(i.Into, "slideLoaded", true);
                w.Set(i.Into, "slide", Id);
                return true;
            }
            if (i.Type == IntentType.Grab) w.Set(Id, "onStage", false); // picked up / moved elsewhere
            if (i.Type == IntentType.Select) { w.Set(Id, "coverslip", true); return true; } // Elodea and pond water need no stain
            if (i.Type == IntentType.Inspect)
            {
                string sp = w.Str(Id, "specimen") ?? "onion", st = w.Str(Id, "stain");
                w.Emit("observe", Id, $"A slide of {sp.Replace('_', ' ')}" + (st != null ? $", stained with {st.Replace('_', ' ')}" : ", unstained") + (w.Bool(Id, "coverslip") ? ", with a coverslip." : ", no coverslip yet."));
                return true;
            }
            return base.Apply(i, w);
        }
    }

    public sealed class BunsenLogic : StaticLogic
    {
        public override void Init(EquipmentSpec spec, LabWorld w) { base.Init(spec, w); w.Set(Id, "lit", false); w.Set(Id, "airHole", 0.0); }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Toggle) { w.Set(Id, "lit", !w.Bool(Id, "lit")); return true; }
            if (i.Type == IntentType.Rotate) { w.Set(Id, "airHole", Math.Min(Math.Max(i.Value ?? 1, 0), 1)); return true; }
            return base.Apply(i, w);
        }
    }

    /// <summary>Workstation / firewall: typed commands are counted; rules appended (scripted scenarios read them).</summary>
    public sealed class TerminalLogic : StaticLogic
    {
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "loggedIn", false);
            w.Set(Id, "commandsRun", 0.0);
            w.Set(Id, "rules", "");
            w.Set(Id, "applied", false);
            w.Set(Id, "lastCommand", "");
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type != IntentType.Type) return base.Apply(i, w);
            var cmd = (i.Text ?? "").Trim();
            if (cmd.Length == 0) return false;
            w.Set(Id, "commandsRun", w.Num(Id, "commandsRun") + 1);
            w.Set(Id, "lastCommand", cmd);
            if (cmd == "login") w.Set(Id, "loggedIn", true);
            else if (cmd == "apply") w.Set(Id, "applied", true);
            else if (cmd.StartsWith("allow ") || cmd.StartsWith("deny "))
            {
                // A repeated rule is not a new rule.
                var existing = (w.Str(Id, "rules") ?? "").Split('\n');
                if (Array.IndexOf(existing, cmd) < 0) w.Set(Id, "rules", (w.Str(Id, "rules") + "\n" + cmd).Trim());
            }
            return true;
        }
    }
}
