import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// Where a video is: sent by the players while they play.
class VideoPosition {
  const VideoPosition(this.videoId, this.position, this.duration);
  final String videoId;
  final Duration position;
  final Duration duration;

  /// 0..1, or 0 while the length is unknown.
  double get fraction => duration.inMilliseconds <= 0 ? 0 : position.inMilliseconds / duration.inMilliseconds;
}

class VideoProgressService {
  static const String _prefix = 'video_progress_';

  final StreamController<VideoPosition> _positions = StreamController<VideoPosition>.broadcast();

  /// Positions of the playing video (the lesson screen saves a lesson as done
  /// once 80% of its video has been watched).
  Stream<VideoPosition> get positions => _positions.stream;

  void report(String? videoId, Duration position, Duration? duration) {
    if (videoId == null || duration == null || duration <= Duration.zero) return;
    _positions.add(VideoPosition(videoId, position, duration));
  }

  Future<void> saveProgress(String videoId, Duration position) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('$_prefix$videoId', position.inSeconds);
  }

  Future<Duration> getProgress(String videoId) async {
    final prefs = await SharedPreferences.getInstance();
    final seconds = prefs.getInt('$_prefix$videoId') ?? 0;
    return Duration(seconds: seconds);
  }

  Future<void> clearProgress(String videoId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_prefix$videoId');
  }
}

final videoProgressService = VideoProgressService();
