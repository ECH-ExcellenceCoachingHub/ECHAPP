using System;
using System.Collections.Generic;
using ECHLabs.Core;
using ECHLabs.Runtime.Equipment;
using ECHLabs.Runtime.UI;
using UnityEngine;

namespace ECHLabs.Runtime.Interaction
{
    /// <summary>
    /// Turns "point + select" from the active rig into Intents:
    ///   select equipment → contextual action menu → (value slider | choose receiver | immediate) → Intent.
    /// Guided mode highlights the action and receiver the current step expects.
    /// </summary>
    public sealed class InteractionController : MonoBehaviour
    {
        public LayerMask equipmentMask = ~0;
        public float maxDistance = 12f;
        public bool guided = true;

        public IPointerSource Rig { get; private set; }
        public EquipmentView Hovered { get; private set; }

        Func<Intent, Feedback> send;
        Func<StepSpec> currentStep;
        LabHud hud;
        Dictionary<string, EquipmentView> views;

        EquipmentView pendingSource;
        IntentType pendingIntent;
        float lastLiveSend;
        double? pendingLiveValue;

        public event Action<EquipmentView, IntentType> ActionPerformed;
        /// <summary>Every successful action with its receiver and feedback (hands, sound, haptics, graphs).</summary>
        public event Action<Intent, EquipmentView, EquipmentView, Feedback> Performed;
        /// <summary>First-person hands (null in headset mode, where the student's real hands are tracked).</summary>
        public HandsRig hands;
        /// <summary>Equipment picked up and waiting for a receiver ("Pour the NaOH into…").</summary>
        public EquipmentView PendingSource => pendingSource;

        float lastSelectTime = -1;
        EquipmentView lastSelected;
        const float DoubleTapSeconds = 0.38f;

        public void Init(Func<Intent, Feedback> sendIntent, Func<StepSpec> step, LabHud labHud, Dictionary<string, EquipmentView> equipmentViews)
        {
            send = sendIntent;
            currentStep = step;
            hud = labHud;
            views = equipmentViews;
            hud.ActionChosen += OnActionChosen;
            hud.Cancelled += CancelPending;
        }

        public void SetRig(IPointerSource rig)
        {
            Rig?.Activate(false);
            Rig = rig;
            Rig.Activate(true);
            hud.SetWorldSpace(rig.WorldSpaceUI, rig.Camera);
            CancelPending();
        }

        void Update()
        {
            if (Rig == null || send == null) return;

            // Throttled live updates from sliders (tap opening, voltage knob).
            if (pendingLiveValue.HasValue && Time.unscaledTime - lastLiveSend > 0.08f && pendingSource)
            {
                send(Intent.Of(pendingIntent, pendingSource.EquipmentId, null, pendingLiveValue));
                pendingLiveValue = null;
                lastLiveSend = Time.unscaledTime;
            }

            EquipmentView hit = null;
            bool overUi = false;
            Vector3? surface = null;
            if (Rig.TryGetRay(out var ray))
            {
                if (Rig.WorldSpaceUI) overUi = hud.RaycastSurface(ray, out _);
                else if (Rig.ScreenPosition.HasValue) overUi = hud.IsOverUi(Rig.ScreenPosition.Value);
                if (!overUi && Physics.Raycast(ray, out var info, maxDistance, equipmentMask, QueryTriggerInteraction.Collide))
                    hit = info.collider.GetComponentInParent<EquipmentView>();
                // Carrying something: a free, level spot of a bench (or the floor) can take it.
                if (!overUi && !hit && pendingSource && PlacesOnSurface(pendingSource, pendingIntent)
                    && Physics.Raycast(ray, out var s, maxDistance, ~0, QueryTriggerInteraction.Ignore)
                    && s.normal.y > 0.7f && !s.collider.GetComponentInParent<EquipmentView>() && SpotAllowed(pendingSource, s.point))
                    surface = s.point;
            }
            UpdateMarker(surface);

            if (hit != Hovered)
            {
                if (Hovered && Hovered != pendingSource) Hovered.SetHighlight(false);
                Hovered = hit;
                if (Hovered) Hovered.SetHighlight(true);
                hud.SetTooltip(Hovered ? Hovered.Label : null);
            }
            Rig.SetHoverTarget(overUi ? (object)hud : Hovered);

            if (!Rig.SelectPressed) return;
            if (overUi)
            {
                if (Rig.WorldSpaceUI && Rig.TryGetRay(out var r2)) hud.ClickSurface(r2);
                return; // flat-screen UI handles its own clicks
            }
            if (pendingSource)
            {
                CompleteWithReceiver(Hovered, surface);
                return;
            }
            // Double-tap / double-click an object: zoom straight in for a close look.
            if (Hovered && Hovered == lastSelected && Time.unscaledTime - lastSelectTime < DoubleTapSeconds)
            {
                lastSelected = null;
                hud.HideActions();
                hud.RequestInspect(Hovered);
                return;
            }
            // The store cupboard opens straight away (open lab).
            if (Hovered && Hovered.Type == "store_cupboard") { hud.HideActions(); send(Intent.Of(IntentType.Select, Hovered.EquipmentId)); return; }
            lastSelected = Hovered;
            lastSelectTime = Time.unscaledTime;
            if (Hovered) OpenMenu(Hovered);
            else hud.HideActions();
        }

