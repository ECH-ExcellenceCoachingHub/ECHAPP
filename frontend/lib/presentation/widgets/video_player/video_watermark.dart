import 'package:flutter/material.dart';

/// ECH logo in the top-right corner of every video, shown for the whole
/// video: inline and in full screen. It sizes itself from the player box
/// (about 9% of its width), lets taps through to the player controls, and
/// is semi-transparent so it never hides the lesson.
///
/// Each player puts it where its full-screen view also draws it:
///   Chewie → ChewieController.overlay, better_player → configuration.overlay,
///   media_kit → the controls builder, YouTube → a Stack over the player.
class VideoWatermark extends StatelessWidget {
  const VideoWatermark({super.key, this.opacity = 0.55});

  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth.isFinite ? box.maxWidth : MediaQuery.sizeOf(context).width;
          final size = (w * 0.09).clamp(26.0, 84.0);
          final margin = (w * 0.025).clamp(6.0, 22.0);
          return Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: EdgeInsets.all(margin),
              child: Opacity(
                opacity: opacity,
                child: Image.asset(
                  'assets/logo.png',
                  width: size,
                  height: size,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  // A missing asset must never break playback.
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// For overlay slots that are not inside a Stack (Chewie / better_player
/// expect a plain widget filling the video box).
class VideoWatermarkLayer extends StatelessWidget {
  const VideoWatermarkLayer({super.key});

  @override
  Widget build(BuildContext context) => const Stack(fit: StackFit.expand, children: [VideoWatermark()]);
}
