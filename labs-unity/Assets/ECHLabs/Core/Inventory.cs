// ECH Labs — the lab inventory (store cupboard stock), read from catalog.json.
// Every item is data: an archetype ("vessel", "heater", "patient"…), its settings
// and simulation parameters. The runtime loads the bundled catalog at start-up;
// tests load backend/src/services/labs/catalog.json directly.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Newtonsoft.Json.Linq;

namespace ECHLabs.Core
{
    public sealed class InventoryItem
    {
        public string Type, Title, Section, Arch, Desc, Place;
        public bool Small;
        public double CapacityMl, MassG;
        public JObject Sim, Defaults, Model;
        public JArray Params, Readings;
        public List<string> Intents = new List<string>(), State = new List<string>(), Labs = new List<string>();

        /// <summary>Short name for menus and toasts ("Beaker" for "Beaker (250 mL)" is not wanted: keep sizes).</summary>
        public string ShortTitle => Title ?? Type;

        public string SimString(string key, string fallback = null) => Sim?[key] is JValue v && v.Type == JTokenType.String ? (string)v : fallback;
        public double SimNumber(string key, double fallback = 0) => Sim?[key] is JValue v && (v.Type == JTokenType.Float || v.Type == JTokenType.Integer) ? (double)v : fallback;
        public bool SimBool(string key) => Sim?[key] is JValue v && (v.Type == JTokenType.Boolean ? (bool)v : v.Type != JTokenType.Null && v.Type != JTokenType.String);
        public string Kind => SimString("kind") ?? SimString("circuit") ?? SimString("measure") ?? "";
        public JObject Range => Sim?["range"] as JObject;
        public double RangeNumber(string key, double fallback) => Range?[key] is JValue v && (v.Type == JTokenType.Float || v.Type == JTokenType.Integer) ? (double)v : fallback;

        /// <summary>Default value of a setting: the chosen default of a parameter, or a fixed default.</summary>
        public JToken Default(string key)
        {
            if (Defaults != null && Defaults.TryGetValue(key, out var d)) return d;
            if (Params != null)
                foreach (var p in Params)
                    if ((string)p["key"] == key) return p["default"];
            return null;
        }
        public double DefaultNumber(string key, double fallback)
        {
            var t = Default(key);
            if (t == null) return fallback;
            if (t.Type == JTokenType.Float || t.Type == JTokenType.Integer) return (double)t;
            return double.TryParse((string)t, NumberStyles.Float, CultureInfo.InvariantCulture, out var v) ? v : fallback;
        }
        public string DefaultString(string key, string fallback) { var t = Default(key); return t != null && t.Type != JTokenType.Null ? t.ToString() : fallback; }

        /// <summary>Init for a newly taken item: every parameter at its default, plus fixed defaults, overridden by choices.</summary>
        public Dictionary<string, JToken> InitFor(IDictionary<string, JToken> choices = null)
        {
            var init = new Dictionary<string, JToken>();
            if (Params != null) foreach (var p in Params) if (p["default"] != null) init[(string)p["key"]] = p["default"].DeepClone();
            if (Defaults != null) foreach (var kv in Defaults) init[kv.Key] = kv.Value.DeepClone();
            if (choices != null) foreach (var kv in choices) if (kv.Value != null) init[kv.Key] = kv.Value;
            return init;
        }
    }

    public static class Inventory
    {
        static readonly Dictionary<string, InventoryItem> items = new Dictionary<string, InventoryItem>();
        static readonly Dictionary<string, List<string>> stores = new Dictionary<string, List<string>>();
        static readonly List<string> sections = new List<string>();

        public static bool Loaded { get; private set; }
        public static JObject Catalog { get; private set; }
        public static IReadOnlyList<string> Sections => sections;
        public static IEnumerable<InventoryItem> All => items.Values;

        /// <summary>Lab time: in clinical and biology models one real second stands for this many minutes.</summary>
        public const double MinutesPerSecond = 1.0;

