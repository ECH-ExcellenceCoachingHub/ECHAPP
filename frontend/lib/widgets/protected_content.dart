import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../presentation/providers/auth_provider.dart';

/// Wraps course content (lessons, videos, notes) so it is harder to pass around:
///   - Android: no screenshots and no screen recording while it is open (FLAG_SECURE)
///   - every platform: a faint watermark with the viewer's student code / phone,
///     so a photo or recording of the screen shows whose account it came from
/// Staff previews (admins, teachers) are left as they are.
class ProtectedContent extends ConsumerStatefulWidget {
  const ProtectedContent({super.key, required this.child, this.enabled = true});
  final Widget child;
  final bool enabled;

  @override
  ConsumerState<ProtectedContent> createState() => _ProtectedContentState();
}

class _ProtectedContentState extends ConsumerState<ProtectedContent> {
  static const _channel = MethodChannel('ech/secure');
  // Several protected screens can be stacked (course → lesson); keep the flag until the last one closes.
  static int _open = 0;
  bool _holding = false;

  static bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> _set(bool on) async {
    try {
      await _channel.invokeMethod('setSecure', on);
    } catch (_) {
      // Older native build without the channel: nothing to do.
    }
  }

  bool get _active {
    final role = ref.read(authProvider).user?.role;
    return widget.enabled && role != 'admin' && role != 'instructor' && role != 'school_admin';
  }

  @override
  void initState() {
    super.initState();
    if (_supported && _active) {
      _holding = true;
      if (_open++ == 0) _set(true);
    }
  }

  @override
  void dispose() {
    if (_holding && --_open == 0) _set(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authProvider).user;
    if (!_active || user == null) return widget.child;
    final mark = [
      if ((user.studentCode ?? '').isNotEmpty) user.studentCode!
      else if ((user.phone ?? '').isNotEmpty) user.phone!
      else if (user.email.isNotEmpty) user.email,
      user.fullName,
    ].where((s) => s.trim().isNotEmpty).join(' · ');
    if (mark.isEmpty) return widget.child;
    return Stack(children: [
      widget.child,
      Positioned.fill(
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: RepaintBoundary(child: CustomPaint(painter: _WatermarkPainter(mark, Theme.of(context).brightness))),
          ),
        ),
      ),
    ]);
  }
}

/// Faint diagonal text repeated over the whole screen.
class _WatermarkPainter extends CustomPainter {
  _WatermarkPainter(this.text, this.brightness);
  final String text;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final color = (brightness == Brightness.dark ? Colors.white : Colors.black).withValues(alpha: 0.07);
    final tp = TextPainter(
      text: TextSpan(text: text, style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w600)),
      textDirection: TextDirection.ltr,
    )..layout();
    final stepX = tp.width + 70;
    const stepY = 120.0;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(-math.pi / 7);
    final reach = math.sqrt(size.width * size.width + size.height * size.height);
    var row = 0;
    for (var y = -reach / 2; y < reach / 2; y += stepY, row++) {
      final offset = row.isEven ? 0.0 : stepX / 2;
      for (var x = -reach / 2 - offset; x < reach / 2; x += stepX) {
        tp.paint(canvas, Offset(x, y));
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WatermarkPainter old) => old.text != text || old.brightness != brightness;
}
