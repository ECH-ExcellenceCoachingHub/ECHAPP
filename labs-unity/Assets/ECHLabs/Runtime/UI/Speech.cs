using System;
using System.Collections;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using UnityEngine;
using UnityEngine.Networking;

namespace ECHLabs.Runtime.UI
{
    /// <summary>
    /// Ineza's voice.
    ///  1. A natural voice from the server (ElevenLabs via POST /api/labs/voice, cached there and here),
    ///     played through an AudioSource so the mouth can follow the real loudness.
    ///  2. If the server can't speak (offline, Kinyarwanda, voice off) each platform's own voice:
    ///     Android TextToSpeech, browser speechSynthesis (WebGL), Windows System.Speech.
    /// IsSpeaking lets the demonstration wait for a sentence to finish before moving on.
    /// </summary>
    public static class Speech
    {
        public static bool Enabled = true;

        /// <summary>Asks the server for a voice file: text, lang → audio URL, or null. Set by LabSession.</summary>
        public static Func<string, string, Task<string>> Remote;

        /// <summary>True from Say() until the sentence has been spoken (or its estimated length has passed).</summary>
        public static bool IsSpeaking => player != null && player.Busy;

        /// <summary>0..1 loudness of the voice now; follows the real audio when it comes from the server.</summary>
        public static float Level => player != null ? player.Level : 0f;

        /// <summary>True when Level follows real audio (not an estimate).</summary>
        public static bool HasRealLevel => player != null && player.Source != null && player.Source.isPlaying;

        static VoicePlayer player;
        static string lastLang = "en";

#if UNITY_WEBGL && !UNITY_EDITOR
        [DllImport("__Internal")] static extern void ECHLabs_Speak(string text, string lang);
        [DllImport("__Internal")] static extern void ECHLabs_StopSpeaking();
        [DllImport("__Internal")] static extern int ECHLabs_IsSpeaking();
#endif

#if UNITY_ANDROID && !UNITY_EDITOR
        static AndroidJavaObject tts;
        static bool ready;
        sealed class InitListener : AndroidJavaProxy
        {
            public InitListener() : base("android.speech.tts.TextToSpeech$OnInitListener") { }
            public void onInit(int status) { ready = status == 0; }
        }
#endif

        public static void Init(string lang)
        {
            lastLang = string.IsNullOrEmpty(lang) ? "en" : lang;
            Player();
#if UNITY_ANDROID && !UNITY_EDITOR
            if (tts != null) return;
            try
            {
                using var unity = new AndroidJavaClass("com.unity3d.player.UnityPlayer");
                var activity = unity.GetStatic<AndroidJavaObject>("currentActivity");
                tts = new AndroidJavaObject("android.speech.tts.TextToSpeech", activity, new InitListener());
            }
            catch (Exception e) { Debug.LogWarning("[ECHLabs] TTS unavailable: " + e.Message); }
#elif (UNITY_STANDALONE_WIN || UNITY_EDITOR_WIN)
            WindowsVoice.Warm();
#endif
        }

        public static void Say(string text, string lang)
        {
            if (!Enabled || string.IsNullOrWhiteSpace(text)) return;
            lastLang = string.IsNullOrEmpty(lang) ? lastLang : lang;
            Player().Speak(text.Trim(), lastLang);
        }

        /// <summary>Fetch a sentence's audio ahead of time so it starts instantly when said.</summary>
        public static void Prefetch(string text, string lang)
        {
            if (!Enabled || string.IsNullOrWhiteSpace(text)) return;
            Player().Prefetch(text.Trim(), string.IsNullOrEmpty(lang) ? lastLang : lang);
        }

        public static void Stop()
        {
            player?.Halt();
            NativeStop();
        }

        static VoicePlayer Player()
        {
            if (player) return player;
            var go = new GameObject("ECH Voice");
            UnityEngine.Object.DontDestroyOnLoad(go);
            player = go.AddComponent<VoicePlayer>();
            return player;
        }

