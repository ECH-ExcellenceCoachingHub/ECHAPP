using System.IO;
using UnityEditor;
using UnityEngine;
using UnityEngine.Rendering;

namespace ECHLabs.EditorTools
{
    /// <summary>
    /// Physically based URP materials for the labs (glass, epoxy resin worktops, brushed steel,
    /// instrument plastics, liquids…). Re-running updates existing assets in place, so prefabs and
    /// scenes keep their references.
    /// </summary>
    public static class MaterialLibrary
    {
        public const string Dir = "Assets/ECHLabs/Art/Materials";

        static Material Lit(string name, Color color, float smoothness, float metallic = 0, Color? emission = null, string dir = Dir)
        {
            var m = LoadOrCreate(name, Shader.Find("Universal Render Pipeline/Lit"), dir);
            m.SetColor("_BaseColor", color);
            m.SetFloat("_Smoothness", smoothness);
            m.SetFloat("_Metallic", metallic);
            m.SetFloat("_Surface", 0);
            m.DisableKeyword("_SURFACE_TYPE_TRANSPARENT");
            m.renderQueue = (int)RenderQueue.Geometry;
            // Emission is always enabled (black by default) so equipment can glow when highlighted.
            m.EnableKeyword("_EMISSION");
            m.globalIlluminationFlags = emission.HasValue ? MaterialGlobalIlluminationFlags.BakedEmissive : MaterialGlobalIlluminationFlags.None;
            m.SetColor("_EmissionColor", emission ?? Color.black);
            if (emission.HasValue) m.EnableKeyword("_EMISSION_LOCKED");
            EditorUtility.SetDirty(m);
            return m;
        }

        static Material Glass(string name, Color tint, float smoothness = 0.97f)
        {
            var m = LoadOrCreate(name, Shader.Find("Universal Render Pipeline/Lit"));
            m.SetColor("_BaseColor", tint);
            m.SetFloat("_Smoothness", smoothness);
            m.SetFloat("_Metallic", 0);
            m.SetFloat("_Surface", 1);       // transparent
            m.SetFloat("_Blend", 0);         // alpha: reflections scale with transparency → clear glass
            m.SetFloat("_BlendModePreserveSpecular", 0);
            m.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            m.SetFloat("_DstBlend", (float)BlendMode.OneMinusSrcAlpha);
            m.SetFloat("_ZWrite", 0);
            m.SetFloat("_Cull", (float)CullMode.Back);
            m.EnableKeyword("_SURFACE_TYPE_TRANSPARENT");
            m.DisableKeyword("_ALPHAPREMULTIPLY_ON");
            m.EnableKeyword("_EMISSION");
            m.SetColor("_EmissionColor", Color.black);
            m.renderQueue = (int)RenderQueue.Transparent;
            m.SetShaderPassEnabled("ShadowCaster", false);
            EditorUtility.SetDirty(m);
            return m;
        }

        static Material LoadOrCreate(string name, Shader shader, string dir = Dir)
        {
            Directory.CreateDirectory(dir);
            string path = $"{dir}/{name}.mat";
            var m = AssetDatabase.LoadAssetAtPath<Material>(path);
            if (!m) { m = new Material(shader) { name = name }; AssetDatabase.CreateAsset(m, path); }
            else if (m.shader != shader) m.shader = shader;
            return m;
        }

