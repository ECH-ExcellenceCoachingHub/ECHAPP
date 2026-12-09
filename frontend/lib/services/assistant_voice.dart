import 'dart:async';
import 'dart:convert';
import 'package:audioplayers/audioplayers.dart';
import 'package:excellencecoachinghub/config/api_config.dart';
import 'package:excellencecoachinghub/widgets/rich_message_content.dart' show speakableText;
import 'package:firebase_auth/firebase_auth.dart' as firebase_auth;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;

/// Speaks AI assistant replies in the ElevenLabs voice used for course videos
/// (via POST /api/ai/tts), falling back to the device voice when the backend
/// has no ElevenLabs audio for it.
///
/// Every [AssistantVoice] shares one playback engine, so only one reply is
/// spoken at a time and speech keeps going when the widget that started it is
/// scrolled out of a list and disposed. Long replies are read in short chunks:
/// the first chunk starts quickly and the rest are fetched while it plays.
class AssistantVoice {
  AssistantVoice({this.onSpeakingChanged, this.stopOnDispose = true, this.deviceOnly = false}) {
    _engine.listeners.add(_onEngineChanged);
  }

  final void Function(bool speaking)? onSpeakingChanged;

  /// Whether disposing this voice stops speech it started. Message bubbles in a
  /// scrolling list pass false so scrolling does not cut the reply off.
  final bool stopOnDispose;

  /// Always use the free on-device voice, never the paid backend voice.
  /// Used for long texts such as lesson notes.
  final bool deviceOnly;

  static final _VoiceEngine _engine = _VoiceEngine();
  bool _lastReported = false;

  /// True while this voice's text is being prepared or spoken.
  bool get isSpeaking => _engine.speaking && identical(_engine.owner, this);

  Future<void> speak(String raw) => _engine.speak(raw, this, deviceOnly: deviceOnly);

  /// Stops whatever the assistant is saying.
  Future<void> stop() => _engine.stop();

  void dispose() {
    _engine.listeners.remove(_onEngineChanged);
    if (stopOnDispose && identical(_engine.owner, this)) _engine.stop();
  }

  void _onEngineChanged() {
    final now = isSpeaking;
    if (now == _lastReported) return;
    _lastReported = now;
    onSpeakingChanged?.call(now);
  }
}

class _VoiceEngine {
  final AudioPlayer _player = AudioPlayer();
  final FlutterTts _tts = FlutterTts();
  final Set<void Function()> listeners = {};
  bool _ttsConfigured = false;
  bool speaking = false;
  Object? owner;
  // Bumped on every speak/stop so a slow audio request cannot start playing
  // after the user has moved on.
  int _generation = 0;
  Completer<void>? _cancel;

  // Text -> audio URL, shared by every chat widget in the session.
  static final Map<String, String> _urlCache = {};
  static const int _chunkChars = 450;

  void _set(bool value, Object? newOwner) {
    speaking = value;
    owner = newOwner;
    for (final l in List.of(listeners)) {
      l();
    }
  }

  Future<void> speak(String raw, Object who, {bool deviceOnly = false}) async {
    // Replies are Markdown + LaTeX; read the words, not the symbols.
    final text = speakableText(raw)
        .replaceAll(RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]', unicode: true), '');
    if (text.trim().isEmpty) return;
    await stop();
    final generation = _generation;
    final cancel = _cancel = Completer<void>();
    _set(true, who);

    final chunks = _splitIntoChunks(text);
    try {
      Future<String?> fetch(String chunk) =>
          deviceOnly ? Future<String?>.value(null) : _fetchAudioUrl(chunk);
      Future<String?> nextUrl = fetch(chunks.first);
      for (var i = 0; i < chunks.length; i++) {
        final url = await nextUrl;
        if (generation != _generation) return;
        // Fetch the following chunk while this one plays.
        if (i + 1 < chunks.length) nextUrl = fetch(chunks[i + 1]);

        var played = false;
        if (url != null) played = await _playUrl(url, cancel);
        if (generation != _generation) return;
        if (!played) {
          await _configureDeviceVoice();
          if (generation != _generation) return;
          await Future.any([_tts.speak(chunks[i]), cancel.future]);
        }
        if (generation != _generation) return;
      }
    } catch (e) {
      print('Assistant voice failed: $e');
    } finally {
      if (generation == _generation) _set(false, null);
    }
  }

