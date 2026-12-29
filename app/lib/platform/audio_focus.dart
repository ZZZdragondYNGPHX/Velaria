import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum AudioFocusChange { gained, transientLoss, lost }

/// Android focus belongs to the current preview request, not a player plugin.
class PreviewAudioFocus {
  PreviewAudioFocus(this.onChange);
  final void Function(AudioFocusChange) onChange;
  static const channel = MethodChannel('app.velaria/audio_focus');
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static final _owners = <int, PreviewAudioFocus>{};
  static int _nextOwner = 0;
  int? _owner;
  int _generation = 0;

  static Future<void> _changed(MethodCall call) async {
    if (call.method != 'changed') return;
    final value = call.arguments as Map;
    final owner = _owners[value['owner']];
    final change = switch (value['change']) {
      'gain' => AudioFocusChange.gained,
      'transient' => AudioFocusChange.transientLoss,
      _ => AudioFocusChange.lost,
    };
    owner?.onChange(change);
  }

  Future<bool> acquire() async {
    if (!supported) return true;
    final generation = ++_generation;
    await _releaseOwner();
    if (generation != _generation) return false;
    final owner = ++_nextOwner;
    _owner = owner;
    _owners[owner] = this;
    channel.setMethodCallHandler(_changed);
    try {
      final granted =
          await channel.invokeMethod<bool>('request', owner) ?? false;
      return _owner == owner && granted;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> release() async {
    ++_generation;
    await _releaseOwner();
  }

  Future<void> _releaseOwner() async {
    final owner = _owner;
    _owner = null;
    if (owner == null) return;
    _owners.remove(owner);
    if (_owners.isEmpty) channel.setMethodCallHandler(null);
    try {
      await channel.invokeMethod<void>('release', owner);
    } on PlatformException {
      // Activity teardown already abandons its active request.
    } on MissingPluginException {
      // The engine may have detached before the controller closes.
    }
  }
}