        // ── Library ─────────────────────────────────────────────────────────
        public static Material GlassClear => Glass("Glass_Clear", new Color(0.9f, 0.96f, 1f, 0.22f), 0.95f);
        public static Material GlassAmber => Glass("Glass_Amber", new Color(0.55f, 0.30f, 0.10f, 0.55f), 0.93f);
        public static Material GlassLens => Glass("Glass_Lens", new Color(0.8f, 0.9f, 1f, 0.25f));
        public static Material Liquid
        {
            get
            {
                var m = LoadOrCreate("Liquid", Shader.Find("ECH/Liquid"));
                EditorUtility.SetDirty(m);
                return m;
            }
        }
        public static Material PlasticWhite => Lit("Plastic_White", new Color(0.92f, 0.93f, 0.94f), 0.62f);
        public static Material PlasticGraphite => Lit("Plastic_Graphite", new Color(0.13f, 0.14f, 0.16f), 0.48f);
        public static Material PlasticBlue => Lit("Plastic_Blue", new Color(0.15f, 0.36f, 0.78f), 0.55f);
        public static Material Rubber => Lit("Rubber_Black", new Color(0.04f, 0.04f, 0.045f), 0.22f);
        public static Material SteelBrushed => Lit("Steel_Brushed", new Color(0.72f, 0.73f, 0.75f), 0.58f, 1f);
        public static Material SteelDark => Lit("Steel_Dark", new Color(0.25f, 0.26f, 0.28f), 0.5f, 1f);
        public static Material Brass => Lit("Brass", new Color(0.80f, 0.62f, 0.32f), 0.7f, 1f);
        public static Material EpoxyBlack => Lit("Worktop_Epoxy", new Color(0.055f, 0.06f, 0.065f), 0.78f);
        public static Material CabinetWhite => Lit("Cabinet_White", new Color(0.90f, 0.90f, 0.88f), 0.3f);
        public static Material FloorTerrazzo => Lit("Floor_Terrazzo", new Color(0.74f, 0.75f, 0.76f), 0.55f);
        public static Material WallPaint
        {
            get
            {
                var m = Lit("Wall_Paint", new Color(0.96f, 0.965f, 0.96f), 0.18f);
                m.SetTexture("_BaseMap", null); // clean painted walls
                m.SetTexture("_BumpMap", null);
                m.DisableKeyword("_NORMALMAP");
                return m;
            }
        }
        public static Material WallSlate => Lit("Wall_Slate", new Color(0.4f, 0.44f, 0.5f), 0.25f);
        public static Material FloorDark => Lit("Floor_Dark", new Color(0.3f, 0.32f, 0.36f), 0.62f);
        public static Material Ceiling => Lit("Ceiling", new Color(0.97f, 0.97f, 0.97f), 0.05f);
        public static Material AccentEmerald => Lit("Accent_Emerald", new Color(0.06f, 0.72f, 0.5f), 0.6f, 0, new Color(0.06f, 0.72f, 0.5f) * 1.6f);
        public static Material AccentBlue => Lit("Accent_Blue", new Color(0.23f, 0.51f, 0.96f), 0.6f, 0, new Color(0.23f, 0.51f, 0.96f) * 1.3f);
        public static Material LightPanel => Lit("Light_Panel", Color.white, 0.2f, 0, Color.white * 6f);
        public static Material Screen => Lit("Screen_Black", new Color(0.02f, 0.03f, 0.04f), 0.92f, 0, new Color(0.03f, 0.08f, 0.13f) * 1.6f);
        public static Material LedGreen => Lit("Led_Green", new Color(0.2f, 1f, 0.5f), 0.8f, 0, new Color(0.2f, 1f, 0.5f) * 3f);
        public static Material LedRed => Lit("Led_Red", new Color(1f, 0.2f, 0.15f), 0.8f, 0, new Color(1f, 0.2f, 0.15f) * 3f);
        public static Material Fabric => Lit("Fabric_White", new Color(0.95f, 0.95f, 0.96f), 0.08f);
        public static Material Wood => Lit("Wood_Light", new Color(0.80f, 0.64f, 0.42f), 0.35f);
        public static Material Ceramic => Lit("Ceramic_White", new Color(0.97f, 0.97f, 0.97f), 0.85f);
        public static Material BoardGreen => Lit("PCB_Green", new Color(0.07f, 0.32f, 0.2f), 0.55f);
        public static Material ResistorBeige => Lit("Resistor_Beige", new Color(0.86f, 0.76f, 0.58f), 0.4f);
        public static Material WireRed => Lit("Wire_Red", new Color(0.8f, 0.1f, 0.08f), 0.45f);
        public static Material WireBlack => Lit("Wire_Black", new Color(0.05f, 0.05f, 0.05f), 0.45f);
        public static Material Reticle
        {
            get { var m = LoadOrCreate("Reticle", Shader.Find("ECH/Reticle")); EditorUtility.SetDirty(m); return m; }
        }
        public static Material Laser => Lit("Laser", new Color(0.06f, 0.72f, 0.5f, 1f), 0.5f, 0, new Color(0.06f, 0.72f, 0.5f) * 4f);

