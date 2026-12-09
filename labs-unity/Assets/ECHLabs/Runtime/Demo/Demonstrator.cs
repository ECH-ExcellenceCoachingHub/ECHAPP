using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Animations;
using UnityEngine.Playables;
using UnityEngine.Rendering;

namespace ECHLabs.Runtime.Demo
{
    /// <summary>
    /// The full-body lab demonstrator ("Ineza") who introduces each activity in the real lab: walks in,
    /// waves, explains, then turns and points at each piece of equipment (arm and head aimed by IK)
    /// before the first-person demo. Model: Resources/Characters/Instructor.glb, a MakeHuman (CC0)
    /// person in a white lab top, wraparound safety spectacles and a name badge, all built by
    /// tools/avatars/build_avatars.py, with the old Quaternius demonstrator's animations retargeted onto
    /// her Mixamo skeleton. She blinks and moves her lips while she talks (ARKit blendshapes). Animations
    /// are played through the Playables API, so no Animator Controller asset is needed.
    /// </summary>
    [DefaultExecutionOrder(150)] // IK after the animation pass
    public sealed class Demonstrator : MonoBehaviour
    {
        public const string Name = "Ineza";
        const float Height = 1.66f;

        Animator animator;
        PlayableGraph graph;
        AnimationMixerPlayable mixer;
        readonly Dictionary<string, int> slots = new Dictionary<string, int>();
        readonly List<AnimationClip> clipList = new List<AnimationClip>();
        readonly List<bool> loops = new List<bool>();
        int active = -1;
        float[] weights;

        Transform model, head, upperR, lowerR, wristR, footL, footLEnd, hips, chest;
        Vector3 headFwdLocal, hipsFwdLocal;
        Quaternion modelBaseLocal;
        float yawFix;
        float pointW, lookW;
        Vector3 pointTarget, lookTarget;
        bool pointing, looking;
        Renderer[] renderers;
        readonly Dictionary<string, List<(SkinnedMeshRenderer r, int i, float full)>> shapes = new Dictionary<string, List<(SkinnedMeshRenderer, int, float)>>();
        float talking, talkLeft, talkPhase, blinkLeft, nextBlink = 1.5f;

        public Transform Head => head;

        /// <summary>Returns null when the character asset is not in this build (the intro is then skipped).</summary>
        public static Demonstrator Spawn()
        {
            var prefab = Resources.Load<GameObject>("Characters/Instructor");
            var clips = Resources.LoadAll<AnimationClip>("Characters/Instructor");
            if (!prefab || clips == null || clips.Length == 0) return null;
            var root = new GameObject("Demonstrator " + Name);
            var model = Instantiate(prefab, root.transform);
            model.name = "Model";
            var d = root.AddComponent<Demonstrator>();
            d.Setup(model.transform, clips);
            return d;
        }