        public static void Load(JObject catalog)
        {
            if (catalog == null) return;
            Catalog = catalog;
            items.Clear(); stores.Clear(); sections.Clear();
            if (catalog["equipment"] is JObject eq)
                foreach (var p in eq.Properties())
                {
                    if (!(p.Value is JObject e)) continue;
                    var it = new InventoryItem
                    {
                        Type = p.Name,
                        Title = (string)e["title"],
                        Section = (string)e["section"] ?? (string)e["category"],
                        Arch = (string)e["arch"],
                        Desc = (string)e["desc"],
                        Place = (string)e["place"] ?? "bench",
                        Small = (bool?)e["small"] ?? false,
                        CapacityMl = (double?)e["capacityMl"] ?? 0,
                        MassG = (double?)e["massG"] ?? 0,
                        Sim = e["sim"] as JObject,
                        Defaults = e["defaults"] as JObject,
                        Model = e["model"] as JObject,
                        Params = e["params"] as JArray,
                        Readings = e["readings"] as JArray,
                    };
                    if (e["intents"] is JArray ints) it.Intents = ints.Select(x => (string)x).ToList();
                    if (e["state"] is JArray st) it.State = st.Select(x => (string)x).ToList();
                    if (e["labs"] is JArray labs) it.Labs = labs.Select(x => (string)x).ToList();
                    items[it.Type] = it;
                    Register(it);
                }
            if (catalog["environments"] is JObject envs)
                foreach (var p in envs.Properties())
                    if (p.Value["store"] is JArray s) stores[p.Name] = s.Select(x => (string)x).Where(items.ContainsKey).ToList();
            if (catalog["sections"] is JArray secs) sections.AddRange(secs.Select(x => (string)x));
            Loaded = true;
        }

        /// <summary>Vessels get simulated contents; everything with a mass can go on a balance.</summary>
        static void Register(InventoryItem it)
        {
            if (it.Arch == "vessel" && !it.SimBool("filter") && !it.SimBool("membrane"))
            {
                Materials.MixtureTypes.Add(it.Type);
                if (it.CapacityMl > 0) Materials.CapacityMl[it.Type] = it.CapacityMl;
            }
            if (it.Arch != null && it.MassG > 0 && !Materials.EmptyMassG.ContainsKey(it.Type)) Materials.EmptyMassG[it.Type] = it.MassG;
        }

        public static bool TryGet(string type, out InventoryItem item) { item = null; return type != null && items.TryGetValue(type, out item); }
        public static InventoryItem Get(string type) => type != null && items.TryGetValue(type, out var it) ? it : null;
        /// <summary>An item driven by an archetype logic (new inventory), not a hand-written one.</summary>
        public static bool IsArchetype(string type) => TryGet(type, out var it) && it.Arch != null;
        public static string ArchOf(string type) => Get(type)?.Arch;
        public static string KindOf(string type) => Get(type)?.Kind ?? "";

        public static IReadOnlyList<string> Store(string environment) => environment != null && stores.TryGetValue(environment, out var s) ? s : (IReadOnlyList<string>)Array.Empty<string>();
        public static bool HasStore(string environment) => Store(environment).Count > 0;

        /// <summary>
        /// Archetypes whose Grab is an action in its own right (switch on, rub hands, touch the part), not
        /// "pick up and place in / on…". They are moved with the separate Move action.
        /// </summary>
        public static bool GrabIsUse(string arch)
            => arch == "device" || arch == "heater" || arch == "bath" || arch == "balance" || arch == "patient" || arch == "store"
            || arch == "wearable" || arch == "hygiene" || arch == "component";

        public static string Title(string type) => Get(type)?.Title ?? type?.Replace('_', ' ');

        /// <summary>Slots of a room, as listed in the catalog.</summary>
        public static IReadOnlyList<string> Slots(string environment)
            => Catalog?["environments"]?[environment ?? ""]?["slots"] is JArray a ? a.Select(x => (string)x).ToList() : new List<string>();
    }
}
