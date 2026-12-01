import 'package:shared_preferences/shared_preferences.dart';

/// Lightweight local analytics for the "Apply This Knowledge in Real Life"
/// feature. Events are persisted to SharedPreferences and can be flushed to
/// the backend when an analytics endpoint is available.
class RealWorldAnalytics {
  RealWorldAnalytics._();
  static final RealWorldAnalytics instance = RealWorldAnalytics._();

  static const String _key = 'real_world_analytics_events';

  Future<void> _write(List<Map<String, dynamic>> events) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getStringList(_key) ?? <String>[];
    existing.addAll(events.map((e) => e.toString()));
    // Keep only the last 500 events
    if (existing.length > 500) {
      existing.removeRange(0, existing.length - 500);
    }
    await prefs.setStringList(_key, existing);
  }

  Future<void> trackEvent(String event, {Map<String, dynamic>? params}) async {
    final entry = <String, dynamic>{
      'event': event,
      'timestamp': DateTime.now().toIso8601String(),
    };
    if (params != null) {
      entry.addAll(params);
    }
    await _write([entry]);
  }

  Future<void> trackButtonClick({String? lessonId, String? courseId}) async {
    await trackEvent('real_world_button_click',
        params: {'lessonId': lessonId, 'courseId': courseId});
  }

  Future<void> trackDialogOpen({String? lessonId, String? courseId}) async {
    await trackEvent('real_world_dialog_open',
        params: {'lessonId': lessonId, 'courseId': courseId});
  }

  Future<void> trackDialogClose({String? lessonId, String? courseId}) async {
    await trackEvent('real_world_dialog_close',
        params: {'lessonId': lessonId, 'courseId': courseId});
  }

  Future<void> trackFollowUpQuestion(
      {String? lessonId, String? courseId, required String question}) async {
    await trackEvent('real_world_follow_up',
        params: {'lessonId': lessonId, 'courseId': courseId, 'question': question});
  }
}
