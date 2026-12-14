// ECH Labs — the nursing skills lab: a patient whose vital signs follow a clinical
// scenario and respond to care (oxygen, fluids, medicines, CPR, defibrillation), and the
// clinical equipment used to assess and treat them. Pure C#; time runs at
// Inventory.MinutesPerSecond clinical minutes per real second.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace ECHLabs.Core
{
    /// <summary>Medicines in the store (strength in mg/mL; units/mL for insulin).</summary>
    public static class Drugs
    {
        public sealed class Drug { public string Id, Name, Routes; public double MgPerMl, MaxSingleMg; public bool Controlled; }
        static readonly Dictionary<string, Drug> all = new Dictionary<string, Drug>();
        static void D(string id, string name, double mgPerMl, string routes, double maxMg, bool controlled = false) => all[id] = new Drug { Id = id, Name = name, MgPerMl = mgPerMl, Routes = routes, MaxSingleMg = maxMg, Controlled = controlled };
        static Drugs()
        {
            D("paracetamol_oral", "Paracetamol oral suspension", 24, "PO", 1000);
            D("paracetamol_iv", "Paracetamol IV", 10, "IV", 1000);
            D("amoxicillin_oral", "Amoxicillin suspension", 50, "PO", 1000);
            D("ceftriaxone", "Ceftriaxone", 100, "IV IM", 2000);
            D("gentamicin", "Gentamicin", 40, "IV IM", 560);
            D("insulin", "Insulin (soluble)", 100, "SC IV", 20); // units
            D("dextrose50", "Dextrose 50%", 500, "IV", 25000);
            D("morphine", "Morphine", 10, "IV IM SC", 10, true);
            D("ondansetron", "Ondansetron", 2, "IV IM", 8);
            D("adrenaline", "Adrenaline 1:1000", 1, "IM", 0.5);
            D("furosemide", "Furosemide", 10, "IV IM", 80);
            D("salbutamol_neb", "Salbutamol nebules", 1, "INH", 5);
            D("saline_flush", "Sodium chloride 0.9% flush", 9, "IV", 1e9);
            D("vitamin_k", "Vitamin K", 2, "IM", 1);
            D("oxytocin", "Oxytocin", 10, "IM IV", 10); // IU
            D("ors", "Oral rehydration solution", 1, "PO", 1e9);
        }
        public static Drug Get(string id) => id != null && all.TryGetValue(id, out var d) ? d : null;
        public static string Unit(string id) => id == "insulin" ? "units" : id == "oxytocin" ? "IU" : "mg";
    }

    /// <summary>The patient (high-fidelity manikin) and their physiology.</summary>
    public sealed class PatientLogic : StaticLogic
    {
        readonly InventoryItem it;
        public PatientLogic(InventoryItem it) { this.it = it; }

        sealed class Targets { public double Hr, Sbp, Dbp, Rr, Spo2, Temp, Glucose, Pain; public string Avpu = "A"; }

        string condition;
        double tMin; // clinical minutes since the start
        readonly Dictionary<string, double> given = new Dictionary<string, double>(); // drug → total dose
        readonly Dictionary<string, double> givenAt = new Dictionary<string, double>();
        double shocks, goodCprMin, breaths, lastCompressionMin;
        bool rosc;

        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            condition = InventoryLogics.InitStr(spec, it, "condition", "healthy");
            w.Set(Id, "condition", condition);
            w.Set(Id, "name", InventoryLogics.InitStr(spec, it, "name", "Patient"));
            w.Set(Id, "weightKg", InventoryLogics.InitNum(spec, it, "weightKg", 68));
            w.Set(Id, "heightCm", InventoryLogics.InitNum(spec, it, "heightCm", 170));
            var t = Baseline(condition);
            w.Set(Id, "hr", t.Hr); w.Set(Id, "sbp", t.Sbp); w.Set(Id, "dbp", t.Dbp); w.Set(Id, "rr", t.Rr); w.Set(Id, "spo2", t.Spo2);
            w.Set(Id, "tempC", t.Temp); w.Set(Id, "glucose", t.Glucose); w.Set(Id, "pain", t.Pain); w.Set(Id, "avpu", t.Avpu);
            w.Set(Id, "headUpDeg", 30.0); w.Set(Id, "o2Lpm", 0.0); w.Set(Id, "fio2", 21.0); w.Set(Id, "fluidInMl", 0.0); w.Set(Id, "urineMl", 0.0);
            w.Set(Id, "woundState", condition == "post_op" ? "dressing dry and intact; wound edges together" : "none");
            w.Set(Id, "rhythm", condition == "cardiac_arrest" ? "VF" : "sinus");
            w.Set(Id, "compressions", 0.0); w.Set(Id, "cprRate", 0.0);
            w.Set(Id, "ivAccess", false); w.Set(Id, "airway", condition == "cardiac_arrest" ? "closed" : "open");
            w.Set(Id, "peakFlow", condition == "asthma" ? 170.0 : condition == "hypoxia" ? 220.0 : 480.0);
            w.Set(Id, "touched", false);
            Publish(w);
        }

        static Targets Baseline(string c)
        {
            switch (c)
            {
                case "fever": return new Targets { Hr = 104, Sbp = 118, Dbp = 72, Rr = 20, Spo2 = 96, Temp = 38.9, Glucose = 6.1, Pain = 3 };
                case "sepsis": return new Targets { Hr = 118, Sbp = 94, Dbp = 56, Rr = 24, Spo2 = 93, Temp = 39.2, Glucose = 7.8, Pain = 4, Avpu = "C" };
                case "hypoxia": return new Targets { Hr = 98, Sbp = 138, Dbp = 84, Rr = 24, Spo2 = 86, Temp = 37.1, Glucose = 6.0, Pain = 1 };
                case "asthma": return new Targets { Hr = 112, Sbp = 128, Dbp = 80, Rr = 28, Spo2 = 92, Temp = 36.9, Glucose = 6.2, Pain = 2 };
                case "hypoglycaemia": return new Targets { Hr = 102, Sbp = 124, Dbp = 78, Rr = 18, Spo2 = 97, Temp = 36.4, Glucose = 2.6, Pain = 0, Avpu = "C" };
                case "hyperglycaemia": return new Targets { Hr = 110, Sbp = 104, Dbp = 64, Rr = 26, Spo2 = 97, Temp = 37.2, Glucose = 22.4, Pain = 3 };
                case "dehydration": return new Targets { Hr = 118, Sbp = 96, Dbp = 60, Rr = 20, Spo2 = 97, Temp = 37.4, Glucose = 5.4, Pain = 2 };
                case "hypertension": return new Targets { Hr = 84, Sbp = 172, Dbp = 104, Rr = 16, Spo2 = 97, Temp = 36.8, Glucose = 5.9, Pain = 4 };
                case "post_op": return new Targets { Hr = 98, Sbp = 142, Dbp = 86, Rr = 20, Spo2 = 95, Temp = 37.6, Glucose = 6.8, Pain = 7 };
                case "haemorrhage": return new Targets { Hr = 124, Sbp = 88, Dbp = 52, Rr = 24, Spo2 = 95, Temp = 36.4, Glucose = 5.8, Pain = 5 };
                case "cardiac_arrest": return new Targets { Hr = 0, Sbp = 0, Dbp = 0, Rr = 0, Spo2 = 0, Temp = 36.2, Glucose = 6.0, Pain = 0, Avpu = "U" };
                default: return new Targets { Hr = 76, Sbp = 122, Dbp = 78, Rr = 15, Spo2 = 98, Temp = 36.8, Glucose = 5.6, Pain = 0 };
            }
        }

        public override bool Apply(Intent i, LabWorld w)
        {
            switch (i.Type)
            {
                case IntentType.Rotate: w.Set(Id, "headUpDeg", Math.Round(Math.Min(Math.Max(i.Value ?? 45, 0), 90))); return true;
                case IntentType.Inspect:
                case IntentType.Select:
                    w.Set(Id, "touched", true);
                    if (i.Type == IntentType.Inspect) w.Emit("observe", Id, Look(w));
                    return true;
            }
            return base.Apply(i, w);
        }

        /// <summary>What you see and hear at the bedside (the "end of the bed" assessment).</summary>
        public string Look(LabWorld w)
        {
            string name = w.Str(Id, "name") ?? "The patient";
            if (w.Str(Id, "rhythm") != "sinus") return $"{name} is unresponsive and not breathing normally. Shout for help, start CPR and get the AED.";
            string avpu = w.Str(Id, "avpu");
            var parts = new List<string>();
            parts.Add(avpu == "A" ? "alert and talking" : avpu == "C" ? "newly confused" : avpu == "V" ? "responds only to voice" : avpu == "P" ? "responds only to pain" : "unresponsive");
            double rr = w.Num(Id, "rr"), spo2 = w.Num(Id, "spo2"), temp = w.Num(Id, "tempC"), glucose = w.Num(Id, "glucose");
            if (rr >= 25) parts.Add("breathing fast, using neck muscles");
            if (condition == "asthma" && rr > 20) parts.Add("audible wheeze, can't finish sentences");
            if (spo2 < 90) parts.Add("lips look bluish");
            if (temp >= 38.5) parts.Add("hot and flushed, shivering");
            if (glucose < 3.5) parts.Add("pale, sweaty and shaky");
            if (glucose > 15) parts.Add("very thirsty, breath smells of pear drops");
            if (condition == "dehydration" || condition == "haemorrhage") parts.Add("cool peripheries, capillary refill 4 s");
            if (condition == "haemorrhage") parts.Add("heavy bleeding on the pads");
            if (w.Num(Id, "pain") >= 6) parts.Add($"in pain (scores it {w.Num(Id, "pain"):0}/10)");
            return $"{name}: " + string.Join("; ", parts) + ".";
        }

        /// <summary>A medicine reaches the patient.</summary>
        public bool Give(LabWorld w, string drug, double dose, string route, string from)
        {
            var d = Drugs.Get(drug);
            if (d == null) { w.Emit("info", from, "That medicine is not recognised."); return false; }
            if ((route == "IV") && !w.Bool(Id, "ivAccess")) { w.Emit("hazard", from, "No IV access — insert a cannula before giving anything intravenously."); return false; }
            if (!d.Routes.Split(' ').Contains(route)) w.Emit("hazard", from, $"Wrong route! {d.Name} must not be given {route} (it is given {d.Routes.Replace(" ", " or ")}).");
            given[drug] = (given.TryGetValue(drug, out var g) ? g : 0) + dose;
            givenAt[drug] = tMin;
            if (given[drug] > d.MaxSingleMg * 1.05) w.Emit("hazard", from, $"Overdose! {given[drug]:0.##} {Drugs.Unit(drug)} of {d.Name} is more than the maximum single dose ({d.MaxSingleMg:0.##} {Drugs.Unit(drug)}).");
            w.Emit("care", Id, $"{dose:0.##} {Drugs.Unit(drug)} {d.Name} given {route}.");
            w.Set(Id, "lastDrug", drug);
            return true;
        }
        double Given(string drug) => given.TryGetValue(drug, out var g) ? g : 0;
        double MinsSince(string drug) => givenAt.TryGetValue(drug, out var t) ? tMin - t : double.PositiveInfinity;

        public void Shock(LabWorld w, string from)
        {
            if (w.Str(Id, "rhythm") != "VF") { w.Emit("hazard", from, "No shock advised — the rhythm is not shockable. Continue CPR."); return; }
            shocks++;
            w.Emit("care", Id, "Shock delivered. Restart CPR immediately: 30 compressions to 2 breaths.");
            // ROSC depends on the CPR before the shock: good compressions (100–120/min) keep the heart muscle
            // oxygenated. After poor CPR a shock rarely works, however many are given.
            bool works = goodCprMin >= 1.5 || (shocks >= 2 && goodCprMin >= 0.75 && w.Rng.NextDouble() < 0.5);
            if (works) { rosc = true; w.Set(Id, "rhythm", "sinus"); w.Emit("observe", Id, "Return of spontaneous circulation! A pulse and breathing — reassess with ABCDE."); }
            else w.Emit("observe", Id, "Still in VF. Continue good CPR for 2 minutes (100–120 a minute, 5–6 cm deep), then re-analyse.");
        }
        public void Breath(LabWorld w) { breaths++; if (w.Str(Id, "airway") != "open") w.Emit("hazard", Id, "The chest did not rise — open the airway (head tilt, chin lift or an airway adjunct)."); }

        public override void Tick(double dt, LabWorld w)
        {
            double dm = dt * Inventory.MinutesPerSecond;
            tMin += dm;
            var t = Baseline(condition);

            // ── Oxygen delivery: cylinder (flow) + mask/cannula on the patient.
            double lpm = 0, fio2 = 21;
            var cylinder = w.Definition.Equipment.FirstOrDefault(e => Inventory.KindOf(e.Type) == "oxygen" && w.Bool(e.Id, "on") && (w.Str(e.Id, "in") == Id || w.Str(e.Id, "in") != null && w.Str(w.Str(e.Id, "in"), "in") == Id));
            var mask = w.Definition.Equipment.FirstOrDefault(e => Inventory.KindOf(e.Type) == "o2" && w.Str(e.Id, "in") == Id);
            if (cylinder != null)
            {
                lpm = w.Num(cylinder.Id, "setting");
                var mi = mask != null ? Inventory.Get(mask.Type) : null;
                double max = mi?.SimNumber("maxLpm", 4) ?? 2, per = mi?.SimNumber("fio2Per", 3) ?? 1.5;
                fio2 = Math.Min(mask?.Type == "non_rebreather" ? 90 : 60, 21 + per * Math.Min(lpm, max));
                if (mask == null) fio2 = 21 + 0.5 * lpm; // tubing just blowing near the face
            }
            w.Set(Id, "o2Lpm", lpm); w.Set(Id, "fio2", Math.Round(fio2));

            // ── Fluids in (bags running into this patient).
            double fluids = w.Num(Id, "fluidInMl");

            // ── Cardiac arrest: CPR and defibrillation.
            if (w.Str(Id, "rhythm") != "sinus")
            {
                var cpr = w.Definition.Equipment.FirstOrDefault(e => Inventory.KindOf(e.Type) == "cpr" && w.Bool(e.Id, "on") && w.Str(e.Id, "in") == Id);
                double rate = cpr != null ? w.Num(cpr.Id, "setting") : 0;
                w.Set(Id, "cprRate", rate);
                if (rate > 0) { w.Set(Id, "compressions", w.Num(Id, "compressions") + rate * dm); lastCompressionMin = tMin; }
                if (rate >= 100 && rate <= 120) goodCprMin += dm;
                foreach (var key in new[] { "hr", "sbp", "dbp", "rr", "spo2" }) w.Set(Id, key, 0.0);
                w.Set(Id, "avpu", "U");
                w.Set(Id, "spo2", rate >= 100 && rate <= 120 ? 72.0 : 0.0); // only during good CPR
                if (rate > 0 && (rate < 100 || rate > 120)) w.Set(Id, "observation", rate < 100 ? "Push faster: 100–120 compressions a minute." : "Slow down a little: 100–120 a minute.");
                Publish(w);
                return;
            }
            if (rosc) { t = new Targets { Hr = 96, Sbp = 98, Dbp = 60, Rr = 12, Spo2 = 94, Temp = 36.2, Glucose = 8.0, Pain = 0, Avpu = tMin - lastCompressionMin > 5 ? "V" : "P" }; }

            // ── How treatment moves the targets.
            double severity = 1; // deterioration without treatment (sepsis, haemorrhage)
            switch (condition)
            {
                case "sepsis":
                    {
                        bool abx = Given("ceftriaxone") > 0 || Given("gentamicin") > 0;
                        double fl = Math.Min(1, fluids / 1000);
                        severity = Math.Max(0.2, 1 + Math.Min(tMin, 60) / 60 * 0.6 - fl * 0.8 - (abx ? 0.4 : 0));
                        t.Hr = 90 + 28 * severity; t.Sbp = 120 - 26 * severity; t.Dbp = 75 - 19 * severity; t.Rr = 16 + 8 * severity;
                        t.Temp = abx && MinsSince("ceftriaxone") > 30 ? 38.0 : 39.2; t.Avpu = severity > 1.1 ? "C" : "A";
                        break;
                    }
                case "haemorrhage":
                    {
                        bool oxy = Given("oxytocin") > 0;
                        double fl = Math.Min(1, fluids / 1500);
                        severity = Math.Max(0.15, 1 + (oxy ? 0 : Math.Min(tMin, 40) / 40 * 0.8) - fl * 0.7 - (oxy ? 0.3 : 0));
                        t.Hr = 85 + 39 * severity; t.Sbp = 122 - 34 * severity; t.Dbp = 76 - 24 * severity; t.Rr = 16 + 8 * severity;
                        t.Avpu = severity > 1.4 ? "C" : "A";
                        break;
                    }
                case "hypoglycaemia":
                    if (Given("dextrose50") > 0 || Given("ors") > 0) { t.Glucose = 7.2; t.Hr = 86; t.Avpu = "A"; }
                    break;
                case "hyperglycaemia":
                    {
                        double ins = Given("insulin");
                        t.Glucose = Math.Max(8, 22.4 - ins * 0.9 - Math.Min(fluids / 1000, 2) * 1.5);
                        t.Rr = t.Glucose > 15 ? 26 : 18; t.Hr = 110 - Math.Min(fluids / 1000, 1) * 18; t.Sbp = 104 + Math.Min(fluids / 1000, 1) * 14;
                        if (ins > 0 && t.Glucose < 10 && Given("dextrose50") <= 0) t.Glucose = Math.Max(t.Glucose, 8);
                        break;
                    }
                case "dehydration":
                    {
                        double fl = Math.Min(1, (fluids + Given("ors") * 1) / 1000);
                        t.Hr = 118 - 30 * fl; t.Sbp = 96 + 24 * fl; t.Dbp = 60 + 14 * fl;
                        break;
                    }
                case "asthma":
                    {
                        double salb = Given("salbutamol_neb") + Given("salbutamol_inh");
                        if (salb > 0) { t.Rr = 19; t.Spo2 = 97; t.Hr = 118; w.Set(Id, "peakFlow", Math.Min(380, w.Num(Id, "peakFlow") + 40 * dm)); }
                        break;
                    }
                case "hypoxia":
                    break;
                case "post_op":
                case "fever":
                    if (Given("paracetamol_oral") + Given("paracetamol_iv") > 0) { t.Temp = Math.Min(t.Temp, 37.4); t.Pain = Math.Max(0, t.Pain - 3); t.Hr -= 8; }
                    if (Given("morphine") > 0) { t.Pain = Math.Max(1, t.Pain - 5); t.Rr -= Given("morphine") > 10 ? 10 : 3; t.Hr -= 10; t.Sbp -= 10; if (Given("morphine") > 10) t.Avpu = "V"; }
                    break;
                case "hypertension":
                    if (Given("furosemide") > 0) { t.Sbp = 150; t.Dbp = 92; }
                    break;
            }
            // Oxygen: raises saturation towards what the lungs allow; in COPD too much oxygen causes CO₂ retention.
            double lungMax = condition == "hypoxia" ? 97 : condition == "asthma" ? (t.Spo2 >= 97 ? 99 : 96) : condition == "sepsis" ? 98 : 99;
            if (fio2 > 21) t.Spo2 = Math.Min(lungMax, t.Spo2 + (fio2 - 21) * (condition == "hypoxia" ? 0.35 : 0.25));
            if (condition == "hypoxia" && w.Num(Id, "spo2") > 94 && fio2 > 35) { t.Rr = 12; t.Avpu = "V"; if (w.Str(Id, "avpu") == "A") w.Emit("hazard", Id, "Too much oxygen for this COPD patient: target SpO₂ is 88–92%. They are becoming drowsy (CO₂ retention)."); }
            // Sitting up helps breathing.
            if ((condition == "asthma" || condition == "hypoxia") && w.Num(Id, "headUpDeg") >= 45) t.Rr -= 2;
            // Postural hypotension: a fluid-depleted patient sat upright drops their BP and the heart speeds up;
            // lying flat helps. Healthy patients compensate.
            if (condition == "dehydration" || condition == "haemorrhage" || condition == "sepsis")
            {
                double up = Math.Min(1, Math.Max(0, (w.Num(Id, "headUpDeg") - 30) / 60));
                double deficit = condition == "dehydration" ? 1 - Math.Min(1, (fluids + Given("ors")) / 1000) : Math.Max(0, Math.Min(1.5, severity));
                t.Sbp -= 22 * up * deficit; t.Dbp -= 10 * up * deficit; t.Hr += 16 * up * deficit;
                if (up > 0.5 && deficit > 0.4 && w.Num(Id, "sbp") < 95 && !w.Bool(Id, "dizzy")) { w.Set(Id, "dizzy", true); w.Emit("observe", Id, "\"I feel dizzy…\" — sitting up has made the blood pressure fall. Lie them flat."); }
                if (up < 0.2) w.Set(Id, "dizzy", false);
            }

            // ── Vital signs drift towards the targets (minutes), with a little noise.
            double k = Math.Min(1, 0.35 * dm);
            void Move(string key, double target, double sd, int dec)
            {
                double v = w.Exact(Id, key);
                v += (target - v) * k + InventoryLogics.Gauss(w, sd) * Math.Sqrt(Math.Min(dm, 1));
                w.SetExact(Id, key, v, dec);
            }
            Move("hr", t.Hr, 0.8, 0); Move("sbp", t.Sbp, 1.0, 0); Move("dbp", t.Dbp, 0.7, 0); Move("rr", t.Rr, 0.3, 0);
            Move("spo2", Math.Min(100, t.Spo2), 0.25, 0); Move("tempC", t.Temp, 0.02, 1); Move("glucose", t.Glucose, 0.03, 1); Move("pain", t.Pain, 0, 0);
            w.Set(Id, "avpu", t.Avpu);
            // Kidneys: urine output follows perfusion (mL/kg/h).
            double perf = Math.Max(0, (w.Num(Id, "sbp") - 70) / 50);
            w.SetExact(Id, "urineMl", w.Exact(Id, "urineMl") + w.Num(Id, "weightKg", 68) * 0.9 * Math.Min(1.2, perf) * dm / 60, 1);
            Publish(w);
        }

        /// <summary>NEWS2 (Royal College of Physicians, 2017), SpO₂ scale 1.</summary>
        public static int News2(double rr, double spo2, bool onO2, double sbp, double hr, string avpu, double temp)
        {
            int s = 0;
            s += rr <= 8 ? 3 : rr <= 11 ? 1 : rr <= 20 ? 0 : rr <= 24 ? 2 : 3;
            s += spo2 <= 91 ? 3 : spo2 <= 93 ? 2 : spo2 <= 95 ? 1 : 0;
            s += onO2 ? 2 : 0;
            s += sbp <= 90 ? 3 : sbp <= 100 ? 2 : sbp <= 110 ? 1 : sbp <= 219 ? 0 : 3;
            s += hr <= 40 ? 3 : hr <= 50 ? 1 : hr <= 90 ? 0 : hr <= 110 ? 1 : hr <= 130 ? 2 : 3;
            s += avpu == "A" ? 0 : 3;
            s += temp <= 35.0 ? 3 : temp <= 36.0 ? 1 : temp <= 38.0 ? 0 : temp <= 39.0 ? 1 : 2;
            return s;
        }

        void Publish(LabWorld w)
        {
            bool arrest = w.Str(Id, "rhythm") != "sinus";
            int news = arrest ? 20 : News2(w.Num(Id, "rr"), w.Num(Id, "spo2"), w.Num(Id, "fio2") > 21, w.Num(Id, "sbp"), w.Num(Id, "hr"), w.Str(Id, "avpu") ?? "A", w.Num(Id, "tempC"));
            w.Set(Id, "news2", (double)news);
            // Ward time runs faster than real time; say so on the monitor.
            w.Set(Id, "clock", $"Ward time {Math.Floor(tMin / 60):0}:{tMin % 60:00} (fast: 1 s = 1 min)");
            w.Set(Id, "display", arrest ? $"{w.Str(Id, "rhythm")} — NO PULSE" : $"HR {w.Num(Id, "hr"):0}  BP {w.Num(Id, "sbp"):0}/{w.Num(Id, "dbp"):0}  SpO₂ {w.Num(Id, "spo2"):0}%  RR {w.Num(Id, "rr"):0}");
            if (!arrest) w.Set(Id, "observation", news >= 7 ? "NEWS2 7+: emergency response — call the team now." : news >= 5 ? "NEWS2 5–6: urgent review by a doctor." : news >= 1 ? "NEWS2 1–4: ward-based response; observe more often." : "NEWS2 0: routine observations.");
        }
    }

    /// <summary>Assessment tools and procedures done on the patient (Connect = use on).</summary>
    public sealed class ClinicalLogic : StaticLogic
    {
        readonly InventoryItem it;
        double since;
        public ClinicalLogic(InventoryItem it) { this.it = it; }
        string Kind => it.Kind;

        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "connected", false); w.Set(Id, "in", null); w.Set(Id, "on", false);
            w.Set(Id, "reading", 0.0); w.Set(Id, "reading2", 0.0); w.Set(Id, "display", ""); w.Set(Id, "observation", "");
            w.Set(Id, "used", false);
        }
        /// <summary>Seconds a measurement takes (BP cuff inflating, counting breaths for a minute…).</summary>
        double Delay => Kind switch { "bp" => it.SimBool("manual") ? 25 : 15, "rr" => 15, "temperature" => it.Type == "tympanic_thermometer" ? 2 : 10, "spo2" => 4, "glucose" => 5, "peak_flow" => 3, _ => 0.5 };

        public override bool Apply(Intent i, LabWorld w)
        {
            switch (i.Type)
            {
                case IntentType.Connect:
                    {
                        if (i.Into == null) return false;
                        var patient = w.Logic.TryGetValue(i.Into, out var l) ? l as PatientLogic : null;
                        if (patient == null && Kind != "urinalysis") { w.Emit("info", Id, "Use it on the patient."); return false; }
                        w.Set(Id, "in", i.Into); w.Set(Id, "connected", true); since = 0;
                        w.Set(i.Into, "touched", true);
                        if (it.SimBool("sharp")) w.Set(Id, "used", true);
                        OnApplied(w, i.Into, patient);
                        return true;
                    }
                case IntentType.Release: w.Set(Id, "in", null); w.Set(Id, "connected", false); if (Kind == "tourniquet") w.Set(Id, "on", false); return true;
                case IntentType.Grab:
                    // A glucometer keeps the meter: only its used lancet goes in the bin.
                    if (Kind == "glucose" && i.Into != null && w.Logic.TryGetValue(i.Into, out var bl) && bl is DisposalLogic lancetBin) { lancetBin.Receive(w, Id); w.Emit("care", Id, "Used lancet discarded."); return true; }
                    w.Set(Id, "placedIn", i.Into); return true; // e.g. the cannula's needle into the sharps bin
                case IntentType.Toggle: w.Set(Id, "on", !w.Bool(Id, "on")); return true;
            }
            return base.Apply(i, w);
        }

        void OnApplied(LabWorld w, string p, PatientLogic patient)
        {
            string msg = null;
            switch (Kind)
            {
                case "cannula":
                    {
                        var tq = w.Definition.Equipment.FirstOrDefault(e => Inventory.KindOf(e.Type) == "tourniquet" && w.Str(e.Id, "in") == p);
                        w.Set(p, "ivAccess", true);
                        msg = tq == null ? "Cannula in — next time apply a tourniquet first to find the vein." : "Flashback seen: the cannula is in the vein. Release the tourniquet, flush with saline and secure it.";
                        break;
                    }
                case "tourniquet": w.Set(Id, "on", true); msg = "Tourniquet on — the veins fill. Release it within a minute."; break;
                case "o2": msg = "Mask/cannula on the patient. Set the flow on the oxygen cylinder."; break;
                case "inhaler":
                    patient?.Give(w, "salbutamol_inh", 0.1, "INH", Id);
                    msg = "One puff into the spacer, five slow breaths."; break;
                case "bvm": patient?.Breath(w); msg = "Two rescue breaths — watch the chest rise."; break;
                case "airway": w.Set(p, "airway", "open"); msg = "Oropharyngeal airway in: the airway is open."; break;
                case "dressing": w.Set(p, "woundState", "cleaned and covered with a sterile dressing (aseptic technique)"); msg = "New sterile dressing on."; break;
                case "cleanse": w.Set(p, "woundState", "irrigated with sterile saline; clean, pink granulation tissue"); msg = "Wound irrigated."; break;
                case "sutures": w.Set(p, "woundState", "alternate sutures removed; wound edges stay together"); msg = "Sutures removed."; break;
                case "bandage": msg = "Bandage applied, spiral, half-overlapping. Check the fingers/toes stay pink and warm."; break;
                case "catheter": w.Set(Id, "on", true); msg = "Catheter draining. Measure the urine every hour."; break;
                case "ng": msg = "Aspirate tested: pH 4.5 — the tube is in the stomach. Safe to use."; break;
            }
            if (msg != null) { w.Set(Id, "observation", msg); w.Emit("care", Id, msg); }
        }

        public override void Tick(double dt, LabWorld w)
        {
            string p = w.Str(Id, "in");
            if (p == null) return;
            since += dt;
            if (since < Delay) { w.Set(Id, "display", "measuring…"); return; }
            double r = 0, r2 = 0; string disp = "", obs = null;
            bool arrest = w.Str(p, "rhythm") != null && w.Str(p, "rhythm") != "sinus";
            string cond = w.Str(p, "condition") ?? "healthy";
            switch (Kind)
            {
                case "temperature": r = w.Num(p, "tempC") + (it.Type == "digital_thermometer_oral" ? -0.2 : 0); disp = $"{r:0.0} °C"; break;
                case "spo2": if (arrest) { disp = "no signal"; obs = "No pulse detected — check the patient!"; break; } r = Math.Round(w.Num(p, "spo2")); r2 = Math.Round(w.Num(p, "hr")); disp = $"SpO₂ {r:0}%  ♥ {r2:0}"; break;
                case "bp":
                    if (arrest) { disp = "Err"; break; }
                    if (it.SimBool("manual"))
                    {
                        // Manual (aneroid + stethoscope): read to the nearest 2 mmHg, with the usual few mmHg of listening error.
                        r = Math.Round((w.Num(p, "sbp") + InventoryLogics.Gauss(w, 3)) / 2) * 2; r2 = Math.Round((w.Num(p, "dbp") + InventoryLogics.Gauss(w, 3)) / 2) * 2;
                        obs = "Manual reading: Korotkoff sounds — systolic at the first tapping sound, diastolic when they disappear.";
                    }
                    else { r = Math.Round(w.Num(p, "sbp") + InventoryLogics.Gauss(w, 1.5)); r2 = Math.Round(w.Num(p, "dbp") + InventoryLogics.Gauss(w, 1.2)); }
                    disp = $"{r:0}/{r2:0} mmHg"; break;
                case "rr": r = Math.Round(w.Num(p, "rr")); disp = $"{r:0} breaths/min"; obs = "Count for a full minute, without telling the patient."; break;
                case "glucose": r = w.Num(p, "glucose"); disp = $"{r:0.0} mmol/L"; obs = r < 4 ? "Hypoglycaemia (< 4 mmol/L): treat now." : r > 11 ? "High — check ketones." : "Normal range 4–7 mmol/L fasting."; break;
                case "ecg": disp = arrest ? w.Str(p, "rhythm") == "VF" ? "VF — chaotic, no QRS" : "asystole" : $"Sinus rhythm {w.Num(p, "hr"):0}/min"; r = arrest ? 0 : w.Num(p, "hr"); break;
                case "peak_flow": r = Math.Round(w.Num(p, "peakFlow") / 10) * 10; r2 = 480; disp = $"{r:0} L/min"; obs = $"{r / r2 * 100:0}% of predicted (480 L/min)." + (r / r2 < 0.5 ? " Under 50%: acute severe asthma." : ""); break;
                case "weight": r = w.Num(p, "weightKg"); disp = $"{r:0.0} kg"; break;
                case "height": r = w.Num(p, "heightCm"); double bmi = w.Num(p, "weightKg") / Math.Pow(r / 100, 2); r2 = Math.Round(bmi, 1); disp = $"{r:0} cm"; obs = $"BMI = {bmi:0.0} kg/m²."; break;
                case "muac":
                    {
                        // MUAC from body build (BMI); children under 120 cm (about 6–59 months) use the child cut-offs.
                        double hM = Math.Max(w.Num(p, "heightCm", 170), 45) / 100, bmiM = w.Num(p, "weightKg", 68) / (hM * hM);
                        bool child = hM < 1.2;
                        r = Math.Round(child ? 14.5 + 0.9 * (bmiM - 16.5) : 0.9 * bmiM + 6.8, 1);
                        disp = $"{r:0.0} cm";
                        obs = child
                            ? (r < 11.5 ? "Red (< 11.5 cm): severe acute malnutrition — refer for treatment." : r < 12.5 ? "Yellow (11.5–12.5 cm): moderate acute malnutrition." : "Green (≥ 12.5 cm): normal for a child.")
                            : (r < 18.5 ? "Red (< 18.5 cm): severe acute malnutrition." : r < 21 ? "Red (18.5–21 cm): moderate acute malnutrition." : r < 23 ? "Yellow (21–23 cm): at risk." : "Green (≥ 23 cm): normal.");
                        break;
                    }
                case "pain": r = Math.Round(w.Num(p, "pain")); disp = $"{r:0}/10"; break;
                case "news2": r = w.Num(p, "news2"); disp = $"NEWS2 = {r:0}"; obs = w.Str(p, "observation"); break;
                case "wound_measure": r = cond == "post_op" ? 8.0 : 0; r2 = cond == "post_op" ? 0.4 : 0; disp = r > 0 ? $"{r:0.0} × {r2:0.0} cm" : "no wound"; break;
                case "pupils": disp = arrest ? "fixed and dilated" : "PEARL 3 mm"; obs = arrest ? "Pupils do not react to light." : "Pupils equal and reactive to light."; break;
                case "auscultation":
                    disp = arrest ? "silent" : cond == "asthma" ? "wheeze" : cond == "hypoxia" ? "crackles + wheeze" : cond == "sepsis" ? "crackles R base" : "clear";
                    obs = arrest ? "No heart or breath sounds." : $"Heart: S1 S2, rate {w.Num(p, "hr"):0}. Chest: {(cond == "asthma" ? "widespread expiratory wheeze" : cond == "hypoxia" ? "coarse crackles and wheeze, reduced air entry" : cond == "sepsis" ? "crackles at the right base (pneumonia?)" : "vesicular breath sounds, no added sounds")}.";
                    break;
                case "ear": obs = cond == "fever" ? "Red, bulging eardrum (otitis media)." : "Pearly grey eardrum, light reflex seen."; disp = "ear"; break;
                case "eye": obs = "Red reflex present; optic disc pink with clear margins."; disp = "eye"; break;
                case "reflex": obs = arrest ? "No reflexes." : "Knee jerk present and equal both sides (2+)."; disp = "2+"; break;
                case "throat": obs = cond == "fever" ? "Red, swollen tonsils with white spots." : "Pink throat, tonsils normal."; disp = "throat"; break;
                case "urinalysis":
                    {
                        string glu = cond == "hyperglycaemia" ? "glucose +++, ketones ++" : "glucose −, ketones −";
                        string inf = cond == "sepsis" ? "leucocytes ++, nitrites +" : "leucocytes −, nitrites −";
                        r = cond == "dehydration" ? 1.030 : 1.015; disp = $"SG {r:0.000}"; obs = $"{glu}; {inf}; protein −; blood −."; break;
                    }
                case "catheter": r = w.Num(p, "urineMl"); disp = $"{r:0} mL"; obs = "Aim for at least 0.5 mL/kg/h."; break;
                case "tourniquet": if (w.Bool(Id, "on") && since > 60 + Delay) obs = "The tourniquet has been on over a minute — release it."; disp = w.Bool(Id, "on") ? $"{since:0} s" : "off"; break;
                default: disp = "done"; break;
            }
            w.Set(Id, "reading", Math.Round(r, 3)); w.Set(Id, "reading2", Math.Round(r2, 3)); w.Set(Id, "display", disp);
            if (obs != null) w.Set(Id, "observation", obs);
        }
    }

    /// <summary>Syringes and medicine cups: hold a measured dose; Connect gives it to the patient.</summary>
    public sealed class SyringeLogic : StaticLogic, ILiquidReceiver
    {
        readonly InventoryItem it;
        public SyringeLogic(InventoryItem it) { this.it = it; }
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "sizeMl", InventoryLogics.InitNum(spec, it, "sizeMl", 5));
            w.Set(Id, "route", InventoryLogics.InitStr(spec, it, "route", it.SimBool("oral") ? "PO" : "IM"));
            w.Set(Id, "drug", null); w.Set(Id, "volumeMl", 0.0); w.Set(Id, "doseMg", 0.0);
            w.Set(Id, "used", false); w.Set(Id, "given", false); w.Set(Id, "in", null); w.Set(Id, "placedIn", null);
            Display(w);
        }
        public void Receive(LabWorld w, string solution, double conc, double volumeMl) { }
        /// <summary>Medicine drawn up into the syringe.</summary>
        public double Draw(LabWorld w, string drug, double mgPerMl, double ml)
        {
            if (w.Bool(Id, "given")) { w.Emit("hazard", Id, "Never reuse a syringe — take a new one."); return 0; }
            string had = w.Str(Id, "drug");
            if (had != null && had != drug) { w.Emit("hazard", Id, "Don't mix two medicines in one syringe."); return 0; }
            double space = w.Num(Id, "sizeMl", 5) - w.Num(Id, "volumeMl");
            ml = Math.Min(ml, space);
            if (ml <= 0) { w.Emit("info", Id, "The syringe is full."); return 0; }
            w.Set(Id, "drug", drug);
            w.Set(Id, "volumeMl", Math.Round(w.Num(Id, "volumeMl") + ml, 2));
            w.Set(Id, "doseMg", Math.Round(w.Num(Id, "volumeMl") * mgPerMl, 2));
            Display(w);
            return ml;
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            switch (i.Type)
            {
                case IntentType.Connect:
                    {
                        if (i.Into == null) return false;
                        if (w.Logic.TryGetValue(i.Into, out var l) && l is DeviceLogic dev && NursingDevices.IsPump(dev.Kind)) { w.Set(Id, "in", i.Into); w.Emit("care", Id, "Syringe loaded into the driver."); return true; }
                        var patient = w.Logic.TryGetValue(i.Into, out var pl) ? pl as PatientLogic : null;
                        if (patient == null) { w.Emit("info", Id, "Give it to the patient."); return false; }
                        string drug = w.Str(Id, "drug");
                        if (drug == null || w.Num(Id, "volumeMl") <= 0) { w.Emit("info", Id, "The syringe is empty — draw up the medicine first."); return false; }
                        if (w.Bool(Id, "given")) { w.Emit("hazard", Id, "This syringe has already been used."); return false; }
                        w.Set(i.Into, "touched", true);
                        string route = it.SimBool("oral") ? "PO" : w.Str(Id, "route") ?? "IM";
                        if (!patient.Give(w, drug, w.Num(Id, "doseMg"), route, Id)) return false;
                        w.Set(Id, "given", true); w.Set(Id, "used", true); w.Set(Id, "in", i.Into); w.Set(i.Into, "touched", true);
                        Display(w);
                        return true;
                    }
                case IntentType.Grab: w.Set(Id, "placedIn", i.Into); if (i.Into != null && w.Logic.TryGetValue(i.Into, out var d) && d is DisposalLogic bin) bin.Receive(w, Id); return true;
                case IntentType.Release: w.Set(Id, "placedIn", null); return true;
                case IntentType.Rotate: w.Set(Id, "volumeMl", Math.Round(Math.Min(Math.Max(i.Value ?? 0, 0), w.Num(Id, "volumeMl")), 2)); Display(w); return true; // expel down to a volume
            }
            return base.Apply(i, w);
        }
        void Display(LabWorld w)
        {
            string drug = w.Str(Id, "drug");
            bool units = it.SimBool("units");
            double v = w.Num(Id, "volumeMl");
            w.Set(Id, "display", drug == null ? "empty" : units ? $"{v * 100:0} units" : $"{v:0.0} mL = {w.Num(Id, "doseMg"):0.##} {Drugs.Unit(drug)}");
        }
    }

    /// <summary>Vials, ampoules and bottles of medicine. Inspect = check the label (5 rights); Pour = draw up.</summary>
    public sealed class MedicineLogic : StaticLogic
    {
        readonly InventoryItem it;
        public MedicineLogic(InventoryItem it) { this.it = it; }
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            string drug = InventoryLogics.InitStr(spec, it, "drug", "paracetamol_oral");
            var d = Drugs.Get(drug);
            w.Set(Id, "drug", drug); w.Set(Id, "strengthMgPerMl", d?.MgPerMl ?? 1);
            w.Set(Id, "volumeMl", InventoryLogics.InitNum(spec, it, "volume", 100));
            w.Set(Id, "usedMl", 0.0); w.Set(Id, "poured", false); w.Set(Id, "checked", false);
            w.Set(Id, "display", $"{d?.Name ?? drug} {d?.MgPerMl:0.##} {Drugs.Unit(drug)}/mL");
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            if (i.Type == IntentType.Inspect)
            {
                w.Set(Id, "checked", true);
                var d = Drugs.Get(w.Str(Id, "drug"));
                w.Emit("observe", Id, $"Label: {d?.Name} {d?.MgPerMl:0.##} {Drugs.Unit(w.Str(Id, "drug"))}/mL · route {d?.Routes} · expiry 03/2028 · batch EL2291.{(d != null && d.Controlled ? " Controlled drug: two nurses check and sign the register." : "")}");
                return true;
            }
            if (i.Type == IntentType.Pour)
            {
                if (i.Into == null || !(w.Logic.TryGetValue(i.Into, out var l) && l is SyringeLogic s)) { w.Emit("info", Id, "Draw it up into a syringe or a medicine cup."); return false; }
                string drug = w.Str(Id, "drug");
                double strength = w.Num(Id, "strengthMgPerMl", 1);
                double left = w.Num(Id, "volumeMl") - w.Num(Id, "usedMl");
                double ml = Math.Min(left, i.Value ?? Math.Min(w.Num(i.Into, "sizeMl", 5), StandardMl(drug)));
                double got = s.Draw(w, drug, strength, ml);
                if (got <= 0) return false;
                w.Set(Id, "usedMl", Math.Round(w.Num(Id, "usedMl") + got, 2));
                w.Set(Id, "poured", true);
                return true;
            }
            return base.Apply(i, w);
        }
        /// <summary>A usual adult dose volume, used when the student does not choose an amount.</summary>
        static double StandardMl(string drug) => drug switch
        {
            "paracetamol_oral" => 20, "paracetamol_iv" => 100, "amoxicillin_oral" => 10, "ceftriaxone" => 10, "gentamicin" => 2,
            "insulin" => 0.1, "dextrose50" => 50, "morphine" => 0.5, "ondansetron" => 2, "adrenaline" => 0.5, "furosemide" => 4,
            "salbutamol_neb" => 2.5, "saline_flush" => 10, "vitamin_k" => 0.5, "oxytocin" => 1, "ors" => 200, _ => 5,
        };
    }

    /// <summary>IV fluid bag and giving set: hang, prime, connect to the cannula, set the rate.</summary>
    public sealed class InfusionLogic : StaticLogic
    {
        readonly InventoryItem it;
        public InfusionLogic(InventoryItem it) { this.it = it; }
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "fluid", InventoryLogics.InitStr(spec, it, "fluid", "NS"));
            w.Set(Id, "volumeMl", InventoryLogics.InitNum(spec, it, "volume", 1000));
            w.Set(Id, "infusedMl", 0.0); w.Set(Id, "rateMlH", 125.0); w.Set(Id, "dropsPerMin", 0.0);
            w.Set(Id, "running", false); w.Set(Id, "connected", false); w.Set(Id, "in", null); w.Set(Id, "primed", false); w.Set(Id, "placedIn", null);
            Display(w);
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            switch (i.Type)
            {
                case IntentType.Grab: w.Set(Id, "placedIn", i.Into); if (i.Into != null) { w.Set(Id, "primed", true); w.Emit("care", Id, "Bag hung and the line primed — no air bubbles."); } return true;
                case IntentType.Connect:
                    {
                        if (i.Into == null) return false;
                        if (w.Logic.TryGetValue(i.Into, out var l) && l is PatientLogic)
                        {
                            if (!w.Bool(i.Into, "ivAccess")) { w.Emit("hazard", Id, "There is no cannula — insert one before connecting a drip."); return false; }
                            if (!w.Bool(Id, "primed")) w.Emit("hazard", Id, "The line was not primed — air could enter the vein. Hang the bag and prime it first.");
                            w.Set(Id, "in", i.Into); w.Set(Id, "connected", true); w.Set(i.Into, "touched", true);
                            return true;
                        }
                        if (w.Logic.TryGetValue(i.Into, out var d) && d is DeviceLogic dev && NursingDevices.IsPump(dev.Kind)) { w.Set(i.Into, "in", Id); w.Emit("care", Id, "Line loaded into the pump."); return true; }
                        w.Emit("info", Id, "Connect it to the patient's cannula (or load it into a pump)."); return false;
                    }
                case IntentType.Toggle:
                    if (!w.Bool(Id, "connected")) { w.Emit("info", Id, "Connect the drip to the patient first."); return false; }
                    w.Set(Id, "running", !w.Bool(Id, "running")); Display(w); return true;
                case IntentType.Rotate: w.Set(Id, "rateMlH", Math.Round(Math.Min(Math.Max(i.Value ?? 125, 0), 999))); Display(w); return true;
                case IntentType.Release: w.Set(Id, "connected", false); w.Set(Id, "running", false); w.Set(Id, "in", null); return true;
            }
            return base.Apply(i, w);
        }
        public override void Tick(double dt, LabWorld w)
        {
            // A pump loaded with this line sets the rate exactly.
            var pump = w.Definition.Equipment.FirstOrDefault(e => w.Str(e.Id, "in") == Id && w.Logic.TryGetValue(e.Id, out var l) && l is DeviceLogic d && NursingDevices.IsPump(d.Kind));
            if (pump != null) { w.Set(Id, "rateMlH", w.Num(pump.Id, "setting")); if (w.Bool(pump.Id, "on") && w.Bool(Id, "connected")) w.Set(Id, "running", true); else if (!w.Bool(pump.Id, "on")) w.Set(Id, "running", false); }
            if (w.Bool(Id, "running") && w.Bool(Id, "connected"))
            {
                double left = w.Num(Id, "volumeMl") - w.Exact(Id, "infusedMl");
                // The set rate in ward time (the lab clock: 1 s = 1 clinical minute) — no hidden speed-up.
                double ml = Math.Min(left, w.Num(Id, "rateMlH") / 60 * dt * Inventory.MinutesPerSecond);
                w.SetExact(Id, "infusedMl", w.Exact(Id, "infusedMl") + ml, 1);
                string p = w.Str(Id, "in");
                if (p != null) w.SetExact(p, "fluidInMl", w.Exact(p, "fluidInMl") + ml, 1);
                if (left - ml <= 0.5) { w.Set(Id, "running", false); w.Emit("observe", Id, "The bag is empty — clamp the line."); }
            }
            Display(w);
        }
        void Display(LabWorld w)
        {
            double rate = w.Num(Id, "rateMlH");
            w.Set(Id, "dropsPerMin", Math.Round(rate * 20 / 60)); // standard giving set: 20 drops/mL
            w.Set(Id, "display", w.Bool(Id, "running") ? $"{rate:0} mL/h · {rate * 20 / 60:0} drops/min" : $"{w.Num(Id, "volumeMl") - w.Num(Id, "infusedMl"):0} mL left");
        }
    }

    /// <summary>Hand rub, soap, skin prep, wipes: use them (Grab/Select) — the lab remembers when.</summary>
    public sealed class HygieneLogic : StaticLogic
    {
        readonly InventoryItem it;
        public HygieneLogic(InventoryItem it) { this.it = it; }
        bool Wash => it.SimBool("wash");
        public override void Init(EquipmentSpec spec, LabWorld w)
        {
            base.Init(spec, w);
            w.Set(Id, "uses", 0.0); w.Set(Id, "lastUsedS", -1.0); w.Set(Id, "lastSeconds", 0.0);
            if (it.Kind == "glo") { w.Set(Id, "applied", false); w.Set(Id, "residue", 0.0); w.Set(Id, "cleanedS", 0.0); }
        }
        public override bool Apply(Intent i, LabWorld w)
        {
            bool use = i.Type == IntentType.Grab || i.Type == IntentType.Select || i.Type == IntentType.Toggle || i.Type == IntentType.Rotate && i.Value.HasValue;
            if (!use) return base.Apply(i, w);
            w.Set(Id, "uses", w.Num(Id, "uses") + 1);
            string kind = it.Kind;
            if (kind == "glo")
            {
                // The lotion stands in for germs: it glows under UV until it is washed off.
                w.Set(Id, "applied", true); w.Set(Id, "residue", 100.0); w.Set(Id, "cleanedS", 0.0);
                w.Emit("care", Id, "Germ lotion rubbed over both hands. Now clean your hands, then check them under the UV torch.");
                return true;
            }
            if (kind == "hands")
            {
                // How long the student rubs/washes decides how well every surface is covered.
                double secs = i.Type == IntentType.Rotate && i.Value.HasValue ? i.Value.Value : it.RangeNumber("default", Wash ? 45 : 25);
                double need = Wash ? 40 : 20;
                w.Set(Id, "lastSeconds", secs);
                foreach (var g in w.Definition.Equipment.Where(e => Inventory.KindOf(e.Type) == "glo" && w.Bool(e.Id, "applied")))
                {
                    // Soap and water lifts the lotion off; rub spreads it — both leave the hardest places (thumbs, fingertips) last.
                    double tau = Wash ? 12 : 9;
                    w.Set(g.Id, "residue", Math.Round(w.Num(g.Id, "residue") * Math.Exp(-secs / tau), 1));
                    w.Set(g.Id, "cleanedS", w.Num(g.Id, "cleanedS") + secs);
                }
                if (secs + 1e-9 < need)
                {
                    w.Emit("hazard", Id, $"{secs:0} s is too short — {(Wash ? "wash for 40–60 s" : "rub for 20–30 s")}, covering palms, backs, between the fingers, thumbs and fingertips.");
                    return true; // not counted as clean hands
                }
                w.Set(Id, "lastUsedS", w.Time);
                foreach (var p in w.Definition.Equipment.Where(e => Inventory.ArchOf(e.Type) == "patient")) w.Set(p.Id, "touched", false); // clean hands: a new "moment"
                w.Emit("care", Id, Wash ? $"Hands washed with soap and water for {secs:0} s." : $"Hand rub for {secs:0} s, all surfaces of both hands.");
                return true;
            }
            w.Set(Id, "lastUsedS", w.Time);
            w.Emit("care", Id, kind == "skin" ? "Skin cleaned for 30 s and left to dry." : "Surface wiped clean.");
            return true;
        }

        /// <summary>What glows under UV after cleaning: the places people miss, depending on how long they spent.</summary>
        public static string GlowReport(double residuePct, double cleanedS)
        {
            if (cleanedS <= 0) return "Both hands glow all over — the 'germs' are everywhere. Now clean your hands properly.";
            if (residuePct > 40) return $"Most of both hands still glow (about {residuePct:0}% left): palms, backs, between the fingers, thumbs and fingertips were all missed — clean for longer.";
            if (residuePct > 10) return $"Patches still glow (about {residuePct:0}% left): the thumbs, fingertips and between the fingers were missed.";
            if (residuePct > 2) return $"Only small spots glow (about {residuePct:0}% left): around the thumbs and under the nails.";
            return "Almost nothing glows — every surface was cleaned. Well done.";
        }
    }

    /// <summary>Sharps bin and clinical waste bin.</summary>
    public sealed class DisposalLogic : StaticLogic
    {
        readonly InventoryItem it;
        public DisposalLogic(InventoryItem it) { this.it = it; }
        public override void Init(EquipmentSpec spec, LabWorld w) { base.Init(spec, w); w.Set(Id, "items", 0.0); w.Set(Id, "observation", "Empty."); }
        public void Receive(LabWorld w, string item)
        {
            w.Set(Id, "items", w.Num(Id, "items") + 1);
            bool sharp = Inventory.ArchOf(w.Spec(item)?.Type) == "syringe" && !(Inventory.Get(w.Spec(item)?.Type)?.SimBool("oral") ?? false) || (Inventory.Get(w.Spec(item)?.Type)?.SimBool("sharp") ?? false);
            if (sharp && it.SimString("accepts") != "sharps") w.Emit("hazard", Id, "Sharps must go in the sharps bin, never in the waste bag.");
            w.Set(Id, "observation", $"{w.Num(Id, "items"):0} item(s) inside.");
            w.Set(item, "disposed", true);
        }
        public override bool Apply(Intent i, LabWorld w) => base.Apply(i, w);
        public override void Tick(double dt, LabWorld w)
        {
            // Anything placed into the bin (Grab → bin) is disposed of once.
            foreach (var e in w.Definition.Equipment)
                if (w.Str(e.Id, "placedIn") == Id && !w.Bool(e.Id, "disposed") && !(w.Logic.TryGetValue(e.Id, out var l) && l is SyringeLogic)) Receive(w, e.Id);
        }
    }

    /// <summary>Clinical devices (AED, CPR feedback, oxygen, nebuliser, pumps, suction) — hooks used by DeviceLogic.</summary>
    public static class NursingDevices
    {
        static readonly HashSet<string> kinds = new HashSet<string> { "aed", "cpr", "oxygen", "nebulizer", "pump", "syringe_driver", "suction" };
        public static bool Handles(string kind) => kinds.Contains(kind);
        public static bool IsPump(string kind) => kind == "pump" || kind == "syringe_driver";
        static PatientLogic PatientOf(DeviceLogic d, LabWorld w) { var p = w.Str(d.Id, "in"); return p != null && w.Logic.TryGetValue(p, out var l) ? l as PatientLogic : null; }

        public static void Init(DeviceLogic d, LabWorld w)
        {
            if (d.Kind == "aed") { w.Set(d.Id, "aedState", "off"); w.Set(d.Id, "analysedAt", -1.0); }
        }
        public static void Connected(DeviceLogic d, LabWorld w, string into)
        {
            if (d.Kind == "aed" && PatientOf(d, w) != null) { w.Set(d.Id, "aedState", w.Bool(d.Id, "on") ? "analysing" : "pads on"); w.Set(d.Id, "analysedAt", w.Time); }
            if (d.Kind == "nebulizer" && PatientOf(d, w) != null && w.Bool(d.Id, "on")) PatientOf(d, w).Give(w, "salbutamol_neb", 2.5, "INH", d.Id);
        }
        /// <summary>Returns true if the toggle was handled here.</summary>
        public static bool Toggle(DeviceLogic d, LabWorld w)
        {
            if (d.Kind != "aed") return false;
            string st = w.Str(d.Id, "aedState") ?? "off";
            if (st == "shock advised")
            {
                var p = PatientOf(d, w);
                var touching = w.Definition.Equipment.FirstOrDefault(e => Inventory.KindOf(e.Type) == "cpr" && w.Bool(e.Id, "on") && w.Str(e.Id, "in") == w.Str(d.Id, "in"));
                if (touching != null) w.Emit("hazard", d.Id, "Stand clear! Stop compressions before the shock — nobody touching the patient.");
                p?.Shock(w, d.Id);
                w.Set(d.Id, "aedState", "shock delivered"); w.Set(d.Id, "analysedAt", w.Time);
                return true;
            }
            bool on = !w.Bool(d.Id, "on");
            w.Set(d.Id, "on", on);
            w.Set(d.Id, "aedState", !on ? "off" : PatientOf(d, w) != null ? "analysing" : "attach pads");
            w.Set(d.Id, "analysedAt", w.Time);
            return true;
        }
        public static void Tick(DeviceLogic d, LabWorld w, double dt)
        {
            if (d.Kind == "aed" && w.Bool(d.Id, "on"))
            {
                string st = w.Str(d.Id, "aedState");
                var p = PatientOf(d, w);
                if (st == "attach pads" && p != null) { w.Set(d.Id, "aedState", "analysing"); w.Set(d.Id, "analysedAt", w.Time); }
                if ((st == "analysing" || st == "shock delivered") && w.Time - w.Num(d.Id, "analysedAt") > (st == "analysing" ? 5 : 20) && p != null)
                {
                    bool vf = w.Str(w.Str(d.Id, "in"), "rhythm") == "VF";
                    w.Set(d.Id, "aedState", vf ? "shock advised" : "no shock advised");
                    w.Emit("observe", d.Id, vf ? "Shock advised. Stand clear. Press the flashing button." : "No shock advised. Continue CPR if there are no signs of life.");
                }
            }
            if (d.Kind == "nebulizer" && w.Bool(d.Id, "on") && PatientOf(d, w) is PatientLogic pt && w.Num(d.Id, "elapsedS") == 0) { }
        }
        public static void Update(DeviceLogic d, LabWorld w, ref double r, ref double r2, ref string disp, ref string obs)
        {
            bool on = w.Bool(d.Id, "on");
            double s = w.Num(d.Id, "setting");
            switch (d.Kind)
            {
                case "aed": disp = (w.Str(d.Id, "aedState") ?? "off").ToUpperInvariant(); obs = on ? "Follow the voice prompts." : "Press the green button to switch on."; break;
                case "cpr":
                    {
                        string p = w.Str(d.Id, "in");
                        r = on ? s : 0; r2 = p != null ? w.Num(p, "compressions") : 0;
                        disp = on ? $"{s:0}/min · depth 5.5 cm" : "OFF";
                        obs = on && (s < 100 || s > 120) ? "Rate should be 100–120 per minute." : "Good compressions: 5–6 cm deep, full recoil, minimal pauses.";
                        break;
                    }
                case "oxygen": r = on ? s : 0; disp = on ? $"{s:0.0} L/min" : "closed"; obs = "Prescribe to a target SpO₂: 94–98% (88–92% in COPD)."; break;
                case "nebulizer": disp = on ? "misting" : "OFF"; break;
                case "pump": case "syringe_driver": r = s; disp = on ? $"{s:0.#} mL/h RUNNING" : $"{s:0.#} mL/h"; obs = "Check the rate against the prescription with a second nurse."; break;
                case "suction": r = on ? s : 0; disp = on ? $"−{s:0} kPa" : "OFF"; obs = on ? "Secretions cleared from the mouth (Yankauer). Suction for no more than 10 s at a time." : null; break;
            }
        }
    }
}
