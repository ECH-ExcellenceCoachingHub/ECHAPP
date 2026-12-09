using System.Collections.Generic;
using UnityEngine;

namespace ECHLabs.Runtime.Equipment
{
    /// <summary>
    /// The real 3D patient lying on the bed of the patient_manikin (Art/Characters/Patient.glb, built by
    /// tools/avatars/build_avatars.py). The editor places him once (<see cref="Lay"/>); at runtime he follows
    /// the simulated physiology (Core/Nursing.cs PatientLogic) so students can assess him by looking:
    /// breathing at the real rate and depth, eyes by AVPU, a grimace when in pain, a mouth that gasps when
    /// hypoxic, bluish skin at low SpO₂ and in arrest, pallor in shock or hypoglycaemia, sweat with fever or
    /// low glucose, chest compressions during CPR, and his head turning to the student when alert.
    /// </summary>
    public sealed class PatientAvatar : MonoBehaviour
    {
        /// <summary>The character root, a child of the bed.</summary>
        public Transform model;

        const float ModelHeight = 1.84f;   // Mugisha, standing
        const float MattressTop = 0.63f;   // bed model (inventory/nursing.js patient_manikin)
        const float HeadZ = -0.80f;        // head on the pillow
        const float BackDepth = 0.11f;     // hips joint above the mattress

        EquipmentView view;
        Transform spine1, spine2, head;
        Quaternion spine1Base, spine2Base, headBase;
        Vector3 spine2PosBase;
        readonly Dictionary<string, List<(SkinnedMeshRenderer r, int i, float full)>> shapes = new Dictionary<string, List<(SkinnedMeshRenderer, int, float)>>();
        readonly List<(Renderer r, int index, Color color, float rough)> skin = new List<(Renderer, int, Color, float)>();
        MaterialPropertyBlock block;
        float placedScale = -1f, breath, cpr, blinkLeft, nextBlink = 2f, look;
        Quaternion lookRot = Quaternion.identity;
        bool ready;

        static readonly int BaseColorFactor = Shader.PropertyToID("baseColorFactor");
        static readonly int RoughnessFactor = Shader.PropertyToID("roughnessFactor");
        static readonly int URPBaseColor = Shader.PropertyToID("_BaseColor");
        static readonly int URPSmoothness = Shader.PropertyToID("_Smoothness");

        /// <summary>Lays the (already supine-posed) character flat on the mattress, head on the pillow, at a scale.</summary>
        public static void Lay(Transform model, float scale)
        {
            var bed = model.parent;
            model.localScale = Vector3.one * scale;
            // The character stands facing +Z: his up goes towards the head end of the bed (-Z), his face to the ceiling.
            model.localRotation = Quaternion.LookRotation(Vector3.up, Vector3.back);
            model.localPosition = Vector3.zero;
            var hips = Find(model, "Hips");
            var headBone = Find(model, "Head");
            if (!hips || !headBone) return;
            var h = bed.InverseTransformPoint(hips.position);
            var hd = bed.InverseTransformPoint(headBone.position);
            model.localPosition = new Vector3(-h.x, MattressTop + BackDepth * scale - h.y, HeadZ - hd.z);
        }

        public static Transform Find(Transform t, string n)
        {
            if (t.name == n) return t;
            for (int i = 0; i < t.childCount; i++) { var r = Find(t.GetChild(i), n); if (r) return r; }
            return null;
        }

