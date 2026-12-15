import 'package:excellencecoachinghub/services/video_progress_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('players report positions; 80% of a video is reached', () async {
    final service = VideoProgressService();
    final got = <VideoPosition>[];
    final sub = service.positions.listen(got.add);

    service.report('v1', const Duration(seconds: 40), const Duration(seconds: 100));
    service.report('v1', const Duration(seconds: 80), const Duration(seconds: 100));
    // Unknown length or no id: ignored, never counts as watched.
    service.report('v1', const Duration(seconds: 80), Duration.zero);
    service.report(null, const Duration(seconds: 80), const Duration(seconds: 100));
    await Future<void>.delayed(Duration.zero);

    expect(got.length, 2);
    expect(got.first.fraction, closeTo(0.4, 1e-9));
    expect(got.last.fraction >= 0.8, isTrue);
    await sub.cancel();
  });
}
