using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using ECHLabs.Runtime.Equipment;
using Newtonsoft.Json.Linq;
using TMPro;
using UnityEditor;
using UnityEngine;

namespace ECHLabs.EditorTools
{
    /// <summary>
    /// Prefabs for every item in the store cupboards, built from the "model" each item has in
    /// catalog.json (real dimensions, from backend/src/services/labs/inventory). Parts:
    ///   vessel  [profile, wall, liquidTo, mat]            glass that holds a simulated liquid
    ///   shell   [profile, thickness, mat, pos?]           thin lathe (dish, lid, funnel)
    ///   solid   [profile, mat, pos?]                      solid of revolution
    ///   box     [size, mat, pos, euler?, bevel?]
    ///   cyl     [r, h, mat, pos(base), euler?]
    ///   sph     [r, mat, pos, scale?]
    ///   text    [text, pos, size, #rgb, euler?]
    ///   screen  [w, h, pos, euler?]                       live readout (state "display")
    ///   light   [#rgb, pos, intensity]                    indicator lamp / flame glow
    ///   knob    [pos, euler?]
    ///   cable   [pos, #rgb]
    /// plus the store cupboard itself.
    /// </summary>
    public static partial class PrefabFactory
    {
        static JObject inventoryCatalog;

        static JObject InventoryCatalog()
        {
            if (inventoryCatalog != null) return inventoryCatalog;
            foreach (var path in new[] { "Assets/ECHLabs/Resources/catalog.json", "../backend/src/services/labs/catalog.json" })
                if (File.Exists(path)) return inventoryCatalog = JObject.Parse(File.ReadAllText(path));
            Debug.LogWarning("[ECHLabs] catalog.json not found — store items will use placeholders.");
            return inventoryCatalog = new JObject();
        }

        static void AddInventoryBuilders(Dictionary<string, Func<GameObject>> b)
        {
            inventoryCatalog = null;
            if (!(InventoryCatalog()["equipment"] is JObject eq)) return;
            foreach (var p in eq.Properties())
            {
                if (b.ContainsKey(p.Name) || !(p.Value is JObject e) || e["arch"] == null) continue;
                string type = p.Name;
                if (type == "store_cupboard") { b[type] = StoreCupboard; continue; }
                if (!(e["model"] is JObject model)) continue;
                b[type] = () => FromModel(type, e, model);
            }
        }

        static Vector3 V3(JToken t, Vector3 fallback = default)
            => t is JArray a && a.Count >= 3 ? new Vector3((float)a[0], (float)a[1], (float)a[2]) : fallback;
        static List<Vector2> Profile(JToken t)
        {
            var a = (JArray)t;
            var l = new List<Vector2>();
            for (int i = 0; i + 1 < a.Count; i += 2) l.Add(new Vector2((float)a[i], (float)a[i + 1]));
            return l;
        }
        static Color Hex(string hex, Color fallback) => ColorUtility.TryParseHtmlString(hex ?? "", out var c) ? c : fallback;
        static string Key(string type, int i, string what) => $"inv_{type}_{i}_{what}";

