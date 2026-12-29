import 'dart:io';

import 'package:flutter/material.dart';

import 'app/app.dart';
import 'platform/linux_video_player.dart';
import 'platform/windows_video_player.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isLinux) LinuxVideoPlayer.registerWith();
  if (Platform.isWindows) VelaWindowsVideoPlayer.registerWith();
  // 默认接入真实原生 Rust 引擎（自动定位同级 libnative_adapter.so / VELARIA_NATIVE_LIBRARY）
  runApp(const VelaApp());
}
