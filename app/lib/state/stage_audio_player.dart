import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../platform/audio_focus.dart';

import 'models.dart';

/// 播放指针推进才补充窗口。预取异常延迟到消费该句时交给播放层。
class AudioLookahead {
  AudioLookahead(this.lines);
  final List<AudioLineVm> lines;
  Future<void> _tail = Future.value();
  final _pending = <int, Future<void>>{};
  final _errors = <int, Object>{};
  bool _closed = false;
  void close() {
    _closed = true;
  }

  void prefetch(int current) {
    for (var i = current + 1; i <= current + 2 && i < lines.length; i++) {
      _schedule(i);
    }
  }

  Future<void> _schedule(int i) => _pending.putIfAbsent(
    i,
    () => _tail = _tail.then((_) async {
      if (_closed || _errors.isNotEmpty) return;
      final original = lines[i];
      final synthesize = original.synthesize;
      if (synthesize == null) return;
      try {
        final ready = await synthesize();
        if (!_closed && identical(lines[i], original)) lines[i] = ready;
      } catch (error) {
        _errors[i] = error;
      }
    }),
  );
  Future<AudioLineVm> ready(int index) async {
    if (lines[index].synthesize != null) await _schedule(index);
    if (_errors.containsKey(index)) throw _errors[index]!;
    return lines[index];
  }
}

/// 舞台与资源库共用的真实音频播放宿主：
/// - 将后端返回的音频字节安全写入受控临时文件并播放；
/// - 统一接入 `PreviewAudioFocus` 处理移动/桌面焦点抢占与恢复；
/// - 停止、切轨或销毁时自动清理临时文件，零磁盘泄漏；
/// - 在无原生音频插件的 Widget 测试环境自动静默降级为时钟驱动。
class StageAudioPlayer {
  StageAudioPlayer({
    this.onPositionChanged,
    this.onDurationChanged,
    this.onCompleted,
    this.onFocusLost,
    @visibleForTesting AudioPlayer Function()? playerFactory,
  }) : _playerFactory = playerFactory ?? AudioPlayer.new {
    _focus = PreviewAudioFocus(_handleFocusChange);
  }

  final ValueChanged<Duration>? onPositionChanged;
  final ValueChanged<Duration>? onDurationChanged;
  final VoidCallback? onCompleted;
  final VoidCallback? onFocusLost;
  final AudioPlayer Function() _playerFactory;

  AudioPlayer? _player;
  late final PreviewAudioFocus _focus;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<void>? _completeSub;
  File? _activeTempFile;
  bool _pausedByTransientFocus = false;
  bool _pluginAvailable = true;
  bool _hasActiveRealAudio = false;
  bool _disposed = false;
  int _playSeq = 0;
  double _playbackRate = 1.0;

  bool get hasActiveRealAudio => _hasActiveRealAudio;
  double get playbackRate => _playbackRate;

  void _ensurePlayer() {
    if (_player != null || !_pluginAvailable || _disposed) return;
    try {
      final player = _playerFactory();
      _posSub = player.onPositionChanged.listen((pos) {
        if (!_disposed && _hasActiveRealAudio) {
          onPositionChanged?.call(pos);
        }
      });
      _durSub = player.onDurationChanged.listen((dur) {
        if (!_disposed && _hasActiveRealAudio && dur > Duration.zero) {
          onDurationChanged?.call(dur);
        }
      });
      _completeSub = player.onPlayerComplete.listen((_) {
        if (!_disposed && _hasActiveRealAudio) {
          _hasActiveRealAudio = false;
          final oldFile = _activeTempFile;
          _activeTempFile = null;
          unawaited(_focus.release());
          unawaited(_safeDelete(oldFile));
          onCompleted?.call();
        }
      });
      _player = player;
    } on MissingPluginException {
      _pluginAvailable = false;
    } on PlatformException {
      _pluginAvailable = false;
    }
  }

  void _handleFocusChange(AudioFocusChange change) {
    if (_disposed) return;
    switch (change) {
      case AudioFocusChange.transientLoss:
        if (_hasActiveRealAudio) {
          _pausedByTransientFocus = true;
          unawaited(pause());
        }
      case AudioFocusChange.lost:
        _pausedByTransientFocus = false;
        unawaited(stop());
        onFocusLost?.call();
      case AudioFocusChange.gained:
        if (_pausedByTransientFocus && _hasActiveRealAudio) {
          _pausedByTransientFocus = false;
          unawaited(resume());
        }
    }
  }