        void Init()
        {
            ready = true;
            view = GetComponent<EquipmentView>();
            if (!model) return;
            spine1 = Find(model, "Spine1"); spine2 = Find(model, "Spine2"); head = Find(model, "Head");
            if (spine1) spine1Base = spine1.localRotation;
            if (spine2) { spine2Base = spine2.localRotation; spine2PosBase = spine2.localPosition; }
            if (head) headBase = head.localRotation;
            block = new MaterialPropertyBlock();
            foreach (var r in model.GetComponentsInChildren<SkinnedMeshRenderer>(true))
            {
                var mesh = r.sharedMesh;
                if (mesh)
                    for (int i = 0; i < mesh.blendShapeCount; i++)
                    {
                        string n = mesh.GetBlendShapeName(i);
                        if (!shapes.TryGetValue(n, out var list)) shapes[n] = list = new List<(SkinnedMeshRenderer, int, float)>();
                        list.Add((r, i, FullWeight(r.sharedMesh, i)));
                    }
                var mats = r.sharedMaterials;
                for (int m = 0; m < mats.Length; m++)
                    if (mats[m] && mats[m].name.ToLowerInvariant().Contains("skin"))
                    {
                        var mat = mats[m];
                        var c = mat.HasProperty(BaseColorFactor) ? mat.GetColor(BaseColorFactor) : mat.HasProperty(URPBaseColor) ? mat.GetColor(URPBaseColor) : Color.white;
                        float rough = mat.HasProperty(RoughnessFactor) ? mat.GetFloat(RoughnessFactor) : 0.6f;
                        skin.Add((r, m, c, rough));
                    }
            }
        }

        /// <summary>The weight at which a blendshape is fully applied: 100 in Unity's own imports, but 1 in
        /// glTFast's. Shape weights here are given in percent and scaled to it.</summary>
        static float FullWeight(Mesh mesh, int shape)
        {
            int frames = mesh.GetBlendShapeFrameCount(shape);
            return frames > 0 ? mesh.GetBlendShapeFrameWeight(shape, frames - 1) : 100f;
        }

        void Shape(string name, float weight)
        {
            if (shapes.TryGetValue(name, out var list))
                foreach (var (r, i, full) in list) r.SetBlendShapeWeight(i, Mathf.Clamp(weight, 0f, 100f) * 0.01f * full);
        }

        void Shape2(string stem, float weight) { Shape(stem + "Left", weight); Shape(stem + "Right", weight); }

        double Num(string key, double fallback) => view && view.World != null ? view.World.Num(view.EquipmentId, key, fallback) : fallback;
        string Str(string key) => view && view.World != null ? view.World.Str(view.EquipmentId, key) : null;

