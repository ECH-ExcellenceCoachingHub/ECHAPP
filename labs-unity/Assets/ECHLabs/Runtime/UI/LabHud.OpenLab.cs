using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using ECHLabs.Core;
using Newtonsoft.Json.Linq;
using UnityEngine;
using UnityEngine.UIElements;

namespace ECHLabs.Runtime.UI
{
    /// <summary>
    /// Open lab (free mode) HUD: the store cupboard (sections, search, settings per item,
    /// "on your bench" with Put back), the lab notebook (readings checked against the
    /// instrument, notes, conclusion, safety slips) and the Finish flow. Everything is
    /// buttons so it works with mouse, touch, gaze and XR lasers alike.
    /// </summary>
    public sealed partial class LabHud
    {
        public event Action StoreRequested, NotebookRequested, FinishRequested;

        VisualElement storePanel, notebookPanel, freeRow;
        OpenLab openLab;
        Func<string, Dictionary<string, JToken>, string> takeItem;
        Func<string, bool> returnItem;
        Func<IEnumerable<(string id, string label)>> benchItems;
        string storeSection, storeSearch = "", notebookTab = "readings";

        bool finishAsked;
        public bool StoreOpen => storePanel != null && !storePanel.ClassListContains("hidden");

        void BuildOpenLab()
        {
            storePanel = El("store", root, "glass", "glass-strong", "hidden");
            storePanel.pickingMode = PickingMode.Position;
            notebookPanel = El("notebook", root, "glass", "glass-strong", "hidden");
            notebookPanel.pickingMode = PickingMode.Position;
        }

        /// <summary>The step card becomes the open-lab card: what to do, plus Store / Notebook / Finish.</summary>
        public void SetOpenLab(ScenarioDefinition def, OpenLab lab, Func<string, Dictionary<string, JToken>, string> take, Func<string, bool> putBack, Func<IEnumerable<(string id, string label)>> onBench)
        {
            openLab = lab; takeItem = take; returnItem = putBack; benchItems = onBench;
            progress.Clear();
            stepBadge.text = "OPEN LAB · " + RoomName(def.Environment).ToUpperInvariant();
            stepTitle.text = def.Title;
            stepTitle.RemoveFromClassList("hidden");
            stepText.text = string.IsNullOrWhiteSpace(def.Summary)
                ? "Open the store cupboard and take what you need. Carry out your investigation your way, record readings and notes in your notebook, then write a conclusion and tap Finish."
                : def.Summary + "\nTake what you need from the store cupboard. Record readings in your notebook, then Finish.";
            continueBtn.AddToClassList("hidden");
            freeRow?.RemoveFromHierarchy();
            freeRow = El("row", stepCard);
            freeRow.style.flexWrap = Wrap.Wrap;
            Btn("🗄  Store cupboard", () => StoreRequested?.Invoke(), freeRow, "btn", "btn-primary", "small");
            Btn("📓  Notebook", () => NotebookRequested?.Invoke(), freeRow, "btn", "btn-blue", "small");
            Btn("Finish", () => FinishRequested?.Invoke(), freeRow, "btn", "small");
            // PPE chips for whatever protective gear is taken.
            ppeRow.Clear();
        }

        public void RefreshPpe(LabWorld world)
        {
            ppeRow.Clear();
            foreach (var e in world.Definition.Equipment)
                if (Inventory.ArchOf(e.Type) == "wearable" || e.Type == "goggles" || e.Type == "labcoat" || e.Type == "gloves")
                {
                    var l = new Label(Inventory.Title(e.Type)).With("ppe");
                    l.name = "ppe-" + e.Id;
                    ppeRow.Add(l);
                }
        }

        static string RoomName(string env) => env switch
        {
            "ChemLab" => "Chemistry lab", "BioLab" => "Biology lab", "PhysicsLab" => "Physics lab", "NursingLab" => "Nursing skills lab", _ => env ?? "Lab",
        };

        // ─── Store cupboard ──────────────────────────────────────────────────

        public void ShowStore()
        {
            if (openLab == null) return;
            notebookPanel.AddToClassList("hidden");
            IsBlockingModal = true;
            RenderStore();
            storePanel.RemoveFromClassList("hidden");
        }

        public void HideStore()
        {
            storePanel.AddToClassList("hidden");
            IsBlockingModal = false;
        }