  /// 写入临时文件并播放音频字节；返回 true 表示已交由真实 `AudioPlayer` 播放，
  /// 返回 false 表示当前环境无音频字节或无平台插件，交由上层 `KaraokeClockController` 驱动。
  Future<bool> playBytes(
    Uint8List bytes, {
    String mimeType = 'audio/mpeg',
    double? playbackRate,
  }) async {
    if (playbackRate != null && playbackRate > 0) {
      _playbackRate = playbackRate.clamp(0.5, 2.5);
    }
    if (_disposed || bytes.isEmpty) return false;
    final stopSeq = _playSeq + 1;
    await stop();
    if (_disposed || _playSeq != stopSeq) return false;
    final seq = ++_playSeq;

    _ensurePlayer();
    final player = _player;
    if (player == null || !_pluginAvailable) return false;

    final granted = await _focus.acquire();
    if (_disposed || seq != _playSeq) {
      return false;
    }
    if (!granted) {
      await _focus.release();
      return false;
    }

    File? tempFile;
    try {
      final ext = _extensionForMime(mimeType);
      final dir = Directory.systemTemp;
      tempFile = File(
        p.join(
          dir.path,
          'velaria_audio_${DateTime.now().microsecondsSinceEpoch}_$seq.$ext',
        ),
      );
      await tempFile.writeAsBytes(bytes, flush: true);
      if (_disposed || seq != _playSeq) {
        await _safeDelete(tempFile);
        return false;
      }

      try {
        await player.setPlaybackRate(_playbackRate);
      } catch (_) {}
      if (_disposed || seq != _playSeq) {
        await _safeDelete(tempFile);
        return false;
      }

      _activeTempFile = tempFile;
      _hasActiveRealAudio = true;
      await player.play(DeviceFileSource(tempFile.path));
      if (_disposed || seq != _playSeq) {
        await _safeDelete(tempFile);
        return false;
      }
      return true;
    } on MissingPluginException {
      if (_disposed || seq != _playSeq) {
        await _safeDelete(tempFile);
        return false;
      }
      _pluginAvailable = false;
      _hasActiveRealAudio = false;
      if (identical(_activeTempFile, tempFile)) {
        _activeTempFile = null;
      }
      await _safeDelete(tempFile);
      if (!_disposed && seq == _playSeq) {
        await _focus.release();
      }
      return false;
    } catch (_) {
      if (_disposed || seq != _playSeq) {
        await _safeDelete(tempFile);
        return false;
      }
      _hasActiveRealAudio = false;
      if (identical(_activeTempFile, tempFile)) {
        _activeTempFile = null;
      }
      await _safeDelete(tempFile);
      if (!_disposed && seq == _playSeq) {
        await _focus.release();
      }
      return false;
    }
  }

  Future<void> setPlaybackRate(double rate) async {
    if (rate <= 0) return;
    _playbackRate = rate.clamp(0.5, 2.5);
    final player = _player;
    if (player == null || !_pluginAvailable) return;
    try {
      await player.setPlaybackRate(_playbackRate);
    } catch (_) {}
  }

  Future<void> pause() async {
    final player = _player;
    if (player == null || !_hasActiveRealAudio) return;
    try {
      await player.pause();
    } catch (_) {}
  }

  Future<void> resume() async {
    final player = _player;
    if (player == null || !_hasActiveRealAudio) return;
    try {
      await _focus.acquire();
      await player.resume();
    } catch (_) {}
  }

  Future<void> stop() async {
    final stopSeq = ++_playSeq;
    _pausedByTransientFocus = false;
    final wasActive = _hasActiveRealAudio;
    _hasActiveRealAudio = false;
    final oldFile = _activeTempFile;
    _activeTempFile = null;
    final player = _player;
    if (player != null && wasActive) {
      try {
        await player.stop();
      } catch (_) {}
    }
    if (stopSeq == _playSeq || _disposed) {
      await _focus.release();
    }
    await _safeDelete(oldFile);
  }

  static Future<void> _safeDelete(File? file) async {
    if (file == null) return;
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  static String _extensionForMime(String mimeType) {
    final lower = mimeType.toLowerCase();
    if (lower.contains('wav')) return 'wav';
    if (lower.contains('ogg') || lower.contains('opus')) return 'ogg';
    if (lower.contains('flac')) return 'flac';
    return 'mp3';
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    await _posSub?.cancel();
    await _durSub?.cancel();
    await _completeSub?.cancel();
    try {
      await _player?.dispose();
    } catch (_) {}
    _player = null;
  }
}