  Future<bool> _playUrl(String url, Completer<void> cancel) async {
    try {
      final done = _player.onPlayerComplete.first;
      await _player.play(UrlSource(url));
      await Future.any([done, cancel.future]);
      return true;
    } catch (e) {
      print('ElevenLabs audio playback failed, using device voice: $e');
      return false;
    }
  }

  Future<void> stop() async {
    _generation++;
    if (_cancel != null && !_cancel!.isCompleted) _cancel!.complete();
    try {
      await _player.stop();
    } catch (_) {}
    try {
      await _tts.stop();
    } catch (_) {}
    if (speaking) _set(false, null);
  }

  /// Splits text at paragraph and sentence boundaries into chunks short enough
  /// to synthesise quickly and to stay under device TTS length limits.
  static List<String> _splitIntoChunks(String text) {
    final sentences = <String>[];
    for (final para in text.split(RegExp(r'\n+'))) {
      final p = para.trim();
      if (p.isEmpty) continue;
      final parts = RegExp(r'[^.!?;:]+[.!?;:]*').allMatches(p).map((m) => m.group(0)!.trim());
      for (final s in parts) {
        if (s.isEmpty) continue;
        if (s.length <= _chunkChars) {
          sentences.add(s);
        } else {
          // A very long sentence: break on spaces.
          var rest = s;
          while (rest.length > _chunkChars) {
            var cut = rest.lastIndexOf(' ', _chunkChars);
            if (cut <= 0) cut = _chunkChars;
            sentences.add(rest.substring(0, cut).trim());
            rest = rest.substring(cut).trim();
          }
          if (rest.isNotEmpty) sentences.add(rest);
        }
      }
      // Mark the paragraph end so a heading is read as its own phrase.
      if (sentences.isNotEmpty && !RegExp(r'[.!?;:]$').hasMatch(sentences.last)) {
        sentences[sentences.length - 1] = '${sentences.last}.';
      }
    }
    final chunks = <String>[];
    var buf = StringBuffer();
    for (final s in sentences) {
      if (buf.isNotEmpty && buf.length + s.length + 1 > _chunkChars) {
        chunks.add(buf.toString());
        buf = StringBuffer();
      }
      if (buf.isNotEmpty) buf.write(' ');
      buf.write(s);
    }
    if (buf.isNotEmpty) chunks.add(buf.toString());
    return chunks.isEmpty ? [text] : chunks;
  }

  Future<String?> _fetchAudioUrl(String text) async {
    final cached = _urlCache[text];
    if (cached != null) return cached;
    try {
      final token = await firebase_auth.FirebaseAuth.instance.currentUser?.getIdToken();
      if (token == null) return null;
      final response = await http
          .post(
            Uri.parse('${ApiConfig.aiBaseUrl}/tts'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: json.encode({'text': text}),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return null;
      final url = json.decode(response.body)['audioUrl'] as String?;
      if (url != null) _urlCache[text] = url;
      return url;
    } catch (e) {
      print('Error fetching assistant speech: $e');
      return null;
    }
  }

  Future<void> _configureDeviceVoice() async {
    if (_ttsConfigured) return;
    _ttsConfigured = true;
    try {
      // Let each chunk finish before the next one starts.
      await _tts.awaitSpeakCompletion(true);
      await _tts.setLanguage('en-GB');
      await _tts.setSpeechRate(0.5);
      await _tts.setVolume(1.0);
      await _tts.setPitch(1.0);
    } catch (e) {
      print('Error configuring device voice: $e');
    }
    try {
      final voices = await _tts.getVoices as List;
      final british = voices.cast<Map>().where((v) =>
          v['locale'].toString().toLowerCase().contains('gb') ||
          v['name'].toString().toLowerCase().contains('british'));
      if (british.isNotEmpty) {
        final voice = british.first;
        await _tts.setVoice({'name': voice['name'], 'locale': voice['locale']});
      }
    } catch (e) {
      print('Error setting device voice: $e');
    }
  }
}