        static GameObject FromModel(string type, JObject e, JObject model)
        {
            var go = Root(type, out var t);
            string arch = (string)e["arch"];
            var parts = model["parts"] as JArray ?? new JArray();
            bool isVessel = arch == "vessel" && parts.Any(x => (string)x[0] == "vessel");
            Transform body = t;
            if (isVessel) { body = new GameObject("TiltPivot").transform; body.SetParent(t, false); }
            if (arch == "wearable") { body = new GameObject("Visual").transform; body.SetParent(t, false); }

            LiquidVolume liquid = null;
            TMP_Text display = null;
            Renderer glow = null;
            Light glowLight = null;
            float capacity = (float?)e["capacityMl"] ?? 0;

            for (int i = 0; i < parts.Count; i++)
            {
                if (!(parts[i] is JArray part) || part.Count == 0) continue;
                string kind = (string)part[0];
                try
                {
                    switch (kind)
                    {
                        case "vessel":
                            {
                                var lathe = MeshKit.Lathe(Key(type, i, "vessel"), Profile(part[1]), (float)part[2], 48, liquidTo: (float)part[3]);
                                Part(body, "Glass", lathe.Glass, MaterialLibrary.Named((string)part[4]), Vector3.zero);
                                if (isVessel && !liquid) liquid = Liquid(body, lathe, capacity > 0 ? capacity : (float?)null);
                                break;
                            }
                        case "shell":
                            {
                                var prof = Profile(part[1]);
                                var pos = V3(part.Count > 4 ? part[4] : null);
                                var euler = Vector3.zero;
                                if (prof[prof.Count - 1].y < prof[0].y)
                                {
                                    // A lid (profile runs downwards): lathe it upside down, then turn it over.
                                    float lo = prof.Min(q => q.y), hi = prof.Max(q => q.y);
                                    prof = prof.Select(q => new Vector2(q.x, lo + hi - q.y)).ToList();
                                    pos += new Vector3(0, lo + hi, 0);
                                    euler = new Vector3(180, 0, 0);
                                }
                                var lathe = MeshKit.Lathe(Key(type, i, "shell"), prof, (float)part[2], 40);
                                Part(body, "Shell" + i, lathe.Glass, MaterialLibrary.Named((string)part[3]), pos, euler);
                                break;
                            }
                        case "solid":
                            Part(body, "Solid" + i, MeshKit.Solid(Key(type, i, "solid"), Profile(part[1]), 32), MaterialLibrary.Named((string)part[2]), V3(part.Count > 3 ? part[3] : null));
                            break;
                        case "box":
                            {
                                var size = V3(part[1], Vector3.one * 0.05f);
                                float bevel = part.Count > 5 && part[5].Type != JTokenType.Null ? (float)part[5] : Mathf.Min(0.002f, Mathf.Min(size.x, Mathf.Min(size.y, size.z)) / 4);
                                Box(body, "Box" + i, size, bevel, MaterialLibrary.Named((string)part[2]), V3(part[3]), V3(part.Count > 4 ? part[4] : null));
                                break;
                            }
                        case "cyl":
                            Cyl(body, "Cyl" + i, (float)part[1], (float)part[2], MaterialLibrary.Named((string)part[3]), V3(part[4]), V3(part.Count > 5 ? part[5] : null), 24);
                            break;
                        case "sph":
                            {
                                var s = Part(body, "Sphere" + i, MeshKit.Sphere($"sph_{(float)part[1]:0.####}".Replace(',', '.'), (float)part[1]), MaterialLibrary.Named((string)part[2]), V3(part[3]));
                                if (part.Count > 4 && part[4] is JArray) s.transform.localScale = V3(part[4], Vector3.one);
                                break;
                            }
                        case "text":
                            Text(body, "Text" + i, (string)part[1], V3(part[2]), (float)part[3], Hex((string)part[4], Color.black), V3(part.Count > 5 ? part[5] : null), 0.25f);
                            break;
                        case "screen":
                            {
                                float w = (float)part[1], h = (float)part[2];
                                var pos = V3(part[3]);
                                var euler = V3(part.Count > 4 ? part[4] : null);
                                var scr = Box(body, "Screen" + i, new Vector3(w, h, 0.002f), 0.0005f, MaterialLibrary.Screen, pos, euler);
                                scr.GetComponent<Renderer>().shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
                                // Text just in front of the glass (screens face −Z unless rotated).
                                var front = Quaternion.Euler(euler) * new Vector3(0, 0, -0.0016f);
                                var txt = Text(body, "Display" + i, "", pos + front, Mathf.Max(0.04f, h * 3.2f), new Color(0.45f, 1f, 0.75f), euler, w * 0.95f);
                                txt.enableAutoSizing = true; txt.fontSizeMin = 0.02f; txt.fontSizeMax = Mathf.Max(0.05f, h * 4f);
                                txt.rectTransform.sizeDelta = new Vector2(w * 0.95f, h * 0.9f);
                                if (!display) display = txt;
                                break;
                            }
                        case "light":
                            {
                                var col = (string)part[1];
                                var pos = V3(part[2]);
                                float intensity = part.Count > 3 ? (float)part[3] : 0.2f;
                                var bulb = Part(body, "Light" + i, MeshKit.Sphere("sph_0.004", 0.004f), MaterialLibrary.Emissive(col), pos);
                                var l = PointLight(bulb, Hex(col, Color.green), 0.25f + intensity, intensity);
                                if (!glow) { glow = bulb.GetComponent<Renderer>(); glowLight = l; }
                                break;
                            }
                        case "knob":
                            {
                                var pos = V3(part[1]);
                                var euler = part.Count > 2 ? V3(part[2]) : new Vector3(90, 0, 0);
                                Cyl(body, "Knob" + i, 0.009f, 0.012f, MaterialLibrary.PlasticGraphite, pos, euler, 20);
                                break;
                            }
                        case "cable":
                            {
                                var pos = V3(part[1]);
                                var mat = MaterialLibrary.Emissive((string)part[2], 0f);
                                Cyl(body, "Cable" + i, 0.002f, 0.18f, mat, pos, new Vector3(0, 0, -90), 8);
                                break;
                            }
                        default:
                            Debug.LogWarning($"[ECHLabs] {type}: unknown model part '{kind}'");
                            break;
                    }
                }
                catch (Exception ex) { Debug.LogWarning($"[ECHLabs] {type}: part {i} ({kind}) failed: {ex.Message}"); }
            }

            var attach = Point(t, "Attach", V3(model["attach"], new Vector3(0, 0.1f, 0)));
            var focus = Point(t, "Focus", V3(model["focus"], new Vector3(0, 0.05f, 0)));
            float inspect = (float?)model["inspect"] ?? 0.35f;
            EquipmentView view;
            if (isVessel)
            {
                var c = go.AddComponent<ContainerView>();
                c.tiltPivot = body;
                c.liquid = liquid;
                view = c;
            }
            else if (arch == "wearable")
            {
                var wv = go.AddComponent<WearableView>();
                wv.visual = body.gameObject;
                view = wv;
            }
            else
            {
                var g = go.AddComponent<GenericView>();
                g.display = display;
                if (arch == "heater" || arch == "component" || arch == "device") { g.glow = glow; g.glowLight = glowLight; }
                var intents = (e["intents"] as JArray)?.Select(x => (string)x).ToList() ?? new List<string>();
                g.placesSomewhere = intents.Contains("Grab") && arch != "device" && arch != "heater" && arch != "bath" && arch != "balance" && arch != "patient" && arch != "store";
                if (arch == "patient") AddPatient(go);
                view = g;
            }
            view.attachPoint = attach;
            view.focusPoint = focus;
            view.inspectDistance = inspect;
            return go;
        }