        // ── Runtime FX (loaded with Resources.Load by hands, guide arrow, pour stream) ──
        public const string FxDir = "Assets/ECHLabs/Resources/FX";

        [MenuItem("ECH Labs/Rebuild runtime FX materials")]
        public static void BuildRuntimeFx()
        {
            Lit("HandSkin", new Color(0.46f, 0.31f, 0.22f), 0.38f, 0, null, FxDir);
            Lit("HandGlove", new Color(0.27f, 0.47f, 0.86f), 0.55f, 0, null, FxDir);
            Lit("SleeveCoat", new Color(0.93f, 0.94f, 0.95f), 0.12f, 0, null, FxDir);
            Lit("SleeveSweater", new Color(0.13f, 0.17f, 0.29f), 0.15f, 0, null, FxDir);
            Lit("CharSkin", new Color(0.36f, 0.23f, 0.16f), 0.35f, 0, null, FxDir);
            Lit("CharHair", new Color(0.06f, 0.05f, 0.05f), 0.3f, 0, null, FxDir);
            Lit("CharTop", new Color(0.55f, 0.75f, 0.9f), 0.2f, 0, null, FxDir);
            Lit("CharTrousers", new Color(0.12f, 0.15f, 0.25f), 0.2f, 0, null, FxDir);
            Lit("CharShoes", new Color(0.08f, 0.08f, 0.09f), 0.45f, 0, null, FxDir);
            Lit("CharCoat", new Color(0.96f, 0.96f, 0.97f), 0.15f, 0, null, FxDir);
            Lit("CharGoggles", new Color(0.25f, 0.5f, 0.9f), 0.85f, 0, null, FxDir);
            Lit("GuideGlow", new Color(0.12f, 0.8f, 0.55f), 0.6f, 0, new Color(0.15f, 0.95f, 0.62f) * 2.2f, FxDir);
            // Liquid stream: unlit, transparent, coloured by the LineRenderer's vertex colours.
            var stream = LoadOrCreate("Stream", Shader.Find("Universal Render Pipeline/Particles/Unlit"), FxDir);
            stream.SetFloat("_Surface", 1);
            stream.SetFloat("_Blend", 0);
            stream.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            stream.SetFloat("_DstBlend", (float)BlendMode.OneMinusSrcAlpha);
            stream.SetFloat("_ZWrite", 0);
            stream.SetColor("_BaseColor", Color.white);
            stream.EnableKeyword("_SURFACE_TYPE_TRANSPARENT");
            stream.renderQueue = (int)RenderQueue.Transparent;
            EditorUtility.SetDirty(stream);
            // Bubbles and steam: a soft round sprite (procedural texture saved as an asset).
            const string texPath = FxDir + "/BubbleSprite.png";
            if (!System.IO.File.Exists(texPath))
            {
                const int n = 64;
                var tex = new Texture2D(n, n, TextureFormat.RGBA32, false);
                for (int y = 0; y < n; y++)
                    for (int x = 0; x < n; x++)
                    {
                        float dx = (x + 0.5f) / n * 2 - 1, dy = (y + 0.5f) / n * 2 - 1, r = Mathf.Sqrt(dx * dx + dy * dy);
                        // Bright rim + faint centre, like a bubble; zero outside the circle.
                        float a = r > 1 ? 0 : Mathf.Clamp01(Mathf.SmoothStep(0.55f, 0.95f, r) * 0.9f + 0.15f) * Mathf.SmoothStep(1f, 0.92f, r);
                        tex.SetPixel(x, y, new Color(1, 1, 1, a));
                    }
                System.IO.File.WriteAllBytes(texPath, tex.EncodeToPNG());
                AssetDatabase.ImportAsset(texPath);
                var imp = (TextureImporter)AssetImporter.GetAtPath(texPath);
                imp.alphaIsTransparency = true; imp.mipmapEnabled = true; imp.wrapMode = TextureWrapMode.Clamp;
                imp.SaveAndReimport();
            }
            var bubble = LoadOrCreate("Bubble", Shader.Find("Universal Render Pipeline/Particles/Unlit"), FxDir);
            bubble.SetFloat("_Surface", 1);
            bubble.SetFloat("_Blend", 0);
            bubble.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            bubble.SetFloat("_DstBlend", (float)BlendMode.OneMinusSrcAlpha);
            bubble.SetFloat("_ZWrite", 0);
            bubble.SetColor("_BaseColor", Color.white);
            bubble.SetTexture("_BaseMap", AssetDatabase.LoadAssetAtPath<Texture2D>(texPath));
            bubble.EnableKeyword("_SURFACE_TYPE_TRANSPARENT");
            bubble.renderQueue = (int)RenderQueue.Transparent + 10;
            EditorUtility.SetDirty(bubble);
            AssetDatabase.SaveAssets();
        }

