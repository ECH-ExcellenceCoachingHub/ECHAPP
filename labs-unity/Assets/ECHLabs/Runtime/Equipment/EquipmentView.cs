using System;
using System.Collections.Generic;
using ECHLabs.Core;
using Newtonsoft.Json.Linq;
using TMPro;
using UnityEngine;

namespace ECHLabs.Runtime.Equipment
{
    /// <summary>Slider settings for intents that take a value (Rotate a tap/knob, Release a pendulum…).</summary>
    public struct ValueRange
    {
        public float Min, Max, Step, Default;
        public string Unit, Label;
        public bool Live; // send intents while dragging (taps, knobs) vs. once on confirm
    }

    /// <summary>
    /// Visual + interactive representation of one piece of equipment. The science lives in
    /// ECHLabs.Core (LabWorld); views read state each frame and animate it.
    /// </summary>
    [DisallowMultipleComponent]
    public class EquipmentView : MonoBehaviour
    {
        [Tooltip("Where the camera looks when this equipment is in focus")] public Transform focusPoint;
        [Tooltip("Where items placed onto / poured into this equipment go")] public Transform attachPoint;
        [Tooltip("Camera distance for close-up inspection (m)")] public float inspectDistance = 0.45f;
        public Renderer[] highlightRenderers;

        public string EquipmentId { get; private set; }
        public string Type { get; private set; }
        /// <summary>Its name; containers taken empty are named by what is in them now.</summary>
        public string Label => World != null && EquipmentId != null ? World.WithContents(EquipmentId, baseLabel) : baseLabel;
        string baseLabel;
        public LabWorld World { get; private set; }
        public IReadOnlyList<IntentType> Intents => intents;
        /// <summary>Commands offered by terminals (scenario init "commands"), shown as big buttons.</summary>
        public IReadOnlyList<string> Commands => commands;
        readonly List<string> commands = new List<string>();

        readonly List<IntentType> intents = new List<IntentType>();
        MaterialPropertyBlock mpb;
        float highlight, highlightTarget;
        static readonly int RimId = Shader.PropertyToID("_ECH_Highlight");
        static readonly int EmissionId = Shader.PropertyToID("_EmissionColor");
        static readonly Color HighlightColor = new Color(0.063f, 0.725f, 0.506f) * 0.6f; // ECH emerald

        public Vector3 FocusPosition => focusPoint ? focusPoint.position : transform.position + Vector3.up * 0.15f;
        public Transform Attach => attachPoint ? attachPoint : transform;
        /// <summary>Where the camera should look: where the equipment is going, not where it is mid-move.</summary>
        public virtual Vector3 SettledFocusPosition => FocusPosition;

        public virtual void Bind(EquipmentSpec spec, LabWorld world, IEnumerable<string> intentNames)
        {
            EquipmentId = spec.Id;
            Type = spec.Type;
            baseLabel = string.IsNullOrEmpty(spec.Label) ? Catalog.Title(spec.Type) : spec.Label;
            World = world;
            name = $"{spec.Type}:{spec.Id}";
            intents.Clear();
            foreach (var n in intentNames)
                if (Enum.TryParse<IntentType>(n, out var t) && t != IntentType.Select && !intents.Contains(t)) intents.Add(t);
            commands.Clear();
            if (spec.Init != null && spec.Init.TryGetValue("commands", out var cmds) && cmds is Newtonsoft.Json.Linq.JArray arr)
                foreach (var c in arr) commands.Add(c.ToString());
            if (highlightRenderers == null || highlightRenderers.Length == 0) highlightRenderers = GetComponentsInChildren<Renderer>();
            foreach (var c in GetComponentsInChildren<Collider>()) c.gameObject.layer = gameObject.layer;
            // Printed label on bottles/flasks ("NaOH 0.125 M").
            var printed = transform.Find("LabelText");
            if (printed && printed.TryGetComponent<TMP_Text>(out var tmp)) tmp.text = Label;
            // Re-binding (demo → student's own run) starts from a clean visual state.
            foreach (var c in GetComponentsInChildren<CableRenderer>()) c.ConnectTo(null);
            highlightTarget = 0;
            // Size and inner bottom (things put into a beaker stand on its base, not float at the rim).
            var b = EquipmentGeometry.BoundsOf(this);
            Footprint = Mathf.Max(b.size.x, b.size.z);
            innerBottomLocal = transform.InverseTransformPoint(new Vector3(b.center.x, b.min.y + 0.006f, b.center.z));
            OnBound(spec);
            // Everything that is not fixed in the room can be moved anywhere: things that are already
            // "picked up and placed" by Grab get a bench spot that way; the rest get their own Move.
            if (CanMove && !(GrabPlacesSomewhere && intents.Contains(IntentType.Grab)) && !intents.Contains(IntentType.Move)) intents.Add(IntentType.Move);
            if (world.Mixtures.ContainsKey(spec.Id) && spec.Type != "burette" && (this is ContainerView || this is FlaskView) && !intents.Contains(IntentType.Empty)) intents.Add(IntentType.Empty);
        }

