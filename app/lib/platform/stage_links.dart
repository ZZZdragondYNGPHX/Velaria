import 'dart:io';

import 'package:flutter/services.dart';

/// Native runners retain the latest launch URI until the Dart listener exists.
class StageLinks {
  static const channel = MethodChannel('app.velaria/links');
  static bool get supported => Platform.isLinux || Platform.isAndroid;
  bool _closed = false;
  int _received = 0;

  Future<void> listen(Future<void> Function(String) open) async {
    if (!supported) return;
    channel.setMethodCallHandler((call) async {
      if (!_closed && call.method == 'open' && call.arguments is String) {
        _received++;
        await open(call.arguments as String);
      }
    });
    try {
      final pending = await channel.invokeMethod<String>('listen');
      if (!_closed && _received == 0 && pending != null) await open(pending);
    } on MissingPluginException {
      // Widget tests and older development runners have no system URI bridge.
    }
  }

  void dispose() {
    _closed = true;
    channel.setMethodCallHandler(null);
  }
}
