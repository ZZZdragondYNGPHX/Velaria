import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Linux uses the same video_player lifecycle as the other native platforms.
class LinuxVideoPlayer extends VideoPlayerPlatform {
  static const _channel = MethodChannel('app.velaria/video');
  Future<void>? _initializing;
  final _failedPlayers = <int, PlatformException>{};
  int _nextFailedPlayer = -1;

  static void registerWith() {
    if (Platform.isLinux && VideoPlayerPlatform.instance is! LinuxVideoPlayer) {
      VideoPlayerPlatform.instance = LinuxVideoPlayer();
    }
  }

  @override
  Future<void> init() => _initializing ??= _channel.invokeMethod<void>('init');

  int _failedPlayer(PlatformException failure) {
    final id = _nextFailedPlayer--;
    _failedPlayers[id] = failure;
    return id;
  }

  int _invalidPath() => _failedPlayer(
    PlatformException(code: 'video.source', message: '视频文件路径无法识别，请重新选择。'),
  );

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    try {
      final source = options.dataSource;
      if (source.sourceType != DataSourceType.file || source.uri == null) {
        throw PlatformException(code: 'video.source', message: '请选择已保存到设备的视频。');
      }
      final uri = Uri.parse(source.uri!);
      if (uri.scheme != 'file' ||
          (uri.host.isNotEmpty && uri.host != 'localhost')) {
        throw PlatformException(code: 'video.source', message: '请选择已保存到设备的视频。');
      }
      return await _channel.invokeMethod<int>('create', {
        'path': uri.toFilePath(),
      });
    } on PlatformException catch (failure) {
      // video_player 2.14.1 waits for create before allowing dispose, even when
      // create throws. Return an identity and report the error after listening.
      return _failedPlayer(failure);
    } on FormatException {
      return _invalidPath();
    } on UnsupportedError {
      // Uri.toFilePath rejects authorities and query/fragment components.
      return _invalidPath();
    }
  }

  Future<void> _call(String method, int playerId, [Object? value]) => _channel
      .invokeMethod<void>(method, {'playerId': playerId, 'value': value});

  @override
  Future<void> dispose(int playerId) async {
    if (_failedPlayers.remove(playerId) != null) return;
    await _call('dispose', playerId);
  }

  @override
  Future<void> play(int playerId) => _call('play', playerId);

  @override
  Future<void> pause(int playerId) => _call('pause', playerId);

  @override
  Future<void> setLooping(int playerId, bool looping) =>
      _call('setLooping', playerId, looping);

  @override
  Future<void> setVolume(int playerId, double volume) =>
      _call('setVolume', playerId, volume);

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) =>
      _call('setPlaybackSpeed', playerId, speed);

  @override
  Future<void> seekTo(int playerId, Duration position) =>
      _call('seekTo', playerId, position.inMilliseconds);

  @override
  Future<Duration> getPosition(int playerId) async => Duration(
    milliseconds:
        await _channel.invokeMethod<int>('getPosition', {
          'playerId': playerId,
        }) ??
        0,
  );

  // PulseAudio/PipeWire mixes application streams. The shared Flutter
  // controller owns background pause/resume, independent of the decoder.
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> setAllowBackgroundPlayback(bool allowBackgroundPlayback) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      Texture(textureId: options.playerId);

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final failure = _failedPlayers[playerId];
    if (failure != null) return Stream<VideoEvent>.error(failure);
    return EventChannel(
      'app.velaria/video/events/$playerId',
    ).receiveBroadcastStream().map((dynamic value) {
      final event = Map<Object?, Object?>.from(value as Map);
      return switch (event['event']) {
        'initialized' => VideoEvent(
          eventType: VideoEventType.initialized,
          duration: Duration(milliseconds: event['duration'] as int),
          size: Size(
            (event['width'] as num).toDouble(),
            (event['height'] as num).toDouble(),
          ),
        ),
        'completed' => VideoEvent(eventType: VideoEventType.completed),
        'bufferingStart' => VideoEvent(
          eventType: VideoEventType.bufferingStart,
        ),
        'bufferingEnd' => VideoEvent(eventType: VideoEventType.bufferingEnd),
        'isPlayingStateUpdate' => VideoEvent(
          eventType: VideoEventType.isPlayingStateUpdate,
          isPlaying: event['isPlaying'] as bool,
        ),
        _ => throw PlatformException(
          code: 'video.event',
          message: '视频状态无法读取，请重新打开视频。',
        ),
      };
    });
  }
}