        void OpenMenu(EquipmentView view)
        {
            var step = currentStep();
            IntentType? suggested = null;
            if (guided && step?.Expect != null && step.Expect.Target == view.EquipmentId && Enum.TryParse<IntentType>(step.Expect.Intent, out var s)) suggested = s;
            var items = new List<LabHud.ActionItem>();
            foreach (var t in view.Intents) if (view.IsAvailable(t)) items.Add(new LabHud.ActionItem { Intent = t, Label = view.ActionLabel(t), Suggested = suggested == t });
            hud.ShowActions(view, items, Rig.ScreenPosition);
        }

        void OnActionChosen(EquipmentView view, IntentType intent)
        {
            if (intent == IntentType.Type)
            {
                // Terminals: commands as large buttons (works with gaze and VR, no keyboard needed).
                hud.ShowCommands(view.Label, view.Commands, cmd => Perform(new Intent { Type = IntentType.Type, Target = view.EquipmentId, Text = cmd }, view, null));
                return;
            }
            if (view.TryGetValueRange(intent, out var range))
            {
                pendingSource = view;
                pendingIntent = intent;
                if (range.Live) hands?.BeginAdjust(view, intent);
                hands?.AdjustValue(Mathf.InverseLerp(range.Min, range.Max, range.Default));
                hud.ShowValue(view.Label, range, v =>
                {
                    if (range.Live) pendingLiveValue = v;
                    hands?.AdjustValue(Mathf.InverseLerp(range.Min, range.Max, (float)v));
                }, v =>
                {
                    hands?.EndAdjust();
                    Perform(Intent.Of(intent, view.EquipmentId, null, v), view, null, animate: !range.Live);
                    pendingSource = null;
                    pendingLiveValue = null;
                });
                return;
            }
            bool needsReceiver = view.NeedsReceiver(intent) || intent == IntentType.Move || intent == IntentType.Grab && view.GrabPlacesSomewhere;
            if (needsReceiver)
            {
                pendingSource = view;
                pendingIntent = intent;
                view.SetHighlight(true);
                var step = currentStep();
                string suggestion = guided && step?.Expect != null && step.Expect.Target == view.EquipmentId && step.Expect.Into != null && views.TryGetValue(step.Expect.Into, out var into) ? into.Label : null;
                hud.ShowPrompt(intent == IntentType.Pour ? $"{PourVerb(view)} the {view.Label} into…"
                             : intent == IntentType.Connect ? $"Connect the {view.Label} to…"
                             : $"Move the {view.Label}: tap a free spot on the bench, or what to put it in / on…", suggestion);
                if (suggestion != null) views[step.Expect.Into].SetHighlight(true);
                return;
            }
            Perform(Intent.Of(intent, view.EquipmentId), view, null);
        }

        static string PourVerb(EquipmentView v) => v.Type == "solid_jar" ? "Add a spatula of" : v.Type == "dropper_bottle" || v.Type == "indicator" || v.Type == "stain" ? "Add drops of" : "Pour";

        /// <summary>Things being moved or placed can also go onto a free spot of a bench.</summary>
        static bool PlacesOnSurface(EquipmentView src, IntentType intent) => intent == IntentType.Move || intent == IntentType.Grab && src.GrabPlacesSomewhere;

        /// <summary>Bench things go on benches and tables; only floor equipment (trolleys, frames, bins) on the floor.</summary>
        static bool SpotAllowed(EquipmentView src, Vector3 p)
            => p.y > 0.4f || (Inventory.Get(src.Type)?.Place == "floor");

        static string Spot(Vector3 p) => string.Format(System.Globalization.CultureInfo.InvariantCulture, "{0:0.###},{1:0.###},{2:0.###}", p.x, p.y, p.z);