        void Setup(Transform m, AnimationClip[] clips)
        {
            model = m;
            animator = m.GetComponentInChildren<Animator>() ?? m.gameObject.AddComponent<Animator>();
            animator.applyRootMotion = false;
            head = Find("Head"); upperR = Find("RightArm"); lowerR = Find("RightForeArm"); wristR = Find("RightHand");
            footL = Find("LeftFoot"); footLEnd = Find("LeftToeBase"); hips = Find("Hips"); chest = Find("Spine2");

            // Real-world size and facing (+Z forward on the root).
            renderers = m.GetComponentsInChildren<Renderer>();
            var b = Bounds();
            if (b.size.y > 0.1f) m.localScale *= Height / b.size.y;
            b = Bounds();
            m.position += new Vector3(transform.position.x - b.center.x, transform.position.y - b.min.y, transform.position.z - b.center.z);
            if (footL && footLEnd)
            {
                var fwd = footLEnd.position - footL.position; fwd.y = 0;
                if (fwd.sqrMagnitude > 1e-6f) m.rotation = Quaternion.FromToRotation(fwd.normalized, transform.forward) * m.rotation;
            }
            if (head) headFwdLocal = Quaternion.Inverse(head.rotation) * transform.forward;
            if (hips) hipsFwdLocal = Quaternion.Inverse(hips.rotation) * transform.forward;
            modelBaseLocal = m.localRotation;


            // Playables: every clip we use on one mixer, cross-faded by weight.
            graph = PlayableGraph.Create("Demonstrator");
            graph.SetTimeUpdateMode(DirectorUpdateMode.GameTime);
            var output = AnimationPlayableOutput.Create(graph, "anim", animator);
            var wanted = new[] { ("Idle", "|Idle_Neutral", true), ("Walk", "|Walk", true), ("Wave", "|Wave", false), ("Interact", "|Interact", false) };
            foreach (var (key, suffix, loop) in wanted)
                foreach (var c in clips)
                    if (c.name.EndsWith(suffix)) { slots[key] = clipList.Count; clipList.Add(c); loops.Add(loop); break; }
            mixer = AnimationMixerPlayable.Create(graph, clipList.Count);
            for (int i = 0; i < clipList.Count; i++)
            {
                var p = AnimationClipPlayable.Create(graph, clipList[i]);
                graph.Connect(p, 0, mixer, i);
            }
            weights = new float[clipList.Count];
            output.SetSourcePlayable(mixer);
            Play("Idle", 0f);
            mixer.SetInputWeight(slots.TryGetValue("Idle", out int idle) ? idle : 0, 1f);
            // Pose her in the idle stance and face her forward, then tailor the coat to that pose
            // (the clip's skeleton differs from the file's rest pose, so measuring at rest misplaces it).
            graph.Evaluate(0f);
            for (int i = 0; i < 4; i++) { CorrectYaw(1f); graph.Evaluate(0f); }
            foreach (var r in renderers) { r.shadowCastingMode = ShadowCastingMode.On; if (r is SkinnedMeshRenderer s) s.updateWhenOffscreen = true; }
            foreach (var r in m.GetComponentsInChildren<SkinnedMeshRenderer>(true))
                if (r.sharedMesh)
                    for (int i = 0; i < r.sharedMesh.blendShapeCount; i++)
                    {
                        string n = r.sharedMesh.GetBlendShapeName(i);
                        if (!shapes.TryGetValue(n, out var list)) shapes[n] = list = new List<(SkinnedMeshRenderer, int, float)>();
                        list.Add((r, i, FullWeight(r.sharedMesh, i)));
                    }
            graph.Play();
        }

        Transform Find(string bone) => FindDeep(model, bone);

        static Transform FindDeep(Transform t, string n)
        {
            if (t.name == n) return t;
            for (int i = 0; i < t.childCount; i++) { var r = FindDeep(t.GetChild(i), n); if (r) return r; }
            return null;
        }

        Bounds Bounds()
        {
            var b = renderers[0].bounds;
            foreach (var r in renderers) b.Encapsulate(r.bounds);
            return b;
        }

        // ─── Face: blinking and talking ──────────────────────────────────────

        /// <summary>She moves her lips for about as long as the line takes to say.</summary>
        public void Talk(string text) => talkLeft = Mathf.Clamp((text?.Length ?? 0) * 0.062f, 0.6f, 14f);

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

        void Face(float dt)
        {
            nextBlink -= dt;
            if (nextBlink <= 0f) { blinkLeft = 0.15f; nextBlink = Random.Range(2f, 5.5f); }
            float blink = 0f;
            if (blinkLeft > 0f) { blinkLeft -= dt; blink = Mathf.Sin(Mathf.Clamp01(1f - blinkLeft / 0.15f) * Mathf.PI) * 100f; }
            Shape("eyeBlinkLeft", blink); Shape("eyeBlinkRight", blink);

            // Syllable-like jaw and lip movement (two mixed rates so it doesn't look mechanical), easing out at the end.
            float jaw = 0f, round = 0f;
            talking = Mathf.MoveTowards(talking, UI.Speech.IsSpeaking ? 1f : 0f, dt * 6f);
            if (UI.Speech.IsSpeaking || talking > 0f)
            {
                // Follow the voice itself: the jaw opens with its loudness, the lips round on a slower rhythm.
                talkLeft = 0f;
                talkPhase += dt;
                float level = UI.Speech.Level;
                jaw = (4f + 30f * level) * talking;
                round = Mathf.Max(0f, Mathf.Sin(talkPhase * 3.7f)) * 18f * level * talking;
            }
            else if (talkLeft > 0f)
            {
                talkLeft -= dt;
                talkPhase += dt;
                float env = Mathf.Clamp01(talkLeft * 3f);
                float syl = Mathf.Abs(Mathf.Sin(talkPhase * 11f)) * 0.7f + Mathf.Abs(Mathf.Sin(talkPhase * 6.3f + 1.1f)) * 0.3f;
                jaw = (6f + 22f * syl) * env;
                round = Mathf.Max(0f, Mathf.Sin(talkPhase * 3.7f)) * 22f * env;
            }
            // At rest the lips stay closed (mouthClose against the jaw) with a slight friendly smile.
            Shape("jawOpen", jaw); Shape("mouthFunnel", round); Shape("mouthClose", jaw > 0.5f ? jaw * 0.15f : 0f);
            Shape("mouthSmileLeft", 8f); Shape("mouthSmileRight", 8f);
        }