        void RenderStore(string detailType = null)
        {
            storePanel.Clear();
            var head = El("row", storePanel);
            var titles = El("col", head, "grow");
            titles.Add(new Label("STORE CUPBOARD").With("tiny", "emerald", "bold"));
            titles.Add(new Label($"{RoomName(openLab.Environment)} · {openLab.Store.Count} items in stock · {openLab.TakenCount} on your bench").With("step-title"));
            var search = new TextField { value = storeSearch };
            search.AddToClassList("store-search");
            search.RegisterValueChangedCallback(e => { storeSearch = e.newValue ?? ""; RenderItems(); });
            head.Add(search);
            Btn("Close", HideStore, head, "btn");

            var body = El("row", storePanel, "grow", "store-body");
            body.style.alignItems = Align.Stretch;
            var nav = new ScrollView(ScrollViewMode.Vertical);
            nav.AddToClassList("store-nav");
            body.Add(nav);
            var sections = SectionsInStore();
            storeSection ??= sections.FirstOrDefault();
            Btn($"On your bench ({openLab.TakenCount})", () => { storeSection = "__bench"; storeSearch = ""; RenderStore(); }, nav.contentContainer, "btn", "store-tab", storeSection == "__bench" ? "btn-suggested" : "btn-ghost");
            foreach (var s in sections)
            {
                string sec = s;
                int n = openLab.Store.Count(t => Inventory.Get(t)?.Section == sec);
                Btn($"{sec}  ·  {n}", () => { storeSection = sec; storeSearch = ""; RenderStore(); }, nav.contentContainer, "btn", "store-tab", sec == storeSection ? "btn-suggested" : "btn-ghost");
            }

            var list = new ScrollView(ScrollViewMode.Vertical);
            list.AddToClassList("store-list");
            list.name = "store-list";
            body.Add(list);
            if (detailType != null) RenderDetail(list.contentContainer, detailType); else RenderItems();
        }

        List<string> SectionsInStore()
        {
            var present = new HashSet<string>(openLab.Store.Select(t => Inventory.Get(t)?.Section).Where(s => s != null));
            var ordered = Inventory.Sections.Where(present.Contains).ToList();
            ordered.AddRange(present.Where(s => !ordered.Contains(s)).OrderBy(s => s));
            return ordered;
        }

        void RenderItems()
        {
            var list = storePanel.Q<ScrollView>("store-list");
            if (list == null) return;
            var c = list.contentContainer;
            c.Clear();
            if (storeSection == "__bench" && storeSearch.Length == 0)
            {
                var items = benchItems?.Invoke()?.ToList() ?? new List<(string, string)>();
                if (items.Count == 0) c.Add(new Label("Nothing taken yet. Choose a section on the left.").With("muted"));
                foreach (var (id, label) in items)
                {
                    var row = El("store-card", c);
                    row.style.flexDirection = FlexDirection.Row;
                    row.style.alignItems = Align.Center;
                    row.Add(new Label(label).With("grow", "wrap"));
                    string iid = id;
                    Btn("Put back", () => { if (returnItem?.Invoke(iid) == true) { Toast("Put back in the store.", true); RenderStore(); } }, row, "btn", "small");
                }
                return;
            }
            string q = storeSearch.Trim().ToLowerInvariant();
            var types = openLab.Store.Where(t =>
            {
                var it = Inventory.Get(t);
                if (it == null) return false;
                if (q.Length > 0) return (it.Title ?? "").ToLowerInvariant().Contains(q) || (it.Desc ?? "").ToLowerInvariant().Contains(q) || t.Contains(q);
                return it.Section == storeSection;
            }).ToList();
            if (types.Count == 0) c.Add(new Label(q.Length > 0 ? $"Nothing in this cupboard matches “{storeSearch}”." : "Empty.").With("muted"));
            var grid = El("store-grid", c);
            foreach (var t in types)
            {
                var it = Inventory.Get(t);
                var card = El("store-card", grid);
                card.Add(new Label(it.Title).With("bold", "wrap"));
                if (!string.IsNullOrEmpty(it.Desc)) card.Add(new Label(it.Desc).With("small", "muted", "wrap"));
                var row = El("row", card);
                string type = t;
                bool hasParams = (it.Params?.Count ?? 0) > 0;
                if (hasParams) Btn("Choose…", () => RenderStore(type), row, "btn", "small");
                Btn(hasParams ? "Take (default)" : "Take", () => Take(type, null), row, "btn", "btn-primary", "small");
            }
        }

        void Take(string type, Dictionary<string, JToken> choices)
        {
            string id = takeItem?.Invoke(type, choices);
            if (id != null) { Toast($"✓ {Inventory.Title(type)} is on your bench.", true); RenderStore(); }
        }