        /// <summary>Widest horizontal size (m) when it was set out.</summary>
        public float Footprint { get; private set; }
        Vector3 innerBottomLocal;

        static readonly HashSet<string> FixedTypes = new HashSet<string>
        {
            "store_cupboard", "burette", "retort_stand", "white_tile", "workstation", "firewall", "server_rack", "network_switch", "wall_display", "sink", "fume_cupboard",
        };

        /// <summary>Can the student carry it somewhere else (not fixed to the room, the stand or the bed)?</summary>
        public virtual bool CanMove
        {
            get
            {
                if (FixedTypes.Contains(Type)) return false;
                var it = Inventory.Get(Type);
                return it == null || (it.Arch != "patient" && it.Arch != "store" && it.Arch != "wearable" && it.Place != "bed");
            }
        }

        /// <summary>Is the action worth offering right now (no "Empty" on an empty beaker)?</summary>
        public virtual bool IsAvailable(IntentType t)
        {
            if (t == IntentType.Empty) { var m = World?.MixtureOf(EquipmentId); return m != null && (m.LiquidMl > 1e-4 || m.VolumeMl > 1e-4); }
            return true;
        }

        /// <summary>Views that place themselves (containers, flasks, generic items) handle bench spots and hosts.</summary>
        protected virtual bool ManagesPosition => false;

        /// <summary>The spot of the bench the student moved it to (state "at"), if any.</summary>
        public bool TryBenchSpot(out Vector3 spot)
        {
            spot = default;
            if (!LabWorld.TryParseSpot(Str("at"), out var x, out var y, out var z)) return false;
            spot = new Vector3((float)x, (float)y, (float)z);
            return true;
        }

        /// <summary>
        /// Where this item rests in / on a host: on the base inside a container it fits in (a tube in a
        /// beaker, a block in a cylinder), else on the host's attach point (a tripod, a hot plate, a rack).
        /// </summary>
        protected Vector3 SeatIn(EquipmentView host, string key = "placedIn")
        {
            var offset = PlacementOffset(host.EquipmentId, key);
            bool inside = (host is ContainerView || host is FlaskView) && Footprint > 0 && host.Footprint > 0 && Footprint < host.Footprint * 0.85f;
            if (!inside) return host.Attach.position + offset;
            return host.transform.TransformPoint(host.innerBottomLocal) + offset * Mathf.Clamp01(host.Footprint / 0.12f) * 0.5f;
        }

        protected virtual void OnBound(EquipmentSpec spec) { }

        /// <summary>Called every frame after the simulation tick.</summary>
        public virtual void Render(float dt)
        {
            if (Mathf.Abs(highlight - highlightTarget) > 0.001f)
            {
                highlight = Mathf.MoveTowards(highlight, highlightTarget, dt * 6f);
                ApplyHighlight();
            }
            if (ManagesPosition || World == null) return;
            // Instruments, meters, burners…: put in / on something, or moved to a spot of the bench.
            var host = FindById(Str("placedIn"));
            if (host && host != this) transform.position = Vector3.Lerp(transform.position, SeatIn(host), Mathf.Min(1f, dt * 7f));
            else if (TryBenchSpot(out var spot)) transform.position = Vector3.Lerp(transform.position, spot, Mathf.Min(1f, dt * 7f));
        }

