import 'package:flutter/services.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:video_player_win/video_player_win.dart';

/// Deliver creation failures through the normal event stream so the upstream
/// controller can complete its creation lifecycle and dispose normally.
class VelaWindowsVideoPlayer extends WindowsVideoPlayer {
  static void registerWith() {
    if (VideoPlayerPlatform.instance is! VelaWindowsVideoPlayer) {
      VideoPlayerPlatform.instance = VelaWindowsVideoPlayer();
    }
  }

  int _failedId = -2;
  final _failures = <int, PlatformException>{};

  @override
  Future<int?> create(DataSource dataSource) async {
    try {
      final id = await super.create(dataSource);
      if (id != null) return id;
      throw PlatformException(code: 'video.create', message: '无法打开视频。');
    } catch (error) {
      final id = _failedId--;
      _failures[id] = error is PlatformException
          ? error
          : PlatformException(code: 'video.create', message: '无法打开视频。');
      return id;
    }
  }

  @override
  Stream<VideoEvent> videoEventsFor(int textureId) {
    final failure = _failures[textureId];
    return failure == null
        ? super.videoEventsFor(textureId).map((event) {
            // This plugin emits playback events without the newer isPlaying
            // field. Preserve the actual Media Foundation controller state.
            if (event.eventType == VideoEventType.isPlayingStateUpdate &&
                event.isPlaying == null) {
              return VideoEvent(
                eventType: VideoEventType.isPlayingStateUpdate,
                isPlaying: mControllerMap[textureId]?.value.isPlaying ?? false,
              );
            }
            return event;
          })
        : Stream<VideoEvent>.error(failure);
  }

  @override
  Future<void> dispose(int textureId) async {
    if (_failures.remove(textureId) != null) return;
    await super.dispose(textureId);
  }
}