        // ─── Animation ───────────────────────────────────────────────────────

        public void Play(string key, float fade = 0.25f)
        {
            if (!slots.TryGetValue(key, out int i)) return;
            if (i == active) return;
            active = i;
            var p = mixer.GetInput(i);
            p.SetTime(0);
            fadeTime = Mathf.Max(fade, 0.001f);
            if (fade <= 0) for (int k = 0; k < weights.Length; k++) weights[k] = k == i ? 1 : 0;
        }

        public float Length(string key) => slots.TryGetValue(key, out int i) ? clipList[i].length : 1f;

        float fadeTime = 0.25f;

        public void PointAt(Vector3? target) { pointing = target.HasValue; if (target.HasValue) pointTarget = target.Value; }
        public void LookAt(Vector3? target) { looking = target.HasValue; if (target.HasValue) lookTarget = target.Value; }

        /// <summary>Turn smoothly to face a point (on the floor plane).</summary>
        public void Face(Vector3 point, float dt, float speed = 4f)
        {
            var d = point - transform.position; d.y = 0;
            if (d.sqrMagnitude < 1e-4f) return;
            transform.rotation = Quaternion.Slerp(transform.rotation, Quaternion.LookRotation(d), 1f - Mathf.Exp(-dt * speed));
        }

        public void SetVisible(bool on) { foreach (var r in renderers) if (r) r.enabled = on; }

        void Update()
        {
            if (!graph.IsValid()) return;
            float dt = Time.deltaTime;
            for (int i = 0; i < weights.Length; i++)
            {
                weights[i] = Mathf.MoveTowards(weights[i], i == active ? 1f : 0f, dt / fadeTime);
                mixer.SetInputWeight(i, weights[i]);
                var p = mixer.GetInput(i);
                double len = clipList[i].length;
                if (len > 0 && p.GetTime() > len) p.SetTime(loops[i] ? p.GetTime() % len : len);
            }
            Face(dt);
            pointW = Mathf.MoveTowards(pointW, pointing ? 1f : 0f, dt * 2.5f);
            lookW = Mathf.MoveTowards(lookW, looking ? 1f : 0f, dt * 3f);
        }

        void LateUpdate()
        {
            // Some clips turn the whole body inside the animation (Idle_Neutral stands ~70° sideways).
            // Keep the hips facing where the character should face, whatever the clip does.
            CorrectYaw(Mathf.Clamp01(Time.deltaTime * 6f));
            // Arm: point straight at the target (a slightly bent elbow), blended over the animation.
            if (pointW > 0.001f && upperR && lowerR && wristR)
            {
                var a = upperR.position;
                float la = Vector3.Distance(a, lowerR.position), lb = Vector3.Distance(lowerR.position, wristR.position);
                var dir = (pointTarget - a).normalized;
                var elbowGoal = a + dir * la + Vector3.down * 0.03f;
                upperR.rotation = Quaternion.Slerp(upperR.rotation, Quaternion.FromToRotation(lowerR.position - a, elbowGoal - a) * upperR.rotation, pointW);
                var e = lowerR.position;
                var wristGoal = e + (pointTarget - e).normalized * lb;
                lowerR.rotation = Quaternion.Slerp(lowerR.rotation, Quaternion.FromToRotation(wristR.position - e, wristGoal - e) * lowerR.rotation, pointW);
            }
            // Head: look at the student or the equipment (limited, like a real neck).
            if (lookW > 0.001f && head)
            {
                var face = head.rotation * headFwdLocal;
                var to = lookTarget - head.position;
                var turn = Quaternion.FromToRotation(face, to);
                turn.ToAngleAxis(out float ang, out var axis);
                if (ang > 180) ang -= 360;
                turn = Quaternion.AngleAxis(Mathf.Clamp(ang, -60f, 60f), axis);
                head.rotation = Quaternion.Slerp(head.rotation, turn * head.rotation, lookW * 0.8f);
            }
        }

        void CorrectYaw(float gain)
        {
            if (!hips) return;
            var hf = hips.rotation * hipsFwdLocal; hf.y = 0;
            if (hf.sqrMagnitude < 1e-4f) return;
            float err = Vector3.SignedAngle(hf, transform.forward, Vector3.up);
            yawFix = Mathf.Clamp(yawFix + err * gain, -150f, 150f);
            model.localRotation = Quaternion.AngleAxis(yawFix, Vector3.up) * modelBaseLocal;
        }

        void OnDestroy()
        {
            if (graph.IsValid()) graph.Destroy();
        }
    }
}