        public void SetHighlight(bool on) => highlightTarget = on ? 1f : 0f;

        void ApplyHighlight()
        {
            mpb ??= new MaterialPropertyBlock();
            foreach (var r in highlightRenderers)
            {
                if (!r || r is ParticleSystemRenderer) continue;
                r.GetPropertyBlock(mpb);
                mpb.SetFloat(RimId, highlight);
                if (r.sharedMaterial && r.sharedMaterial.HasProperty(EmissionId) && !r.sharedMaterial.IsKeywordEnabled("_EMISSION_LOCKED"))
                    mpb.SetColor(EmissionId, HighlightColor * highlight * 0.35f);
                r.SetPropertyBlock(mpb);
            }
        }

        /// <summary>Does this action need a second object (pour INTO, connect TO, place ONTO)?</summary>
        public virtual bool NeedsReceiver(IntentType t) => (t == IntentType.Pour && Inventory.KindOf(Type) != "germination") || t == IntentType.Connect;

        /// <summary>Grab = put on / pick up immediately, or pick up then choose where to place it.</summary>
        public virtual bool GrabPlacesSomewhere => false;

        public virtual bool TryGetValueRange(IntentType t, out ValueRange range)
        {
            range = default;
            // Store items: dials and knobs from the catalog (pump rate, oxygen flow, frequency…), else by archetype.
            if (t != IntentType.Rotate || !Inventory.TryGet(Type, out var it) || it.Arch == null) return false;
            if (it.Range != null)
            {
                float min = (float)it.RangeNumber("min", 0), max = (float)it.RangeNumber("max", 100);
                range = new ValueRange
                {
                    Min = min, Max = max, Step = (float)it.RangeNumber("step", 1), Default = (float)Num(it.Arch == "optics" ? "angleDeg" : "setting", it.RangeNumber("default", min)),
                    Unit = (string)it.Range["unit"] ?? "", Label = (string)it.Range["label"] ?? "Setting",
                    Live = !(it.Range["live"] is JValue lv && lv.Type == JTokenType.Boolean && !(bool)lv), // e.g. hand-wash time: one action, not a dial
                };
                return true;
            }
            switch (it.Arch)
            {
                case "patient": range = new ValueRange { Min = 0, Max = 90, Step = 5, Default = (float)Num("headUpDeg", 30), Unit = "°", Label = "Head of the bed", Live = true }; return true;
                case "infusion": range = new ValueRange { Min = 0, Max = 999, Step = 1, Default = (float)Num("rateMlH", 125), Unit = "mL/h", Label = "Drip rate", Live = false }; return true;
                case "component": range = new ValueRange { Min = 5, Max = 100, Step = 1, Default = (float)Num("lengthCm", 50), Unit = "cm", Label = "Length of wire", Live = true }; return true;
                case "optics": range = new ValueRange { Min = 0, Max = 85, Step = 1, Default = (float)Num("angleDeg", 30), Unit = "°", Label = "Angle", Live = true }; return true;
                case "syringe": range = new ValueRange { Min = 0, Max = (float)Num("sizeMl", 5), Step = 0.1f, Default = (float)Num("volumeMl"), Unit = "mL", Label = "Expel down to", Live = false }; return true;
            }
            return false;
        }

        /// <summary>Human label for the action button ("Pour", "Open tap", "Put on"…).</summary>
        public virtual string ActionLabel(IntentType t)
        {
            switch (t)
            {
                case IntentType.Grab: return GrabPlacesSomewhere ? "Pick up" : "Use";
                case IntentType.Release: return "Release";
                case IntentType.Pour: return Inventory.KindOf(Type) == "germination" ? "Water the seeds" : "Pour into…";
                case IntentType.Rotate: return "Adjust";
                case IntentType.Inspect: return "Look closer";
                case IntentType.Toggle: return "Switch on/off";
                case IntentType.Connect: return "Connect";
                case IntentType.Type: return "Run a command";
                case IntentType.Move: return "Move / put in or on…";
                case IntentType.Empty: return "Empty & rinse";
            }
            return t.ToString();
        }