        void CompleteWithReceiver(EquipmentView receiver, Vector3? surface = null)
        {
            var src = pendingSource;
            var intent = pendingIntent;
            if (!src) { CancelPending(); return; }
            // Tapping the item itself puts it down where it was.
            if (receiver == src) { CancelPending(); return; }
            if (intent == IntentType.Pour)
            {
                // Nothing chosen, or something that cannot take it: keep holding it and say why (no spill).
                if (!receiver) { hud.Toast($"Choose what to {PourVerb(src).ToLowerInvariant()} the {src.Label} into — or press Cancel.", false); return; }
                if (src.World != null && !Materials.CanPourInto(src.World, src.EquipmentId, receiver.EquipmentId))
                {
                    hud.Toast($"The {receiver.Label} can't take that — choose a beaker, flask, tube or other container.", false);
                    return;
                }
            }
            if (intent == IntentType.Move && !receiver && !surface.HasValue)
            {
                hud.Toast("Tap a free spot on a bench, or the thing to put it in / on.", false);
                return;
            }
            CancelPending();
            // Put down on a spot of the bench.
            if (!receiver && surface.HasValue && PlacesOnSurface(src, intent))
            {
                Perform(Intent.Of(IntentType.Move, src.EquipmentId, null, null, Spot(surface.Value)), src, null);
                return;
            }
            if (intent == IntentType.Pour && receiver && src.World != null && AskAmount(src, receiver)) return;
            if (intent == IntentType.Connect && receiver && src.World != null && AskJoin(src, receiver)) return;
            Perform(Intent.Of(intent, src.EquipmentId, receiver ? receiver.EquipmentId : null), src, receiver);
        }

        /// <summary>
        /// Pouring / adding: the student chooses how much (mL, g or drops) before anything moves —
        /// at most what the source holds and what still fits in the receiver.
        /// </summary>
        bool AskAmount(EquipmentView src, EquipmentView receiver)
        {
            var choice = Materials.PourAmount(src.World, src.EquipmentId, receiver.EquipmentId);
            if (choice == null) return false;
            double def = choice.Default;
            // Guided steps that ask for a particular amount start the slider there.
            var step = currentStep();
            var want = guided && step?.Expect != null && step.Expect.Target == src.EquipmentId ? step.Expect.Value : null;
            if (want != null && (want.Min.HasValue || want.Max.HasValue))
                def = ((want.Min ?? want.Max.Value) + (want.Max ?? want.Min.Value)) / 2 / choice.ToValue;
            var range = new ValueRange
            {
                Min = (float)choice.Min, Max = (float)choice.Max, Step = (float)choice.Step,
                Default = (float)Math.Min(Math.Max(def, choice.Min), choice.Max),
                Unit = choice.Unit, Label = $"{choice.Label} into the {receiver.Label}", Live = false,
            };
            string verb = choice.Unit == "g" ? "Add" : choice.Unit == "drops" ? "Add drops" : choice.Label.StartsWith("Volume to draw") ? "Draw up" : "Pour";
            string note = choice.ReceiverFull ? $"The {receiver.Label} is already full — it will overflow." : null;
            receiver.SetHighlight(true);
            hud.ShowValue(src.Label, range, null, v =>
            {
                receiver.SetHighlight(false);
                Perform(Intent.Of(IntentType.Pour, src.EquipmentId, receiver.EquipmentId, Math.Round(v * choice.ToValue, 4)), src, receiver);
            }, verb, note);
            return true;
        }

        /// <summary>
        /// Wiring one component to another: in series with it (same branch, same current) or
        /// across it (in parallel, same voltage). Meters keep their own meaning (ammeter in series,
        /// voltmeter across), so they are not asked.
        /// </summary>
        bool AskJoin(EquipmentView src, EquipmentView receiver)
        {
            if (!CircuitBoardLogic.IsElement(src.World, src.EquipmentId) || !CircuitBoardLogic.IsElement(src.World, receiver.EquipmentId)) return false;
            // A guided step that asks for exactly this connection is not interrupted.
            var step = currentStep();
            if (guided && step?.Expect != null && step.Expect.Target == src.EquipmentId && step.Expect.Into == receiver.EquipmentId) return false;
            receiver.SetHighlight(true);
            hud.ShowChoice($"Connect the {src.Label}", $"How should the {src.Label} join the {receiver.Label}?", new[]
            {
                ("In parallel (across it)", "Side by side: both get the same voltage; the current splits."),
                ("In series (in its branch)", "One after the other: the same current flows through both."),
            }, k =>
            {
                receiver.SetHighlight(false);
                Perform(Intent.Of(IntentType.Connect, src.EquipmentId, receiver.EquipmentId, null, k == 0 ? "parallel" : "series"), src, receiver);
            });
            return true;
        }

