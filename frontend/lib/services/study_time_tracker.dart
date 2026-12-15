import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../config/api_config.dart';
import 'infrastructure/api_client.dart';

/// Counts the time a lesson is open in the foreground and reports it to the
/// server once a minute (POST /enrollments/activity). The school learning
/// report shows it per student, split into time at school and at home.
///
/// [current] returns the course and lesson being studied, or null while the
/// lesson is still loading (that time is kept and sent with the next report).
class StudyTimeTracker {
  StudyTimeTracker(this.current);

  final ({String courseId, String lessonId})? Function() current;

  static const _interval = Duration(seconds: 60);
  final Stopwatch _watch = Stopwatch();
  Duration _reported = Duration.zero;

  /// Foreground time since [start] (the lesson screen saves the lesson as
  /// done after a minute).
  Duration get openFor => _reported + _watch.elapsed;
  Timer? _timer;
  AppLifecycleListener? _life;

  void start() {
    _watch.start();
    _timer ??= Timer.periodic(_interval, (_) => _flush());
    _life ??= AppLifecycleListener(
      onResume: _watch.start,
      onHide: () {
        _watch.stop();
        _flush();
      },
    );
  }

  /// Stop counting and send what is left.
  void stop() {
    _timer?.cancel();
    _timer = null;
    _life?.dispose();
    _life = null;
    _watch.stop();
    _flush();
  }

  void _flush() {
    final where = current();
    final seconds = _watch.elapsed.inSeconds;
    if (where == null || where.courseId.isEmpty || seconds < 5) return;
    _reported += Duration(seconds: seconds);
    _watch.reset(); // keeps running if it was running
    unawaited(_send(where.courseId, where.lessonId, seconds));
  }

  static Future<void> _send(String courseId, String lessonId, int seconds) async {
    try {
      await ApiClient().post(
        '${ApiConfig.baseUrl}/enrollments/activity',
        body: jsonEncode({'courseId': courseId, 'lessonId': lessonId, 'seconds': seconds}),
      ).timeout(const Duration(seconds: 15));
    } catch (e) {
      debugPrint('StudyTimeTracker: could not report $seconds s: $e');
    }
  }
}