        static readonly Dictionary<string, EquipmentView> byId = new Dictionary<string, EquipmentView>();

        /// <summary>The view of a piece of equipment by its scenario id (placement targets, probes…).</summary>
        public static EquipmentView FindById(string id)
        {
            if (string.IsNullOrEmpty(id)) return null;
            if (byId.TryGetValue(id, out var v) && v && v.EquipmentId == id) return v;
            foreach (var x in UnityEngine.Object.FindObjectsByType<EquipmentView>())
                if (x.EquipmentId == id) { byId[id] = x; return x; }
            return null;
        }

        /// <summary>Liquid colour published by the simulation ("r,g,b,a" in the colorRGBA state key).</summary>
        protected bool TryStateColor(out Color c)
        {
            c = default;
            var s = Str("colorRGBA");
            if (string.IsNullOrEmpty(s)) return false;
            var parts = s.Split(',');
            if (parts.Length != 4) return false;
            var f = new float[4];
            for (int i = 0; i < 4; i++) if (!float.TryParse(parts[i], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out f[i])) return false;
            c = new Color(f[0], f[1], f[2], f[3]);
            return true;
        }

        /// <summary>Several items placed on the same thing sit side by side instead of inside each other.</summary>
        protected Vector3 PlacementOffset(string placedIn, string key = "placedIn")
        {
            if (World == null || placedIn == null) return Vector3.zero;
            int index = 0, count = 0;
            foreach (var e in World.Definition.Equipment)
            {
                if (World.Str(e.Id, key) != placedIn) continue;
                if (e.Id == EquipmentId) index = count;
                count++;
            }
            return Vector3.right * (index - (count - 1) / 2f) * 0.045f;
        }

        protected double Num(string key, double fallback = 0) => World != null ? World.Num(EquipmentId, key, fallback) : fallback;
        protected bool Bool(string key) => World != null && World.Bool(EquipmentId, key);
        protected string Str(string key) => World?.Str(EquipmentId, key);
    }

    /// <summary>Titles for equipment types (mirrors catalog.json; used when no label is given).</summary>
    public static class Catalog
    {
        static readonly Dictionary<string, string> titles = new Dictionary<string, string>
        {
            { "goggles", "Safety goggles" }, { "labcoat", "Lab coat" }, { "gloves", "Gloves" },
            { "reagent_bottle", "Reagent bottle" }, { "burette", "Burette" }, { "pipette", "Pipette" },
            { "conical_flask", "Conical flask" }, { "beaker", "Beaker" }, { "indicator", "Indicator" },
            { "retort_stand", "Retort stand" }, { "white_tile", "White tile" }, { "funnel", "Funnel" },
            { "bunsen_burner", "Bunsen burner" }, { "power_supply", "Power supply" }, { "resistor", "Resistor" },
            { "ammeter", "Ammeter" }, { "voltmeter", "Voltmeter" }, { "breadboard", "Circuit board" },
            { "pendulum", "Pendulum" }, { "stopwatch", "Stopwatch" }, { "metre_rule", "Metre rule" },
            { "microscope", "Microscope" }, { "slide", "Slide" }, { "stain", "Stain" },
            { "workstation", "Workstation" }, { "firewall", "Firewall" }, { "server_rack", "Server rack" },
            { "network_switch", "Network switch" }, { "patch_cable", "Patch cable" }, { "wall_display", "Display" },
        };
        public static string Title(string type)
        {
            if (titles.TryGetValue(type, out var t)) return t;
            // Newer equipment: the bundled catalog has the title ("Test tube", "Hot plate"…).
            var fromCatalog = (string)ECHLabs.Runtime.World.EquipmentFactory.Catalog["equipment"]?[type]?["title"];
            return !string.IsNullOrEmpty(fromCatalog) ? System.Text.RegularExpressions.Regex.Replace(fromCatalog, @"\s*\(.*\)$", "") : type.Replace('_', ' ');
        }
    }
}