        // ---- platform voices (fallback) ----

        /// <summary>Speaks with the device voice; returns an estimate of how long it takes (0 = couldn't speak).</summary>
        internal static float NativeSay(string text, string lang)
        {
            float estimate = Mathf.Clamp(text.Length * 0.068f + 0.4f, 1f, 30f);
#if UNITY_WEBGL && !UNITY_EDITOR
            ECHLabs_Speak(text, lang == "rw" ? "rw-RW" : "en-GB");
            return estimate;
#elif UNITY_ANDROID && !UNITY_EDITOR
            if (tts == null || !ready) return 0f;
            try
            {
                using var locale = new AndroidJavaObject("java.util.Locale", lang == "rw" ? "rw" : "en", lang == "rw" ? "RW" : "GB");
                int res = tts.Call<int>("setLanguage", locale);
                if (res < 0 && lang == "rw") return 0f; // no Kinyarwanda voice: subtitles only
                tts.Call<int>("speak", text, 0 /* QUEUE_FLUSH */, null, "ech");
                return estimate;
            }
            catch (Exception e) { Debug.LogWarning("[ECHLabs] TTS failed: " + e.Message); return 0f; }
#elif (UNITY_STANDALONE_WIN || UNITY_EDITOR_WIN)
            if (lang == "rw") return 0f;
            return WindowsVoice.Say(text) ? estimate + 1.5f : 0f;
#else
            return 0f;
#endif
        }

        /// <summary>Whether the device voice is still talking, when the platform can tell (null = unknown).</summary>
        internal static bool? NativeBusy()
        {
#if UNITY_WEBGL && !UNITY_EDITOR
            return ECHLabs_IsSpeaking() != 0;
#elif UNITY_ANDROID && !UNITY_EDITOR
            try { return tts != null && tts.Call<bool>("isSpeaking"); } catch { return null; }
#elif (UNITY_STANDALONE_WIN || UNITY_EDITOR_WIN)
            return WindowsVoice.Busy;
#else
            return null;
#endif
        }

        internal static void NativeStop()
        {
#if UNITY_WEBGL && !UNITY_EDITOR
            ECHLabs_StopSpeaking();
#elif UNITY_ANDROID && !UNITY_EDITOR
            try { tts?.Call<int>("stop"); } catch { }
#elif (UNITY_STANDALONE_WIN || UNITY_EDITOR_WIN)
            WindowsVoice.Stop();
#endif
        }
    }

    /// <summary>Plays the voice, keeps a small cache of clips and tracks whether a sentence is still going.</summary>
    sealed class VoicePlayer : MonoBehaviour
    {
        public AudioSource Source;
        public float Level { get; private set; }

        const int CacheMax = 48;
        const float FetchTimeout = 7f;
        readonly Dictionary<string, AudioClip> cache = new();
        readonly Dictionary<string, Task<AudioClip>> inflight = new();
        readonly LinkedList<string> order = new();
        readonly float[] samples = new float[256];

        int generation;
        bool fetching;
        float nativeUntil;
        bool nativeActive;
        float remoteDownUntil;
        float syl;

        public bool Busy => fetching || (Source && Source.isPlaying) || NativeTalking();

        void Awake()
        {
            Source = gameObject.AddComponent<AudioSource>();
            Source.playOnAwake = false;
            Source.spatialBlend = 0f; // always clear, wherever the camera is
            Source.volume = 1f;
            Source.priority = 0;
        }

        bool NativeTalking()
        {
            if (!nativeActive) return false;
            float now = Time.unscaledTime;
            var busy = Speech.NativeBusy();
            // Platforms that can tell: trust them, but give the engine a moment to start.
            if (busy.HasValue && now - nativeStart > 0.6f && (busy.Value || now - nativeStart > 1.2f || !IsWindows))
            {
                if (!busy.Value || now > nativeUntil + 6f) nativeActive = false;
                return nativeActive;
            }
            if (now > nativeUntil) nativeActive = false;
            return nativeActive;
        }
        float nativeStart;
#if (UNITY_STANDALONE_WIN || UNITY_EDITOR_WIN)
        const bool IsWindows = true;
#else
        const bool IsWindows = false;
#endif