        // ── Store inventory materials (names used by catalog.json models) ─────
        public static Material PlasticRed => Lit("Plastic_Red", new Color(0.80f, 0.12f, 0.10f), 0.5f);
        public static Material PlasticYellow => Lit("Plastic_Yellow", new Color(0.98f, 0.80f, 0.12f), 0.5f);
        public static Material PlasticGreen => Lit("Plastic_Green", new Color(0.10f, 0.58f, 0.30f), 0.5f);
        public static Material PlasticOrange => Lit("Plastic_Orange", new Color(0.97f, 0.48f, 0.10f), 0.5f);
        public static Material PlasticPurple => Lit("Plastic_Purple", new Color(0.45f, 0.25f, 0.70f), 0.5f);
        public static Material PlasticPink => Lit("Plastic_Pink", new Color(0.95f, 0.45f, 0.62f), 0.5f);
        public static Material PlasticBlack => Lit("Plastic_Black", new Color(0.06f, 0.06f, 0.07f), 0.45f);
        public static Material PlasticBeige => Lit("Plastic_Beige", new Color(0.88f, 0.82f, 0.70f), 0.4f);
        public static Material PlasticLight => Lit("Plastic_LightGrey", new Color(0.78f, 0.80f, 0.83f), 0.5f);
        public static Material PlasticClear => Glass("Plastic_Clear", new Color(0.88f, 0.92f, 0.96f, 0.35f), 0.85f);
        public static Material Skin => Lit("Manikin_Skin", new Color(0.62f, 0.44f, 0.33f), 0.35f);
        public static Material Paper => Lit("Paper", new Color(0.96f, 0.95f, 0.91f), 0.1f);
        public static Material Cork => Lit("Cork", new Color(0.70f, 0.52f, 0.33f), 0.15f);
        public static Material Agar => Glass("Agar", new Color(0.92f, 0.80f, 0.45f, 0.75f), 0.9f);
        public static Material Aluminium => Lit("Aluminium", new Color(0.82f, 0.83f, 0.85f), 0.65f, 1f);
        public static Material Copper => Lit("Copper", new Color(0.78f, 0.45f, 0.28f), 0.7f, 1f);
        public static Material Lead => Lit("Lead", new Color(0.36f, 0.37f, 0.40f), 0.4f, 1f);
        public static Material Mattress => Lit("Mattress_Blue", new Color(0.22f, 0.38f, 0.58f), 0.3f);

