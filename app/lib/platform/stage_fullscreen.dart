import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Each stage owns its request; a closing preview cannot reset a newer stage.
class StageFullscreen extends ChangeNotifier {
  StageFullscreen() {
    if (supported) {
      _owners[_id] = this;
      channel.setMethodCallHandler(_handlePlatformCall);
    }
  }

  static const channel = MethodChannel('app.velaria/stage_fullscreen');
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static final _owners = <int, StageFullscreen>{};
  static int _nextId = 0;
  final int _id = ++_nextId;
  bool _enabled = false;
  bool _busy = false;
  bool _closed = false;
  int _generation = 0;

  bool get enabled => _enabled;
  bool get busy => _busy;

  static Future<void> _handlePlatformCall(MethodCall call) async {
    if (call.method != 'exited') return;
    final owner = _owners[call.arguments];
    if (owner == null) return;
    owner._generation++;
    owner._enabled = false;
    owner._busy = false;
    owner.notifyListeners();
  }

  Future<bool> setEnabled(bool enabled) async {
    if (!supported || _closed) return false;
    final generation = ++_generation;
    _enabled = enabled;
    _busy = true;
    notifyListeners();
    var accepted = false;
    try {
      accepted =
          await channel.invokeMethod<bool>('set', {
            'owner': _id,
            'enabled': enabled,
          }) ??
          false;
    } on PlatformException {
      accepted = false;
    } on MissingPluginException {
      accepted = false;
    }
    if (!_closed && generation == _generation) {
      _enabled = enabled && accepted;
      _busy = false;
      notifyListeners();
    }
    return accepted;
  }

  @override
  void dispose() {
    _closed = true;
    _generation++;
    _owners.remove(_id);
    if (supported) {
      channel.invokeMethod<void>('release', _id).catchError((Object _) {});
      if (_owners.isEmpty) channel.setMethodCallHandler(null);
    }
    super.dispose();
  }
}