        public void Halt()
        {
            generation++;
            fetching = false;
            nativeActive = false;
            if (Source) Source.Stop();
        }

        public void Speak(string text, string lang)
        {
            Halt();
            Speech.NativeStop();
            int gen = generation;
            if (cache.TryGetValue(Key(text, lang), out var clip) && clip) { Play(clip); return; }
            if (CanRemote(lang)) StartCoroutine(FetchThenPlay(text, lang, gen));
            else SpeakNative(text, lang);
        }

        public void Prefetch(string text, string lang)
        {
            if (!CanRemote(lang)) return;
            var key = Key(text, lang);
            if (cache.ContainsKey(key) || inflight.ContainsKey(key)) return;
            inflight[key] = Fetch(text, lang);
        }

        bool CanRemote(string lang) => Speech.Remote != null && lang != "rw" && Time.unscaledTime >= remoteDownUntil;

        static string Key(string text, string lang) => lang + "|" + text;

        IEnumerator FetchThenPlay(string text, string lang, int gen)
        {
            fetching = true;
            var key = Key(text, lang);
            if (!inflight.TryGetValue(key, out var task)) inflight[key] = task = Fetch(text, lang);
            float t0 = Time.unscaledTime;
            while (!task.IsCompleted && Time.unscaledTime - t0 < FetchTimeout) yield return null;
            if (gen != generation) yield break; // something newer was said meanwhile
            fetching = false;
            var clip = task.IsCompleted && !task.IsFaulted ? task.Result : null;
            if (clip) { Play(clip); yield break; }
            remoteDownUntil = Time.unscaledTime + 90f; // don't make every line wait on a dead server
            SpeakNative(text, lang);
        }

        async Task<AudioClip> Fetch(string text, string lang)
        {
            var key = Key(text, lang);
            try
            {
                var url = await Speech.Remote(text, lang);
                if (string.IsNullOrEmpty(url)) return null;
                using var req = UnityWebRequestMultimedia.GetAudioClip(url, AudioType.MPEG);
                ((DownloadHandlerAudioClip)req.downloadHandler).streamAudio = false;
                req.timeout = 15;
                await req.SendWebRequest();
                if (req.result != UnityWebRequest.Result.Success) { Debug.LogWarning("[ECHLabs] voice download failed: " + req.error); return null; }
                var clip = DownloadHandlerAudioClip.GetContent(req);
                if (!clip || clip.length < 0.05f) return null;
                clip.name = "voice";
                Remember(key, clip);
                return clip;
            }
            catch (Exception e) { Debug.LogWarning("[ECHLabs] voice unavailable: " + e.Message); return null; }
            finally { inflight.Remove(key); }
        }

        void Remember(string key, AudioClip clip)
        {
            if (cache.ContainsKey(key)) return;
            cache[key] = clip;
            order.AddLast(key);
            while (order.Count > CacheMax)
            {
                var old = order.First.Value;
                order.RemoveFirst();
                if (cache.TryGetValue(old, out var c) && c && c != Source.clip) Destroy(c);
                cache.Remove(old);
            }
        }

        void Play(AudioClip clip)
        {
            Source.clip = clip;
            Source.Play();
        }

        void SpeakNative(string text, string lang)
        {
            float len = Speech.NativeSay(text, lang);
            if (len <= 0f) return; // no voice on this device: subtitles only
            nativeActive = true;
            nativeStart = Time.unscaledTime;
            nativeUntil = nativeStart + len;
        }