        /// <summary>Settings before taking: which solution, how much, what size, which drug…</summary>
        void RenderDetail(VisualElement c, string type)
        {
            var it = Inventory.Get(type);
            var choices = new Dictionary<string, JToken>();
            foreach (var p in it.Params) if (p["default"] != null) choices[(string)p["key"]] = p["default"].DeepClone();
            var back = El("row", c);
            Btn("‹ Back", () => RenderStore(), back, "btn", "small");
            back.Add(new Label(it.Title).With("step-title", "grow"));
            if (!string.IsNullOrEmpty(it.Desc)) c.Add(new Label(it.Desc).With("step-text"));
            // "Empty (clean and dry)": how much / how strong / how warm do not apply.
            var contentsOnly = new List<VisualElement>();
            void UpdateEmpty()
            {
                bool empty = choices.TryGetValue("solution", out var sol) && sol.Type == JTokenType.String && (string)sol == Materials.Empty;
                foreach (var b in contentsOnly) b.style.display = empty ? DisplayStyle.None : DisplayStyle.Flex;
            }
            foreach (var p in it.Params)
            {
                string key = (string)p["key"], label = (string)p["label"] ?? key, unit = (string)p["unit"] ?? "";
                var box = El("store-param", c);
                if (key == "conc" || key == "volume" || key == "temperature") contentsOnly.Add(box);
                box.Add(new Label(label.ToUpperInvariant()).With("tiny", "muted", "bold"));
                if ((string)p["type"] == "select" && p["options"] is JArray opts)
                {
                    var wrap = new ScrollView(ScrollViewMode.Vertical);
                    wrap.AddToClassList("store-options");
                    box.Add(wrap);
                    var buttons = new List<(Button b, JToken v)>();
                    foreach (var o in opts)
                    {
                        JToken v = o is JObject ob ? ob["value"] : o;
                        string text = o is JObject ob2 ? (string)ob2["label"] ?? v.ToString() : o.ToString();
                        var b = Btn(text, null, wrap.contentContainer, "btn", "small", "store-option");
                        buttons.Add((b, v));
                        b.clicked += () =>
                        {
                            choices[key] = v.DeepClone();
                            foreach (var (bb, vv) in buttons) bb.EnableInClassList("btn-suggested", JToken.DeepEquals(vv, choices[key]));
                            UpdateEmpty();
                        };
                        b.userData = (Action)(() => { choices[key] = v.DeepClone(); foreach (var (bb, vv) in buttons) bb.EnableInClassList("btn-suggested", JToken.DeepEquals(vv, choices[key])); });
                        b.EnableInClassList("btn-suggested", choices.TryGetValue(key, out var cur) && JToken.DeepEquals(cur, v));
                    }
                }
                else
                {
                    double min = (double?)p["min"] ?? 0, max = (double?)p["max"] ?? 100, step = (double?)p["step"] ?? 1;
                    double val = choices.TryGetValue(key, out var d) && (d.Type == JTokenType.Float || d.Type == JTokenType.Integer) ? (double)d : min;
                    var row = El("row", box);
                    var shown = new Label().With("value-number", "grow");
                    void Set(double v)
                    {
                        v = Math.Min(Math.Max(Math.Round(v / step) * step, min), max);
                        val = Math.Round(v, 6);
                        choices[key] = val;
                        shown.text = val.ToString(step < 1 ? (step < 0.1 ? "0.00" : "0.0") : "0", CultureInfo.InvariantCulture) + (unit.Length > 0 ? " " + unit : "");
                    }
                    Btn("−10", () => Set(val - step * 10), row, "btn", "small");
                    Btn("−", () => Set(val - step), row, "btn");
                    row.Add(shown);
                    Btn("+", () => Set(val + step), row, "btn");
                    Btn("+10", () => Set(val + step * 10), row, "btn", "small");
                    Set(val);
                }
            }
            UpdateEmpty();
            var go = El("row", c);
            go.style.justifyContent = Justify.FlexEnd;
            Btn("Take it to my bench", () => Take(type, choices), go, "btn", "btn-primary");
        }

        // ─── Notebook ────────────────────────────────────────────────────────

        public void ShowNotebook()
        {
            if (openLab == null) return;
            HideStore();
            RenderNotebook();
            notebookPanel.RemoveFromClassList("hidden");
        }
        public void HideNotebook() => notebookPanel.AddToClassList("hidden");
        public bool NotebookOpen => notebookPanel != null && !notebookPanel.ClassListContains("hidden");