        const string PatientAsset = "Assets/ECHLabs/Art/Characters/Patient.glb";

        /// <summary>
        /// The real 3D patient (tools/avatars/build_avatars.py) lying on the bed: posed with his "Supine"
        /// clip, laid on the mattress, and brought to life at runtime by <see cref="PatientAvatar"/>.
        /// </summary>
        static void AddPatient(GameObject bed)
        {
            var asset = AssetDatabase.LoadAssetAtPath<GameObject>(PatientAsset);
            if (!asset) { Debug.LogWarning("[ECHLabs] " + PatientAsset + " is missing: run tools/avatars/build_avatars.py"); return; }
            var m = (GameObject)UnityEngine.Object.Instantiate(asset, bed.transform, false);
            m.name = "Patient";
            var supine = AssetDatabase.LoadAllAssetsAtPath(PatientAsset).OfType<AnimationClip>().FirstOrDefault(c => c.name.EndsWith("Supine"));
            if (supine) supine.SampleAnimation(m, 0f);
            // The pose is baked into the bones; nothing should animate them but PatientAvatar.
            foreach (var a in m.GetComponentsInChildren<Animation>(true)) UnityEngine.Object.DestroyImmediate(a);
            foreach (var a in m.GetComponentsInChildren<Animator>(true)) UnityEngine.Object.DestroyImmediate(a);
            PatientAvatar.Lay(m.transform, 170f / 184f);
            foreach (var r in m.GetComponentsInChildren<SkinnedMeshRenderer>(true))
            {
                r.updateWhenOffscreen = true; // lying down, the bind-pose bounds don't fit
                r.shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.On;
            }
            bed.AddComponent<PatientAvatar>().model = m.transform;
        }