        void Update()
        {
            float target = 0f;
            if (Source && Source.isPlaying)
            {
                Source.GetOutputData(samples, 0);
                float sum = 0f;
                for (int i = 0; i < samples.Length; i++) sum += samples[i] * samples[i];
                target = Mathf.Clamp01(Mathf.Sqrt(sum / samples.Length) * 6f);
            }
            else if (nativeActive)
            {
                // No audio to measure: a natural-looking syllable rhythm.
                syl += Time.unscaledDeltaTime * 11f;
                target = 0.25f + 0.55f * Mathf.Abs(Mathf.Sin(syl)) * (0.6f + 0.4f * Mathf.PerlinNoise(syl * 0.3f, 0.5f));
            }
            Level = Mathf.Lerp(Level, target, 1f - Mathf.Exp(-Time.unscaledDeltaTime * 22f));
        }

        void OnApplicationQuit()
        {
#if (UNITY_STANDALONE_WIN || UNITY_EDITOR_WIN)
            WindowsVoice.Shutdown();
#endif
        }
    }

#if (UNITY_STANDALONE_WIN || UNITY_EDITOR_WIN)
    /// <summary>
    /// The Windows voice (System.Speech): each sentence is spoken by a hidden PowerShell that exits when
    /// it has finished, so "still speaking" is exact and stopping is just ending that process. No plugin needed.
    /// </summary>
    static class WindowsVoice
    {
        // Process.Start does not work in the player, so the process is started with CreateProcessW directly.
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct StartupInfo
        {
            public int cb; public string lpReserved, lpDesktop, lpTitle;
            public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
            public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct ProcessInfo { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool CreateProcessW(string app, System.Text.StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string cwd, ref StartupInfo si, out ProcessInfo pi);
        [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
        [DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr h, uint code);
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

        const uint CREATE_NO_WINDOW = 0x08000000, WAIT_TIMEOUT = 0x102;
        static IntPtr proc;
        static bool failed;

        const string Head =
            "$ErrorActionPreference='SilentlyContinue';" +
            "Add-Type -AssemblyName System.Speech;" +
            "$s=New-Object System.Speech.Synthesis.SpeechSynthesizer;" +
            "$v=$s.GetInstalledVoices()|%{$_.VoiceInfo}|?{$_.Gender -eq 'Female' -and $_.Culture.Name -like 'en*'}|Select-Object -First 1;" +
            "if($v){$s.SelectVoice($v.Name)};$s.Rate=0;$s.Volume=100;$s.Speak('";

        public static void Warm() { }

        public static bool Busy => proc != IntPtr.Zero && WaitForSingleObject(proc, 0) == WAIT_TIMEOUT;

        public static bool Say(string text)
        {
            if (failed) return false;
            Stop();
            try
            {
                string line = text.Replace('\n', ' ').Replace('\r', ' ').Replace("'", "''");
                string exe = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell", "v1.0", "powershell.exe");
                var cmd = new System.Text.StringBuilder("\"" + exe + "\" -NoProfile -NoLogo -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " +
                    Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(Head + line + "')")));
                var si = new StartupInfo { cb = Marshal.SizeOf<StartupInfo>() };
                if (!CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, false, CREATE_NO_WINDOW, IntPtr.Zero, null, ref si, out var pi))
                {
                    failed = true;
                    Debug.LogWarning("[ECHLabs] Windows voice unavailable (error " + Marshal.GetLastWin32Error() + ")");
                    return false;
                }
                CloseHandle(pi.hThread);
                proc = pi.hProcess;
                return true;
            }
            catch (Exception e) { failed = true; Debug.LogWarning("[ECHLabs] Windows voice unavailable: " + e.Message); return false; }
        }

        public static void Stop()
        {
            var p = proc; proc = IntPtr.Zero;
            if (p == IntPtr.Zero) return;
            if (WaitForSingleObject(p, 0) == WAIT_TIMEOUT) TerminateProcess(p, 0);
            CloseHandle(p);
        }

        public static void Shutdown() => Stop();
    }
#endif
}