        /// <summary>A material by the short name used in catalog.json models ("glass", "steel", "skin"…).</summary>
        public static Material Named(string key)
        {
            switch ((key ?? "").ToLowerInvariant())
            {
                case "glass": return GlassClear;
                case "amber": return GlassAmber;
                case "lens": return GlassLens;
                case "clear": return PlasticClear;
                case "white": return PlasticWhite;
                case "graphite": return PlasticGraphite;
                case "blue": return PlasticBlue;
                case "accentblue": return AccentBlue;
                case "rubber": return Rubber;
                case "steel": return SteelBrushed;
                case "steeldark": return SteelDark;
                case "brass": return Brass;
                case "fabric": return Fabric;
                case "wood": return Wood;
                case "ceramic": return Ceramic;
                case "board": return BoardGreen;
                case "beige": return PlasticBeige;
                case "light": return PlasticLight;
                case "red": return PlasticRed;
                case "yellow": return PlasticYellow;
                case "green": return PlasticGreen;
                case "orange": return PlasticOrange;
                case "purple": return PlasticPurple;
                case "pink": return PlasticPink;
                case "black": return PlasticBlack;
                case "skin": return Skin;
                case "paper": return Paper;
                case "cork": return Cork;
                case "agar": return Agar;
                case "alu": return Aluminium;
                case "copper": return Copper;
                case "lead": return Lead;
                case "mattress": return Mattress;
                default: return PlasticWhite;
            }
        }

        /// <summary>A glowing indicator / flame colour ("#22c55e").</summary>
        public static Material Emissive(string hex, float strength = 3f)
        {
            if (!ColorUtility.TryParseHtmlString(hex ?? "#22c55e", out var c)) c = Color.green;
            return Lit("Glow_" + (hex ?? "green").TrimStart('#'), c, 0.8f, 0, c * strength);
        }

        [MenuItem("ECH Labs/Rebuild materials")]
        public static void BuildAll()
        {
            _ = GlassClear; _ = GlassAmber; _ = GlassLens; _ = Liquid; _ = PlasticWhite; _ = PlasticGraphite; _ = PlasticBlue;
            _ = Rubber; _ = SteelBrushed; _ = SteelDark; _ = Brass; _ = EpoxyBlack; _ = CabinetWhite; _ = FloorTerrazzo; _ = WallPaint;
            _ = Ceiling; _ = AccentEmerald; _ = AccentBlue; _ = LightPanel; _ = Screen; _ = LedGreen; _ = LedRed; _ = Fabric; _ = Wood;
            _ = Ceramic; _ = BoardGreen; _ = ResistorBeige; _ = WireRed; _ = WireBlack; _ = Reticle; _ = Laser;
            foreach (var n in new[] { "red", "yellow", "green", "orange", "purple", "pink", "black", "beige", "light", "clear", "skin", "paper", "cork", "agar", "alu", "copper", "lead", "mattress" }) _ = Named(n);
            BuildRuntimeFx();
            AssetDatabase.SaveAssets();
        }

        /// <summary>Applies downloaded CC0 PBR textures (tools/asset-pipeline) when present.</summary>
        public static void ApplyDownloadedTextures()
        {
            Apply(FloorTerrazzo, "Terrazzo");
            Apply(Wood, "Wood");
            Apply(EpoxyBlack, "Epoxy");
            AssetDatabase.SaveAssets();
        }

        static void Apply(Material m, string set)
        {
            string dir = $"Assets/ECHLabs/Art/Downloaded/{set}";
            if (!Directory.Exists(dir)) return;
            var color = Find(dir, "_Color", "_albedo", "_diff");
            var normal = Find(dir, "_NormalGL", "_nor_gl", "_Normal");
            if (color) { m.SetTexture("_BaseMap", color); m.SetColor("_BaseColor", Color.white); }
            if (normal)
            {
                var imp = (TextureImporter)AssetImporter.GetAtPath(AssetDatabase.GetAssetPath(normal));
                if (imp.textureType != TextureImporterType.NormalMap) { imp.textureType = TextureImporterType.NormalMap; imp.SaveAndReimport(); }
                m.SetTexture("_BumpMap", normal);
                m.EnableKeyword("_NORMALMAP");
            }
            m.SetTextureScale("_BaseMap", new Vector2(2, 2));
            EditorUtility.SetDirty(m);
        }

        static Texture2D Find(string dir, params string[] tags)
        {
            foreach (var f in Directory.GetFiles(dir))
                foreach (var t in tags)
                    if (f.Replace('\\', '/').ToLowerInvariant().Contains(t.ToLowerInvariant()) && (f.EndsWith(".png") || f.EndsWith(".jpg")))
                        return AssetDatabase.LoadAssetAtPath<Texture2D>(f.Replace('\\', '/'));
            return null;
        }
    }
}