        void RenderNotebook()
        {
            var nb = openLab.Notebook;
            notebookPanel.Clear();
            var head = El("row", notebookPanel);
            head.Add(new Label("LAB NOTEBOOK").With("tiny", "emerald", "bold", "grow"));
            Btn("Close", HideNotebook, head, "btn", "small");
            var tabs = El("row", notebookPanel);
            foreach (var (id, label) in new[] { ("readings", $"Readings ({nb.Readings.Count})"), ("notes", $"Notes ({nb.Notes.Count})"), ("conclusion", "Conclusion"), ("safety", $"Safety ({nb.Safety.Count})") })
            {
                string tab = id;
                Btn(label, () => { notebookTab = tab; RenderNotebook(); }, tabs, "btn", "small", notebookTab == id ? "btn-suggested" : "btn-ghost");
            }
            var body = new ScrollView(ScrollViewMode.Vertical);
            body.AddToClassList("notebook-body");
            notebookPanel.Add(body);
            var c = body.contentContainer;
            switch (notebookTab)
            {
                case "readings": RenderReadings(c); break;
                case "notes": RenderNotes(c); break;
                case "conclusion": RenderConclusion(c); break;
                default:
                    if (nb.Safety.Count == 0) c.Add(new Label("No safety slips so far. Keep it up!").With("emerald"));
                    foreach (var s in nb.Safety) c.Add(new Label($"⚠ {Clock(s.T)}  {s.Message}").With("small", "wrap", "danger"));
                    break;
            }
        }

        static string Clock(double t) { var ts = TimeSpan.FromSeconds(t); return $"{(int)ts.TotalMinutes:00}:{ts.Seconds:00}"; }

        void RenderReadings(VisualElement c)
        {
            Btn("+ Record a reading", () => PickInstrument(c), c, "btn", "btn-primary", "small");
            var nb = openLab.Notebook;
            if (nb.Readings.Count == 0) c.Add(new Label("Read an instrument (thermometer, balance, meter, BP monitor…) and write what it shows here.").With("muted", "small", "wrap"));
            for (int i = nb.Readings.Count - 1; i >= 0; i--)
            {
                var r = nb.Readings[i];
                var row = El("result-row", c);
                row.Add(new Label($"{Clock(r.T)}  {r.Label}").With("grow", "wrap", "small"));
                row.Add(new Label($"{OpenLab.Format(r.Value)} {r.Unit}").With("bold"));
                if (r.Truth.HasValue) row.Add(new Label(r.Ok ? "  ✓" : "  ✗").With(r.Ok ? "emerald" : "danger", "bold"));
            }
        }

        void PickInstrument(VisualElement c)
        {
            c.Clear();
            var back = El("row", c);
            Btn("‹ Back", RenderNotebook, back, "btn", "small");
            back.Add(new Label("What are you reading?").With("step-title"));
            int n = 0;
            foreach (var (id, label) in benchItems?.Invoke() ?? Enumerable.Empty<(string, string)>())
            {
                var opts = openLab.ReadingOptions(id);
                if (opts.Count == 0) continue;
                n++;
                c.Add(new Label(label).With("small", "muted", "bold"));
                var row = El("row", c);
                row.style.flexWrap = Wrap.Wrap;
                foreach (var o in opts)
                {
                    var opt = o;
                    Btn(o.ToString(), () => EnterValue(c, opt), row, "btn", "small");
                }
            }
            if (n == 0) c.Add(new Label("Take a measuring instrument from the store first (thermometer, balance, meter…).").With("muted", "wrap"));
        }

        void EnterValue(VisualElement c, ReadingOption o)
        {
            c.Clear();
            c.Add(new Label("RECORD A READING").With("tiny", "emerald", "bold"));
            c.Add(new Label(o.Label).With("step-title", "wrap"));
            string entry = "";
            var display = new Label("—").With("reading-display");
            c.Add(display);
            c.Add(new Label(o.Unit).With("muted", "small"));
            var feedback = new Label("").With("small", "wrap");
            var pad = El("keypad", c);
            foreach (var k in new[] { "7", "8", "9", "4", "5", "6", "1", "2", "3", "−", "0", "." })
            {
                string key = k;
                Btn(key, () =>
                {
                    if (key == "−") entry = entry.StartsWith("-") ? entry.Substring(1) : "-" + entry;
                    else if (key == "." && entry.Contains(".")) return;
                    else if (entry.Length < 10) entry += key;
                    display.text = entry.Length == 0 ? "—" : entry;
                }, pad, "btn", "key");
            }
            c.Add(feedback);
            var row = El("row", c);
            Btn("Delete", () => { if (entry.Length > 0) entry = entry.Substring(0, entry.Length - 1); display.text = entry.Length == 0 ? "—" : entry; }, row, "btn", "grow");
            Btn("Cancel", RenderNotebook, row, "btn");
            Btn("Write it down", () =>
            {
                if (!double.TryParse(entry, NumberStyles.Float, CultureInfo.InvariantCulture, out var v)) { feedback.text = "Enter a number first."; return; }
                var r = openLab.Record(o, v);
                Toast(r.Truth.HasValue && !r.Ok ? $"Recorded — but check again: the display shows {OpenLab.Format(r.Truth.Value)} {o.Unit}." : "Recorded in your notebook.", r.Ok || !r.Truth.HasValue);
                RenderNotebook();
            }, row, "btn", "btn-primary", "grow");
        }

