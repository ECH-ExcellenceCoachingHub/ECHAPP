// ECH Labs — bench apparatus from the inventory ("device" archetype): each kind is a small,
// quantitatively correct model. Toggle = switch on / start / release, Rotate = the main
// setting (its range comes from the catalog), Connect = attach to something.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using ECHLabs.Sim;

namespace ECHLabs.Core
{
    public sealed class DeviceLogic : StaticLogic
    {
        readonly InventoryItem it;
        public DeviceLogic(InventoryItem it) { this.it = it; }
        public string Kind => it.Kind;
        EquipmentSpec spec;
        double heatJ, blockEnergyJ, blockC = Chem.RoomC, charge, phase, count, lastEvent;
        const double G = 9.81;

        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            this.spec = spec;
            w.Set(Id, "on", false); w.Set(Id, "running", false); w.Set(Id, "elapsedS", 0.0);
            w.Set(Id, "connected", false); w.Set(Id, "in", null);
            w.Set(Id, "setting", it.Range != null ? InventoryLogics.InitNum(spec, it, "setting", it.RangeNumber("default", 0)) : 0.0);
            w.Set(Id, "reading", 0.0); w.Set(Id, "reading2", 0.0);
            w.Set(Id, "observation", ""); w.Set(Id, "display", "");
            if (it.Params != null) foreach (var p in it.Params)
                {
                    string k = (string)p["key"];
                    if ((string)p["type"] == "number") w.Set(Id, k, InventoryLogics.InitNum(spec, it, k, 0));
                    else
                    {
                        string v = InventoryLogics.InitStr(spec, it, k, "");
                        if (double.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out var d) && Kind != "blood_type" && Kind != "voltaic" && k != "material" && k != "insulated") w.Set(Id, k, d); else w.Set(Id, k, v);
                    }
                }
            NursingDevices.Init(this, w);
            Update(w, 0);
        }

        public override bool Apply(Intent i, LabWorld w)
        {
            switch (i.Type)
            {
                case IntentType.Toggle:
                    if (NursingDevices.Toggle(this, w)) { Update(w, 0); return true; }
                    bool on = !w.Bool(Id, "on");
                    w.Set(Id, "on", on);
                    OnToggle(w, on);
                    Update(w, 0);
                    return true;
                case IntentType.Rotate:
                    if (it.Range == null) return base.Apply(i, w);
                    double min = it.RangeNumber("min", 0), max = it.RangeNumber("max", 100), step = it.RangeNumber("step", 1);
                    double v = Math.Min(Math.Max(i.Value ?? it.RangeNumber("default", min), min), max);
                    if (step > 0) v = Math.Round(Math.Round(v / step) * step, 4);
                    w.Set(Id, "setting", v);
                    Update(w, 0);
                    return true;
                case IntentType.Connect:
                    if (i.Into == null) return false;
                    w.Set(Id, "in", i.Into); w.Set(Id, "connected", true);
                    NursingDevices.Connected(this, w, i.Into);
                    Update(w, 0);
                    return true;
                case IntentType.Release:
                    w.Set(Id, "in", null); w.Set(Id, "connected", false); return true;
                case IntentType.Inspect:
                    Update(w, 0);
                    var obs = w.Str(Id, "observation");
                    if (!string.IsNullOrEmpty(obs)) w.Emit("observe", Id, obs);
                    return true;
            }
            return base.Apply(i, w);
        }

        /// <summary>Heat put in by an immersion heater (metal-block specific heat capacity practical).</summary>
        public void AddHeat(LabWorld w, double joules) { heatJ += joules; }

        void OnToggle(LabWorld w, bool on)
        {
            switch (Kind)
            {
                case "timer": w.Set(Id, "running", on); break;
                case "reaction": if (on) { w.Set(Id, "reading", Math.Round(0.21 + Math.Abs(InventoryLogics.Gauss(w, 0.035)), 3)); w.Set(Id, "on", false); } break;
                case "freefall":
                    if (on)
                    {
                        double h = w.Num(Id, "setting", 50) / 100;
                        double t = Math.Sqrt(2 * h / G) + 0.004 + Math.Abs(InventoryLogics.Gauss(w, 0.002)); // electromagnet release delay
                        w.Set(Id, "reading", Math.Round(t, 3)); w.Set(Id, "on", false);
                        w.Emit("observe", Id, $"The ball fell {h * 100:0} cm in {t:0.000} s.");
                    }
                    break;
                case "collision": if (on) { Collide(w); w.Set(Id, "on", false); } break;
                case "fork": if (on) { lastEvent = w.Time; w.Set(Id, "running", true); w.Set(Id, "on", false); } break;
                case "geiger": if (on) { count = 0; w.Set(Id, "elapsedS", 0.0); w.Set(Id, "running", true); } else w.Set(Id, "running", false); break;
                case "quadrat": if (on) { Quadrat(w); w.Set(Id, "on", false); } break;
                case "blood_type": if (on) { BloodType(w); w.Set(Id, "on", false); } break;
                case "heatblock": w.Set(Id, "running", on); break;
                case "conduction": w.Set(Id, "running", on); if (on) w.Set(Id, "elapsedS", 0.0); break;
                case "electrolysis": if (on) w.Set(Id, "running", true); else w.Set(Id, "running", false); break;
                case "chromatography": case "gel": case "pcr": case "centrifuge": case "autoclave": case "respirometer": case "potometer": case "choice":
                    w.Set(Id, "running", on); if (on) w.Set(Id, "elapsedS", 0.0); break;
                case "vdg": if (!on) charge = 0; break;
            }
        }

        public override void Tick(double dt, LabWorld w)
        {
            if (w.Bool(Id, "running")) w.SetExact(Id, "elapsedS", w.Exact(Id, "elapsedS") + dt, 2);
            NursingDevices.Tick(this, w, dt);
            Update(w, dt);
        }

        // ─── Models ──────────────────────────────────────────────────────────

        void Update(LabWorld w, double dt)
        {
            double s = w.Num(Id, "setting");
            bool on = w.Bool(Id, "on");
            double el = w.Exact(Id, "elapsedS");
            double r = w.Num(Id, "reading"), r2 = w.Num(Id, "reading2");
            string disp = null, obs = null;
            switch (Kind)
            {
                case "timer": r = el; disp = $"{el:0.00} s"; break;
                case "reaction": disp = r > 0 ? $"{r:0.000} s" : "Press to start"; obs = "Press the button as soon as the light comes on."; break;
                case "freefall": disp = r > 0 ? $"{r:0.000} s" : "Ready"; r2 = s; obs = "g = 2h / t²"; break;
                case "collision": break;
                case "newton": r = Math.Round(s / 1000 * G, 2); disp = $"{r:0.00} N"; obs = "W = mg (g = 9.81 N/kg)"; break;
                case "moments":
                    {
                        double mA = w.Num(Id, "massA", 100), dA = w.Num(Id, "distA", 20), mB = w.Num(Id, "massB", 200);
                        double ccw = mA / 1000 * G * dA, cw = mB / 1000 * G * s;
                        r = Math.Round(cw, 2); r2 = Math.Round(ccw, 2);
                        obs = Math.Abs(cw - ccw) <= 0.02 * Math.Max(cw, ccw) ? "Balanced: clockwise moment = anticlockwise moment." : cw > ccw ? "The rule tips towards mass B." : "The rule tips towards mass A.";
                        disp = $"{cw:0.00} vs {ccw:0.00} N·cm";
                        break;
                    }
                case "pulley":
                    {
                        double ropes = Math.Max(1, w.Num(Id, "ropes", 2));
                        double effort = s / ropes * 1.08 + 0.3; // friction + pulley weight
                        r = Math.Round(effort, 2); r2 = Math.Round(s / effort, 2);
                        disp = $"Effort {effort:0.0} N"; obs = $"Mechanical advantage {r2:0.00} (ideal {ropes:0}); the effort moves {ropes:0}× as far as the load.";
                        break;
                    }
                case "ticker":
                    r = Math.Round(s / 50 * 100, 2); // cm between dots at 50 Hz
                    disp = $"{r:0.0} cm"; obs = "Dots every 0.02 s: further apart = faster."; break;
                case "resonance":
                    {
                        double f = ForkFrequency(w, 512), lambda = 34300 / f, e = 0.9;
                        double L1 = lambda / 4 - e, L3 = 3 * lambda / 4 - e;
                        double loud = Math.Exp(-Math.Pow((s - L1) / 0.9, 2)) + Math.Exp(-Math.Pow((s - L3) / 1.2, 2));
                        r = Math.Round(40 + 45 * Math.Min(1, loud)); disp = $"{r:0} dB";
                        obs = loud > 0.8 ? "Loud resonance — the air column vibrates with the fork." : "Faint sound — move the tube up or down.";
                        r2 = Math.Round(f, 1); break;
                    }
                case "sonometer":
                    {
                        double T = w.Num(Id, "tensionN", 20), mu = Math.Max(w.Num(Id, "wire", 0.001), 1e-5), L = s / 100;
                        double f = 1 / (2 * L) * Math.Sqrt(T / mu);
                        r = Math.Round(f, 1); disp = $"{f:0} Hz";
                        var fork = w.OfType("tuning_fork").FirstOrDefault();
                        // The rider jumps over a band of about ±2 % (the slider moves in 0.5 cm steps).
                        obs = fork != null && Math.Abs(f - w.Num(fork.Id, "frequency", 512)) < 0.02 * w.Num(fork.Id, "frequency", 512) ? "Resonance — the paper rider jumps off the wire!" : "f = (1/2L)√(T/μ)";
                        break;
                    }
                case "ripple":
                    {
                        double v = w.Num(Id, "depth", 5) >= 5 ? 0.22 : 0.15;
                        r = Math.Round(v / s * 100, 2); r2 = v; disp = $"λ = {r:0.0} cm";
                        obs = "Waves slow down and the wavelength shortens over the shallow region (refraction)."; break;
                    }
                case "siggen": r = s; disp = on ? $"{s:0} Hz" : "OFF"; break;
                case "speaker": case "mic": case "db": case "scope":
                    {
                        var gen = w.OfType("signal_generator").FirstOrDefault(g => w.Bool(g.Id, "on"));
                        var fork = w.OfType("tuning_fork").FirstOrDefault(fk => w.Bool(fk.Id, "running"));
                        double f = gen != null ? w.Num(gen.Id, "setting", 440) : fork != null ? w.Num(fork.Id, "frequency", 512) : 0;
                        bool sound = f > 0 && (Kind != "speaker" || gen != null);
                        if (Kind == "db")
                        {
                            // Inverse-square law: −6 dB each time the distance doubles (72 dB at 1 m), over a quiet room's 38 dB.
                            double d = s > 0 ? s : 1, src = sound ? 72 - 20 * Math.Log10(d) : 0;
                            double level = 10 * Math.Log10(Math.Pow(10, 3.8) + (sound ? Math.Pow(10, src / 10) : 0));
                            r = Math.Round(level + InventoryLogics.Gauss(w, 0.4), 1); disp = $"{r:0.0} dB";
                            if (sound) obs = $"{d:0.##} m from the source. Double the distance: about 6 dB quieter.";
                        }
                        else if (Kind == "scope")
                        {
                            double period = f > 0 ? 1000 / f : 0, tb = Math.Max(s, 0.1);
                            r = Math.Round(f, 1); r2 = Math.Round(period / tb, 2);
                            disp = f > 0 ? $"T = {period:0.00} ms ({r2:0.0} div)" : "flat line";
                            obs = f > 0 ? $"One wave spans {r2:0.0} squares at {tb:0.0} ms/div → f = 1/T = {f:0} Hz." : "No signal.";
                        }
                        else { r = Math.Round(f, 1); disp = sound ? $"{f:0} Hz" : "silent"; }
                        if (Kind == "speaker") w.Set(Id, "sounding", sound);
                        break;
                    }
                case "fork":
                    {
                        double f = w.Num(Id, "frequency", 512);
                        if (w.Bool(Id, "running") && w.Time - lastEvent > 12) w.Set(Id, "running", false);
                        r = f; disp = w.Bool(Id, "running") ? $"♪ {f:0} Hz" : $"{f:0} Hz"; break;
                    }
                case "laser": r = w.Num(Id, "wavelength", 650); disp = on ? $"{r:0} nm" : "OFF"; obs = "Never look into the beam or at its reflection."; break;
                case "raybox":
                    {
                        var block = w.Definition.Equipment.FirstOrDefault(e => e.Type == "glass_block" || e.Type == "semicircular_block" || e.Type == "prism");
                        double n = block != null ? w.Num(block.Id, "material", 1.5) : 1.5;
                        if (n < 1) n = 1.5;
                        double rr = Math.Asin(Math.Sin(s * Math.PI / 180) / n) * 180 / Math.PI;
                        r = Math.Round(rr, 1); r2 = Math.Round(n, 2);
                        disp = on ? $"i = {s:0}°  r = {rr:0.0}°" : "OFF";
                        obs = $"n = sin i / sin r = {n:0.00}"; break;
                    }
                case "teslameter":
                    {
                        var coil = w.Definition.Equipment.FirstOrDefault(e => e.Type == "coil");
                        double b = 0.05; // Earth's field ≈ 50 µT
                        if (coil != null && w.Logic[coil.Id] is CircuitPartLogic cp) b += cp.CoilFieldMt(w, w.Num(coil.Id, "currentA"), s);
                        var magnet = w.Definition.Equipment.FirstOrDefault(e => e.Type == "bar_magnet");
                        if (magnet != null) b += 60 / Math.Pow(1 + s, 3);
                        r = Math.Round(b, 3); disp = $"{b:0.000} mT"; break;
                    }
                case "transformer":
                    {
                        double np = Math.Max(1, w.Num(Id, "np", 120)), ns = w.Num(Id, "ns", 240);
                        double vs = s * ns / np * 0.94;
                        r = Math.Round(vs, 2); r2 = Math.Round(ns / np, 2);
                        disp = $"Vs = {vs:0.00} V"; obs = ns > np ? "Step-up: Vs/Vp = Ns/Np." : ns < np ? "Step-down: Vs/Vp = Ns/Np." : "Isolating transformer (1:1)."; break;
                    }
                case "generator":
                    r = Math.Round(0.018 * s, 2); r2 = Math.Round(s / 60, 2);
                    disp = $"{r:0.00} V peak, {r2:0.0} Hz"; obs = "Turn faster: bigger and more frequent peaks."; break;
                case "geiger":
                    {
                        double rate = 0.45 + SourceRate(w); // background ≈ 27 counts/min
                        if (w.Bool(Id, "running"))
                        {
                            count += Poisson(w, rate * dt);
                            if (el >= s) { w.Set(Id, "running", false); w.Emit("observe", Id, $"{count:0} counts in {s:0} s."); }
                        }
                        r = count; r2 = Math.Round(rate * 60, 1);
                        disp = $"{count:0} counts"; obs = "Subtract the background count rate before you compare."; break;
                    }
                case "source": r = s; disp = $"{s:0.0} cm"; obs = "Handle only with tongs, keep it pointing away from people, and return it to its box."; break;
                case "boyle": r = Math.Round(100.0 * 30 / s, 2); r2 = Math.Round(s * r, 0); disp = $"V = {r:0.0} cm³"; obs = "pV stays constant (Boyle's law)."; break;
                case "charles": r = Math.Round(5.0 * (s + 273.15) / 293.15, 2); r2 = Math.Round(s + 273.15, 1); disp = $"L = {r:0.00} cm"; obs = "Air-column length ∝ absolute temperature (Charles's law)."; break;
                case "manometer": r = Math.Round(s * 1000 / (1000 * G) * 100, 1); disp = $"Δh = {r:0.0} cm water"; break;
                case "barometer": r = 84.6; disp = "84.6 kPa"; obs = "Air pressure at about 1 550 m above sea level (Kigali) is lower than at sea level (101 kPa)."; break;
                case "belljar":
                    r = Math.Round(30 + 45 * s / 100, 0); disp = $"{r:0} dB";
                    obs = s < 10 ? "You can see the hammer hitting the bell but hear almost nothing — sound needs a medium." : "The bell rings."; break;
                case "conduction":
                    {
                        var k = new[] { ("copper", 400.0), ("aluminium", 237.0), ("brass", 120.0), ("iron", 80.0) };
                        double t = w.Bool(Id, "running") || el > 0 ? el : s; // switched on: the real heating time; else the slider
                        var d = k.Select(x => (x.Item1, Math.Min(30, 0.012 * Math.Sqrt(x.Item2 * t) * 6))).ToList();
                        r = Math.Round(d[0].Item2, 1); r2 = Math.Round(d[3].Item2, 1);
                        disp = string.Join("  ", d.Select(x => $"{x.Item1.Substring(0, 2)} {x.Item2:0.0}"));
                        obs = "Wax melts furthest along copper: the best thermal conductor."; break;
                    }
                case "leslie":
                    {
                        string face = w.Str(Id, "face") ?? "black";
                        double e = face == "black" ? 0.95 : face == "white" ? 0.85 : face == "dull" ? 0.6 : 0.05;
                        double T = s + 273.15, T0 = Chem.RoomC + 273.15;
                        r = Math.Round(e * 5.67e-8 * (Math.Pow(T, 4) - Math.Pow(T0, 4)) * 0.025, 2); // thermopile mV
                        disp = $"{r:0.00} mV"; obs = "Dull black surfaces are the best emitters of infrared, shiny silver the worst."; break;
                    }
                case "bimetal":
                    r = Math.Round(0.12 * (s - 20), 1); disp = $"{r:0.0} mm"; obs = s > 25 ? "The strip bends with the brass (expands more) on the outside of the curve." : "Straight at room temperature."; break;
                case "electroscope":
                    {
                        string rod = w.Str(Id, "rod") ?? "none";
                        r = rod == "polythene" ? 40 : rod == "acetate" ? 35 : 0;
                        disp = $"{r:0}°"; obs = rod == "none" ? "The leaf hangs down." : $"The leaf rises — it and the stem have the same charge ({(rod == "polythene" ? "negative" : "positive")}) and repel."; break;
                    }
                case "vdg":
                    if (on) charge = Math.Min(200, charge + 12 * dt); else charge = Math.Max(0, charge - 30 * dt);
                    r = Math.Round(charge, 0); disp = $"{r:0} kV";
                    obs = charge > 120 ? "Sparks jump to the discharge sphere; hair stands on end (like charges repel)." : on ? "The dome is charging." : "Switched off."; break;
                case "heatblock":
                    {
                        string mat = w.Str(Id, "material") ?? "aluminium";
                        double c = mat == "copper" ? 385 : mat == "iron" ? 450 : mat == "brass" ? 380 : 900;
                        bool insulated = (w.Str(Id, "insulated") ?? "yes") == "yes";
                        if (on) heatJ += s * dt;
                        double q = heatJ;
                        heatJ = 0;
                        blockC += q / (1.0 * c);
                        blockC -= (blockC - Chem.RoomC) * (insulated ? 0.0004 : 0.003) * dt;
                        if (w.Num(Id, "reading2") == 0 && blockEnergyJ > 0.5) blockEnergyJ = 0; // reset by the student
                        if (on) blockEnergyJ += s * dt;
                        double energy = blockEnergyJ;
                        r = Math.Round(blockC, 1); r2 = Math.Round(energy, 0);
                        w.Set(Id, "temperatureC", r);
                        disp = $"{blockC:0.0} °C"; obs = $"1.0 kg {mat} block. c = E / (m ΔT)."; break;
                    }
                case "electrolysis": Electrolysis(w, s, el, ref r, ref r2, ref disp, ref obs); break;
                case "voltaic":
                    {
                        var E = new Dictionary<string, double> { { "Mg", -2.37 }, { "Zn", -0.76 }, { "Fe", -0.44 }, { "Pb", -0.13 }, { "Cu", 0.34 }, { "Ag", 0.80 } };
                        string a = w.Str(Id, "metalA") ?? "Zn", b = w.Str(Id, "metalB") ?? "Cu";
                        double ea = E.TryGetValue(a, out var x) ? x : 0, eb = E.TryGetValue(b, out var y) ? y : 0;
                        r = Math.Round(Math.Abs(ea - eb) * 0.88, 2); disp = $"{r:0.00} V";
                        obs = a == b ? "Two identical metals: no voltage." : $"The more reactive metal ({(ea < eb ? a : b)}) is the negative electrode."; break;
                    }
                case "chromatography":
                    {
                        double t = on ? el / 6 : s; // 6 real seconds ≈ 1 minute of running
                        double front = 8 * (1 - Math.Exp(-t / 6));
                        var rf = RfValues(w.Str(Id, "sample") ?? "black_ink", w.Str(Id, "solvent") ?? "water");
                        r = Math.Round(front, 1); r2 = Math.Round(rf.Length > 0 ? rf[0].Item2 * front : 0, 1);
                        disp = $"front {front:0.0} cm";
                        obs = front < 0.5 ? "Start it running (the solvent rises up the paper)." : "Spots: " + string.Join(", ", rf.Select(p => $"{p.Item1} at {p.Item2 * front:0.0} cm (Rf {p.Item2:0.00})"));
                        break;
                    }
                case "melting_point":
                    {
                        string smp = w.Str(Id, "sample") ?? "benzoic";
                        var (lo, hi) = MeltRange(smp);
                        r = s;
                        disp = $"{s:0.0} °C";
                        obs = s < lo ? "The crystals are solid." : s <= hi ? "The crystals are melting (going clear)." : "Completely melted — a clear liquid.";
                        r2 = Math.Round((lo + hi) / 2, 1);
                        break;
                    }
                case "centrifuge": disp = on ? $"{s:0} rpm" : "stopped"; obs = on && el > 10 && s > 2000 ? "Separated: a solid pellet at the bottom with clear liquid (supernatant) above." : "Balance the tubes opposite each other before you start."; break;
                case "gel":
                    {
                        double t = on ? Math.Min(s, el / 3) : 0;
                        r = Math.Round(t / 30 * 6, 1);
                        disp = on ? $"{t:0} min" : "OFF";
                        string sm = w.Str(Id, "samples") ?? "forensic";
                        obs = t < 5 ? "DNA (negative) moves towards the red + electrode." : sm == "forensic" ? "Suspect 2's band pattern matches the crime-scene sample exactly." : sm == "paternity" ? "Every band in the child matches either the mother or alleged father 1." : "The plasmid is cut into 3 fragments: smallest travel furthest.";
                        break;
                    }
                case "pcr": { double n = s; r = n; r2 = Math.Pow(2, n); disp = $"{n:0} cycles"; obs = $"Each cycle doubles the DNA: 2^{n:0} ≈ {r2:0.##E+0} copies (95 °C denature, 55 °C anneal, 72 °C extend)."; break; }
                case "uv": disp = on ? "UV ON" : "OFF"; obs = on ? "Stained DNA bands glow orange. Wear the UV face shield!" : ""; break;
                case "mixer":
                    if (on) foreach (var e in w.Definition.Equipment) if (w.Str(e.Id, "placedIn") == Id) { w.Set(e.Id, "swirled", true); w.MixtureOf(e.Id)?.Equilibrate(); }
                    disp = on ? "mixing" : "OFF"; break;
                case "autoclave":
                    {
                        double t = on ? Math.Min(121, Chem.RoomC + el * 3) : Chem.RoomC;
                        r = Math.Round(t); w.Set(Id, "temperatureC", t); disp = $"{t:0} °C";
                        obs = t >= 121 ? "121 °C at high pressure for 15 minutes kills all microbes and spores." : "Heating up…"; break;
                    }
                case "stereo":
                    {
                        var on2 = w.Definition.Equipment.FirstOrDefault(e => w.Str(e.Id, "placedIn") == Id);
                        disp = $"×{s:0}"; obs = on2 != null ? Inventory.Get(on2.Type)?.SimString("observe") ?? $"A 3-D view of the {w.Label(on2.Id)}." : "Put a specimen on the stage."; break;
                    }
                case "blood_type": break;
                case "potometer":
                    {
                        string c = w.Str(Id, "condition") ?? "still";
                        double rate = c == "fan" ? 18 : c == "lamp" ? 14 : c == "warm" ? 13 : c == "bag" ? 3 : c == "dark" ? 2.5 : 8; // mm/min
                        double mins = on ? el / 6 : s;
                        r = Math.Round(rate * mins, 1); r2 = rate; disp = $"{r:0.0} mm";
                        obs = "Faster in wind, warmth and light; slower in humid air (plastic bag) or the dark."; break;
                    }
                case "respirometer":
                    {
                        string org = w.Str(Id, "organism") ?? "peas";
                        double baseRate = org == "peas" ? 2.2 : org == "woodlice" ? 3.5 : org == "maggots" ? 4.5 : 0;
                        double T = w.Num(Id, "tempC", 20);
                        double rate = baseRate * Math.Pow(2, (T - 20) / 10) * (T > 45 ? 0.1 : 1);
                        double mins = on ? el / 6 : s;
                        r = Math.Round(rate * mins, 1); r2 = Math.Round(rate, 2); disp = $"{r:0.0} mm";
                        obs = baseRate == 0 ? "The bead stays still — no respiration (a control)." : "The coloured drop moves towards the organisms as they use oxygen (soda lime absorbs the CO₂)."; break;
                    }
                case "spirometer":
                    {
                        int a = (int)Math.Round(s);
                        double tv = a == 0 ? 0.5 : a == 1 ? 1.1 : 1.9, rr = a == 0 ? 12 : a == 1 ? 20 : 30;
                        r = tv; r2 = rr; disp = $"TV {tv:0.0} L · {rr:0}/min"; obs = $"Minute ventilation = {tv * rr:0.0} L/min. Vital capacity ≈ 4.5 L."; break;
                    }
                case "heart_rate":
                    {
                        double target = 72 + 32 * s;
                        double hr = w.Num(Id, "reading", 72);
                        hr += (target - hr) * Math.Min(1, (target > hr ? 0.25 : 0.06) * Math.Max(dt, 0.02));
                        r = Math.Round(hr + InventoryLogics.Gauss(w, 0.4)); disp = $"{r:0} bpm";
                        obs = "Heart rate rises with exercise and falls back during recovery."; break;
                    }
                case "lux": r = Math.Round(InventoryLogics.Lux(w, Id)); disp = $"{r:0} lux"; break;
                case "quadrat": break;
                case "choice":
                    {
                        double n = Math.Max(1, w.Num(Id, "count", 10));
                        double mins = on ? el / 6 : s;
                        double frac = 0.5 + 0.42 * (1 - Math.Exp(-mins / 4));
                        r = Math.Round(n * frac); r2 = n - r; disp = $"{r:0} : {r2:0}";
                        obs = "Woodlice gather in the damp, dark side and keep still there."; break;
                    }
                default:
                    if (NursingDevices.Handles(Kind)) { NursingDevices.Update(this, w, ref r, ref r2, ref disp, ref obs); break; }
                    disp = on ? "ON" : "OFF"; break;
            }
            w.Set(Id, "reading", Math.Round(r, 4)); w.Set(Id, "reading2", Math.Round(r2, 4));
            if (disp != null) w.Set(Id, "display", disp);
            if (obs != null) w.Set(Id, "observation", obs);
        }

        double ForkFrequency(LabWorld w, double fallback)
        {
            var fork = w.OfType("tuning_fork").FirstOrDefault();
            if (fork != null) return w.Num(fork.Id, "frequency", fallback);
            var gen = w.OfType("signal_generator").FirstOrDefault(g => w.Bool(g.Id, "on"));
            return gen != null ? w.Num(gen.Id, "setting", fallback) : fallback;
        }

        void Collide(LabWorld w)
        {
            double mA = w.Num(Id, "massA", 0.2), mB = w.Num(Id, "massB", 0.2), u = w.Num(Id, "setting", 0.5);
            if (mA > 10) mA /= 1000; if (mB > 10) mB /= 1000;
            double vA, vB;
            if ((w.Str(Id, "type") ?? "elastic") == "sticky") { vA = vB = mA * u / (mA + mB); }
            else { vA = (mA - mB) / (mA + mB) * u; vB = 2 * mA / (mA + mB) * u; }
            w.Set(Id, "reading", Math.Round(vA, 3)); w.Set(Id, "reading2", Math.Round(vB, 3));
            w.Set(Id, "display", $"after: A {vA:0.00} m/s, B {vB:0.00} m/s");
            w.Set(Id, "observation", $"Momentum before {mA * u:0.000} kg m/s, after {mA * vA + mB * vB:0.000} kg m/s — conserved.");
            w.Emit("observe", Id, w.Str(Id, "observation"));
        }

        double SourceRate(LabWorld w)
        {
            var src = w.OfType("radioactive_source").FirstOrDefault();
            if (src == null) return 0;
            string iso = w.Str(src.Id, "isotope") ?? "Sr-90";
            double d = Math.Max(1, w.Num(src.Id, "setting", 5));
            var absorber = w.OfType("absorber_set").FirstOrDefault(a => w.Str(a.Id, "placedIn") != null);
            string mat = absorber != null ? w.Str(absorber.Id, "material") ?? w.Spec(absorber.Id)?.InitString("material", "paper") ?? "paper" : "none";
            double transmit;
            switch (iso)
            {
                case "Am-241": // alpha: a few cm of air or a sheet of paper stops it
                    transmit = d > 5 ? 0 : mat == "none" ? 1 : 0; return 180 * transmit / (d * d);
                case "Co-60": // gamma: inverse square; lead halves it every ~1.2 cm
                    double lead = mat == "pb5" ? 0.5 : mat == "pb25" ? 2.5 : 0;
                    transmit = Math.Pow(0.5, lead / 1.2) * (mat.StartsWith("al") ? 0.97 : 1); return 60 * transmit / (d * d) * 25 / 25;
                default: // Sr-90 beta: stopped by ~3 mm aluminium
                    transmit = mat == "none" || mat == "paper" ? 1 : mat == "al1" ? 0.35 : 0; return 350 * transmit / (d * d);
            }
        }
        static double Poisson(LabWorld w, double mean)
        {
            if (mean <= 0) return 0;
            if (mean > 30) return Math.Max(0, Math.Round(mean + InventoryLogics.Gauss(w, Math.Sqrt(mean))));
            double L = Math.Exp(-mean), p = 1; int k = 0;
            do { k++; p *= w.Rng.NextDouble(); } while (p > L);
            return k - 1;
        }

        double lastElectrolysisS;
        void Electrolysis(LabWorld w, double I, double el, ref double r, ref double r2, ref string disp, ref string obs)
        {
            const double F = 96485;
            // Charge passed so far, Q = I t (real time). It is kept after switching off so the gases can be
            // measured; switching on again starts a new run.
            if (el < lastElectrolysisS - 1e-9) w.SetExact(Id, "chargeC", 0, 2);
            if (w.Bool(Id, "running") && el > lastElectrolysisS) w.SetExact(Id, "chargeC", w.Exact(Id, "chargeC") + I * (el - lastElectrolysisS), 2);
            lastElectrolysisS = el;
            double Q = w.Exact(Id, "chargeC");
            double mol = Q / F;
            string e = w.Str(Id, "electrolyte") ?? "H2SO4";
            switch (e)
            {
                case "brine": r = mol / 2 * 24000; r2 = mol / 2 * 24000 * 0.6; obs = "Hydrogen at the cathode (−); chlorine at the anode (+) — it bleaches damp litmus. Some chlorine dissolves."; disp = $"H₂ {r:0.0} cm³ · Cl₂ {r2:0.0} cm³"; break;
                case "CuSO4_C": r = mol / 2 * 63.5; r2 = mol / 4 * 24000; obs = "Pink copper coats the cathode; oxygen bubbles at the anode; the blue colour fades."; disp = $"Cu +{r:0.000} g · O₂ {r2:0.0} cm³"; break;
                case "CuSO4_Cu": r = mol / 2 * 63.5; r2 = -r; obs = "Copper anode dissolves, cathode gains the same mass (copper purification); the blue colour stays."; disp = $"cathode +{r:0.000} g · anode {r2:0.000} g"; break;
                case "KI": r = mol / 2 * 24000; r2 = mol / 2 * 254; obs = "Hydrogen at the cathode; brown iodine forms round the anode."; disp = $"H₂ {r:0.0} cm³ · I₂ {r2:0.000} g"; break;
                default: r = mol / 2 * 24000; r2 = mol / 4 * 24000; obs = "Hydrogen at the cathode (−) and oxygen at the anode (+): twice as much hydrogen."; disp = $"H₂ {r:0.0} cm³ · O₂ {r2:0.0} cm³"; break;
            }
            r = Math.Round(r, 3); r2 = Math.Round(r2, 3);
            if (!w.Bool(Id, "running") && Q == 0) obs = "Switch on to pass a current (Q = I t; moles = Q / nF).";
            else obs += $" Charge passed: {Q:0.#} C.";
        }

        static (string, double)[] RfValues(string sample, string solvent)
        {
            double k = solvent == "ethanol" ? 1.15 : solvent == "propanone" ? 1.3 : 1;
            switch (sample)
            {
                case "black_ink": return new[] { ("blue", 0.78 * k), ("red", 0.52 * k), ("yellow", 0.31 * k) }.Select(p => (p.Item1, Math.Min(0.95, p.Item2))).ToArray();
                case "food_dye": return new[] { ("E133 blue", Math.Min(0.95, 0.62 * k)), ("E102 yellow", Math.Min(0.95, 0.45 * k)) };
                case "leaf": return solvent == "water" ? new[] { ("pigments stay on the start line", 0.02) } : new[] { ("carotene (orange)", 0.95), ("xanthophyll (yellow)", 0.71), ("chlorophyll a (blue-green)", 0.45), ("chlorophyll b (yellow-green)", 0.33) };
                case "red_dye": return new[] { ("E129 red", Math.Min(0.95, 0.58 * k)) };
                case "amino": return solvent == "water" ? new[] { ("glycine", 0.26), ("alanine", 0.38), ("leucine", 0.73) } : new[] { ("glycine", 0.2), ("alanine", 0.3), ("leucine", 0.62) };
                default: return new (string, double)[0];
            }
        }

        static (double, double) MeltRange(string s) => s switch
        {
            "stearic" => (69.0, 69.8), "benzoic" => (122.0, 122.6), "benzoic_impure" => (114.0, 119.5), "aspirin" => (135.0, 136.0),
            "aspirin_impure" => (127.0, 132.5), "urea" => (132.7, 133.5), "naphthalene" => (80.0, 80.6), _ => (100.0, 101.0),
        };

        void Quadrat(LabWorld w)
        {
            string h = w.Str(Id, "habitat") ?? "field";
            (string, double)[] sp = h == "shade" ? new[] { ("moss", 9.0), ("ivy", 3.0), ("daisy", 0.4) } : h == "path" ? new[] { ("plantain", 5.0), ("daisy", 1.5), ("grass", 2.0) } : new[] { ("daisy", 6.0), ("dandelion", 2.5), ("clover", 4.0) };
            var counts = sp.Select(x => (x.Item1, Poisson(w, x.Item2))).ToList();
            w.Set(Id, "reading", counts[0].Item2); w.Set(Id, "reading2", counts[1].Item2);
            string text = string.Join(", ", counts.Select(c => $"{c.Item2:0} {c.Item1}"));
            w.Set(Id, "display", text); w.Set(Id, "observation", $"Quadrat (0.25 m²): {text}. Throw it at random several times and find the mean.");
            w.Emit("observe", Id, w.Str(Id, "observation"));
        }

        void BloodType(LabWorld w)
        {
            string g = w.Str(Id, "group") ?? "A+";
            bool a = g.StartsWith("A"), b = g.Contains("B"), d = g.EndsWith("+");
            string res = $"anti-A: {(a ? "clumps" : "no clumping")} · anti-B: {(b ? "clumps" : "no clumping")} · anti-D: {(d ? "clumps" : "no clumping")}";
            w.Set(Id, "display", res);
            w.Set(Id, "observation", res + $" → group {g}.");
            w.Emit("observe", Id, res);
        }
    }
}