        /// <summary>Called by the equipment view every frame after the simulation tick.</summary>
        public void Tick(float dt)
        {
            if (!ready) Init();
            if (!model) return;

            float s = Mathf.Clamp((float)(Num("heightCm", 170) / (ModelHeight * 100f)), 0.55f, 1.05f);
            if (Mathf.Abs(s - placedScale) > 0.005f) { Lay(model, s); placedScale = s; }

            string rhythm = Str("rhythm") ?? "sinus";
            string avpu = Str("avpu") ?? "A";
            bool arrest = rhythm != "sinus";
            float rr = arrest ? 0f : (float)Num("rr", 16);
            float spo2 = (float)Num("spo2", 98), pain = (float)Num("pain", 0), sbp = (float)Num("sbp", 120);
            float glucose = (float)Num("glucose", 5.5), temp = (float)Num("tempC", 37), cprRate = (float)Num("cprRate", 0);

            // Bones back to the lying pose, then this frame's movements on top.
            if (spine1) spine1.localRotation = spine1Base;
            if (spine2) { spine2.localRotation = spine2Base; spine2.localPosition = spine2PosBase; }
            if (head) head.localRotation = headBase;
            var side = model.right;       // his left-right axis
            var ceiling = model.forward;  // where his chest faces

            // Breathing: faster and deeper when breathless or hypoxic; none in arrest.
            breath += dt * rr / 60f * Mathf.PI * 2f;
            float inhale = rr > 0 ? (1f - Mathf.Cos(breath)) * 0.5f : 0f;
            float depth = rr > 24 || spo2 < 90 ? 1.7f : rr < 10 ? 0.6f : 1f;
            if (spine1) spine1.rotation = Quaternion.AngleAxis(inhale * 1.6f * depth, side) * spine1.rotation;
            if (spine2) spine2.rotation = Quaternion.AngleAxis(-inhale * 0.8f * depth, side) * spine2.rotation;

            // CPR: the chest goes down 5–6 cm at the compression rate.
            if (cprRate > 0 && spine2)
            {
                cpr += dt * cprRate / 60f;
                float push = Mathf.Max(0f, Mathf.Sin(cpr * Mathf.PI * 2f));
                spine2.position -= ceiling * (0.05f * push * placedScale);
            }

            // Eyes: open when alert, heavy when confused, closed when only responding to voice/pain or unresponsive.
            float closed = arrest ? 100f : avpu switch { "C" => 40f, "V" => 75f, "P" => 100f, "U" => 100f, _ => 0f };
            nextBlink -= dt;
            if (nextBlink <= 0f && closed < 100f) { blinkLeft = 0.16f; nextBlink = Random.Range(2.5f, 6f) * (avpu == "C" ? 1.8f : 1f); }
            float blink = 0f;
            if (blinkLeft > 0f) { blinkLeft -= dt; blink = Mathf.Sin(Mathf.Clamp01(1f - blinkLeft / 0.16f) * Mathf.PI) * 100f; }
            Shape2("eyeBlink", Mathf.Max(closed, blink));

            // Face: pain grimace; gasping when hypoxic or breathless; slack jaw in arrest.
            bool aware = !arrest && (avpu == "A" || avpu == "C");
            float p = aware ? Mathf.Clamp01((pain - 3f) / 7f) : 0f;
            float wince = p * (0.8f + 0.2f * Mathf.Sin(Time.time * 1.3f));
            Shape2("browDown", 70f * wince); Shape("browInnerUp", 55f * wince);
            Shape2("eyeSquint", 60f * wince); Shape2("mouthStretch", 35f * wince); Shape2("mouthFrown", 30f * wince);
            float gasp = !arrest && (spo2 < 90 || rr > 26) ? 18f + 14f * inhale : 0f;
            Shape("jawOpen", arrest ? 14f : gasp);

            // Alert patients look at the student (limited like a real neck).
            var cam = Camera.main;
            look = Mathf.MoveTowards(look, avpu == "A" && !arrest && cam ? 1f : 0f, dt * 1.5f);
            if (head && cam && look > 0.001f)
            {
                var to = cam.transform.position - head.position;
                var turn = Quaternion.FromToRotation(ceiling, to);
                turn.ToAngleAxis(out float ang, out var axis);
                if (ang > 180f) ang -= 360f;
                var want = Quaternion.AngleAxis(Mathf.Clamp(ang, -35f, 35f) * look, axis);
                lookRot = Quaternion.Slerp(lookRot, want, 1f - Mathf.Exp(-dt * 3f));
                head.rotation = lookRot * head.rotation;
            }

            // Skin: cyanosis (low SpO₂, arrest), pallor (shock, hypoglycaemia), sweat (fever, low glucose).
            float blue = arrest ? 1f : Mathf.Clamp01((92f - spo2) / 14f);
            float pale = Mathf.Max(Mathf.Clamp01((90f - sbp) / 30f), glucose < 3.5f ? 0.6f : 0f);
            bool sweaty = glucose < 3.5f || temp > 38.4f;
            foreach (var (r, index, baseColor, rough) in skin)
            {
                var c = Color.Lerp(baseColor, new Color(baseColor.r * 0.78f, baseColor.g * 0.84f, baseColor.b * 1.0f, baseColor.a), blue * 0.8f);
                float grey = c.r * 0.3f + c.g * 0.59f + c.b * 0.11f;
                c = Color.Lerp(c, new Color(grey, grey, grey, c.a) * 1.12f, pale * 0.45f);
                r.GetPropertyBlock(block, index);
                block.SetColor(BaseColorFactor, c); block.SetColor(URPBaseColor, c);
                float rg = sweaty ? Mathf.Min(rough, 0.32f) : rough;
                block.SetFloat(RoughnessFactor, rg); block.SetFloat(URPSmoothness, 1f - rg);
                r.SetPropertyBlock(block, index);
            }
        }
    }
}