        /// <summary>Tall double-door store cupboard with glass doors and shelves of stock (floor-standing, 1.9 m).</summary>
        static GameObject StoreCupboard()
        {
            var go = Root("store_cupboard", out var t);
            const float w = 1.2f, h = 1.95f, d = 0.5f;
            var carcass = MaterialLibrary.CabinetWhite;
            Box(t, "Back", new Vector3(w, h, 0.02f), 0.004f, carcass, new Vector3(0, h / 2, d / 2 - 0.01f));
            Box(t, "SideL", new Vector3(0.025f, h, d), 0.004f, carcass, new Vector3(-w / 2 + 0.0125f, h / 2, 0));
            Box(t, "SideR", new Vector3(0.025f, h, d), 0.004f, carcass, new Vector3(w / 2 - 0.0125f, h / 2, 0));
            Box(t, "Top", new Vector3(w, 0.03f, d), 0.004f, carcass, new Vector3(0, h - 0.015f, 0));
            Box(t, "Plinth", new Vector3(w, 0.08f, d), 0.004f, MaterialLibrary.PlasticGraphite, new Vector3(0, 0.04f, 0));
            var rng = new System.Random(7);
            var stock = new[] { MaterialLibrary.GlassAmber, MaterialLibrary.GlassClear, MaterialLibrary.PlasticWhite, MaterialLibrary.PlasticBlue, MaterialLibrary.Named("red"), MaterialLibrary.Named("green"), MaterialLibrary.Named("yellow") };
            for (int s = 0; s < 5; s++)
            {
                float y = 0.08f + s * 0.37f;
                Box(t, "Shelf" + s, new Vector3(w - 0.05f, 0.02f, d - 0.04f), 0.003f, carcass, new Vector3(0, y, 0));
                if (s == 4) break;
                // Bottles, boxes and glassware on each shelf.
                for (float x = -w / 2 + 0.1f; x < w / 2 - 0.08f; x += 0.08f + (float)rng.NextDouble() * 0.05f)
                {
                    var mat = stock[rng.Next(stock.Length)];
                    if (rng.NextDouble() < 0.6) Cyl(t, $"Bottle{s}_{x:0.00}", 0.025f + (float)rng.NextDouble() * 0.012f, 0.12f + (float)rng.NextDouble() * 0.1f, mat, new Vector3(x, y + 0.01f, -0.02f + (float)rng.NextDouble() * 0.1f), default, 16);
                    else Box(t, $"Box{s}_{x:0.00}", new Vector3(0.07f, 0.1f + (float)rng.NextDouble() * 0.08f, 0.12f), 0.003f, MaterialLibrary.Named(rng.NextDouble() < 0.5 ? "paper" : "light"), new Vector3(x, y + 0.06f, 0.02f));
                }
            }
            // Glass doors, slightly open on the right so it reads as "open me".
            var doorMat = MaterialLibrary.PlasticClear;
            Box(t, "DoorL", new Vector3(w / 2 - 0.02f, h - 0.14f, 0.012f), 0.003f, doorMat, new Vector3(-w / 4, h / 2 + 0.03f, -d / 2 - 0.006f));
            var hinge = new GameObject("DoorRHinge").transform; hinge.SetParent(t, false);
            hinge.localPosition = new Vector3(w / 2 - 0.01f, 0, -d / 2 - 0.006f);
            hinge.localEulerAngles = new Vector3(0, -28, 0);
            Box(hinge, "DoorR", new Vector3(w / 2 - 0.02f, h - 0.14f, 0.012f), 0.003f, doorMat, new Vector3(-w / 4 + 0.01f, h / 2 + 0.03f, 0));
            Cyl(t, "HandleL", 0.006f, 0.14f, MaterialLibrary.SteelBrushed, new Vector3(-0.04f, h / 2 - 0.04f, -d / 2 - 0.025f), default, 12);
            Cyl(hinge, "HandleR", 0.006f, 0.14f, MaterialLibrary.SteelBrushed, new Vector3(-w / 2 + 0.06f, h / 2 - 0.04f, -0.02f), default, 12);
            // Sign: what it is, readable from across the room.
            Box(t, "SignPlate", new Vector3(0.62f, 0.12f, 0.01f), 0.004f, MaterialLibrary.AccentEmerald, new Vector3(0, h + 0.09f, -d / 2 + 0.05f));
            Text(t, "Sign", "STORE CUPBOARD", new Vector3(0, h + 0.09f, -d / 2 + 0.043f), 0.6f, Color.white, default, 0.6f);
            var v = go.AddComponent<GenericView>();
            v.focusPoint = Point(t, "Focus", new Vector3(0, 1.1f, -d / 2));
            v.attachPoint = Point(t, "Attach", new Vector3(0, 1.0f, -d / 2));
            v.inspectDistance = 1.6f;
            return go;
        }
    }
}