        /// <summary>
        /// The demonstrator (and tests) act through exactly the same path as the student, so the demo
        /// shows the real hands, pours and animations. <paramref name="sendTo"/> is the demo's runtime.
        /// </summary>
        public Feedback PerformScripted(Intent intent, Func<Intent, Feedback> sendTo, bool animate = true)
        {
            if (views == null || !views.TryGetValue(intent.Target, out var src)) return sendTo(intent);
            EquipmentView receiver = intent.Into != null && views.TryGetValue(intent.Into, out var r) ? r : null;
            return Perform(intent, src, receiver, animate, sendTo);
        }

        Feedback Perform(Intent intent, EquipmentView src, EquipmentView receiver, bool animate = true, Func<Intent, Feedback> sendTo = null)
        {
            var fb = (sendTo ?? send)(intent);
            if (fb.Kind != FeedbackKind.Impossible)
            {
                // Visual follow-through (the science already happened in LabWorld).
                // Moving looks like picking up and placing; emptying like tipping it out.
                var shown = intent.Type == IntentType.Move ? Intent.Of(IntentType.Grab, intent.Target, intent.Into)
                          : intent.Type == IntentType.Empty ? Intent.Of(IntentType.Pour, intent.Target) : intent;
                if (animate) hands?.Play(shown, src, receiver);
                if (intent.Type == IntentType.Pour && src is ContainerView c) c.PlayPour(receiver);
                if (intent.Type == IntentType.Empty && src is ContainerView ce) ce.PlayPour(null);
                if (intent.Type == IntentType.Grab && src is FlaskView f && receiver) f.PlaceAt(receiver.Attach);
                if (intent.Type == IntentType.Connect && src is GenericView g && receiver) g.ConnectTo(receiver.Attach);
                if (intent.Type == IntentType.Grab && src is GenericView g2 && receiver) g2.ConnectTo(receiver.Attach);
                // Used on the receiver and taken back (splint test, flame-test loop): show it held at the mouth.
                if (intent.Type == IntentType.Grab && receiver && src is GenericView gh && src.World != null
                    && (src.World.Str(src.EquipmentId, "placedIn") ?? src.World.Str(src.EquipmentId, "in") ?? src.World.Str(src.EquipmentId, "from")) != receiver.EquipmentId)
                    gh.HoldAt(EquipmentGeometry.Mouth(receiver) + Vector3.up * 0.006f, animate ? 5f : 2f); // long enough to see the pop / flame colour
                if (intent.Type == IntentType.Grab && src.Type == "funnel" && receiver == null && views != null)
                    foreach (var v in views.Values) if (v is BuretteView bv && src is GenericView gf) gf.ConnectTo(bv.topPoint ? bv.topPoint : bv.transform);
                if (intent.Type == IntentType.Connect && receiver && src.TryGetComponent<CableRenderer>(out var cable)) cable.ConnectTo(receiver.Attach);
                if (intent.Type == IntentType.Release && src.TryGetComponent<CableRenderer>(out var cable2)) cable2.ConnectTo(null);
                if (intent.Type == IntentType.Inspect) hud.RequestInspect(src);
                ActionPerformed?.Invoke(src, intent.Type);
                Performed?.Invoke(intent, src, receiver, fb);
            }
            hud.HideActions();
            return fb;
        }

        LineRenderer marker;

        /// <summary>A ring on the bench where the carried item will be put down.</summary>
        void UpdateMarker(Vector3? at)
        {
            if (!at.HasValue || !pendingSource) { if (marker) marker.enabled = false; return; }
            if (!marker)
            {
                var go = new GameObject("PlaceMarker");
                marker = go.AddComponent<LineRenderer>();
                marker.loop = true;
                marker.useWorldSpace = true;
                marker.positionCount = 40;
                marker.widthMultiplier = 0.006f;
                marker.shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
                marker.receiveShadows = false;
                var mat = Resources.Load<Material>("FX/Stream");
                if (mat) marker.sharedMaterial = mat;
                marker.startColor = marker.endColor = new Color(0.063f, 0.725f, 0.506f, 0.95f);
            }
            float r = Mathf.Clamp(pendingSource.Footprint * 0.5f, 0.025f, 0.3f);
            for (int i = 0; i < marker.positionCount; i++)
            {
                float a = i * Mathf.PI * 2f / marker.positionCount;
                marker.SetPosition(i, at.Value + new Vector3(Mathf.Cos(a) * r, 0.004f, Mathf.Sin(a) * r));
            }
            marker.enabled = true;
        }

        public void CancelPending()
        {
            if (marker) marker.enabled = false;
            if (pendingSource) hands?.EndAdjust();
            if (pendingSource) pendingSource.SetHighlight(false);
            if (views != null) foreach (var v in views.Values) if (v != Hovered) v.SetHighlight(false);
            pendingSource = null;
            pendingLiveValue = null;
            hud?.HidePrompt();
        }
    }
}