        void RenderNotes(VisualElement c)
        {
            var field = new TextField { multiline = true };
            field.AddToClassList("notebook-text");
            c.Add(field);
            var row = El("row", c);
            Btn("Add note", () => { openLab.AddNote(field.value); RenderNotebook(); }, row, "btn", "btn-primary", "small");
            foreach (var quick in new[] { "Colour change seen.", "Bubbles of gas given off.", "A precipitate formed.", "The temperature rose.", "No visible change." })
            {
                string q = quick;
                Btn(q, () => { openLab.AddNote(q); RenderNotebook(); }, row, "btn", "small");
            }
            row.style.flexWrap = Wrap.Wrap;
            for (int i = openLab.Notebook.Notes.Count - 1; i >= 0; i--)
                c.Add(new Label($"{Clock(openLab.Notebook.Notes[i].T)}  {openLab.Notebook.Notes[i].Text}").With("small", "wrap"));
        }

        void RenderConclusion(VisualElement c)
        {
            c.Add(new Label("What did you find out? Use your readings as evidence, and say what you would improve.").With("muted", "small", "wrap"));
            var field = new TextField { multiline = true, value = openLab.Notebook.Conclusion ?? "" };
            field.AddToClassList("notebook-text");
            field.AddToClassList("notebook-conclusion");
            c.Add(field);
            var row = El("row", c);
            Btn("Save", () => { openLab.SetConclusion(field.value); Toast("Conclusion saved.", true); }, row, "btn", "btn-primary", "small");
            // Without a keyboard (VR / gaze): a first draft from the readings, to edit later.
            Btn("Draft from my readings", () =>
            {
                var nb = openLab.Notebook;
                var lines = nb.Readings.Take(8).Select(r => $"{r.Label} = {OpenLab.Format(r.Value)} {r.Unit}".Trim());
                string draft = nb.Readings.Count == 0 ? "I observed: " + string.Join(" ", nb.Notes.Select(n => n.Text))
                    : "My results: " + string.Join("; ", lines) + ". These show that ";
                field.value = draft;
                openLab.SetConclusion(draft);
            }, row, "btn", "small");
        }

        /// <summary>Asks before finishing an open lab (and reminds about a missing conclusion).</summary>
        public void ConfirmFinish(Action finish)
        {
            HideStore(); HideNotebook();
            quizPanel.Clear();
            IsBlockingModal = true;
            finishAsked = true;
            quizPanel.Add(new Label("FINISH THE LAB?").With("tiny", "emerald", "bold"));
            var nb = openLab?.Notebook;
            string missing = nb == null ? "" : string.IsNullOrWhiteSpace(nb.Conclusion) || nb.Conclusion.Length < 10 ? "You haven't written a conclusion yet — it counts towards your score." : nb.Readings.Count + nb.Notes.Count == 0 ? "Your notebook is empty — record some readings or notes first." : "Your notebook will be handed in to your teacher.";
            quizPanel.Add(new Label(missing).With("quiz-prompt"));
            var row = El("row", quizPanel);
            Btn("Keep working", () => { quizPanel.AddToClassList("hidden"); IsBlockingModal = false; finishAsked = false; }, row, "btn", "grow");
            if (nb != null && (string.IsNullOrWhiteSpace(nb.Conclusion) || nb.Conclusion.Length < 10)) Btn("Write conclusion", () => { quizPanel.AddToClassList("hidden"); IsBlockingModal = false; finishAsked = false; notebookTab = "conclusion"; ShowNotebook(); }, row, "btn", "btn-blue", "grow");
            Btn("Finish", () => { quizPanel.AddToClassList("hidden"); IsBlockingModal = false; finishAsked = false; finish(); }, row, "btn", "btn-primary", "grow");
            quizPanel.RemoveFromClassList("hidden");
        }

        /// <summary>Keeps the open panels in step with the bench (after taking or putting back).</summary>
        public void RefreshOpenLab()
        {
            if (NotebookOpen && notebookTab == "safety") RenderNotebook();
        }
    }
}
