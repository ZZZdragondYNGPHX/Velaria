import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

/// 轻量跨端触觉反馈工具：
/// 仅在移动触控平台（Android / iOS）静默触发 `HapticFeedback`，桌面与 Web 零开销 no-op。
abstract final class VelaHaptics {
  static bool get _isMobileTouch =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static void selection() {
    if (_isMobileTouch) {
      HapticFeedback.selectionClick();
    }
  }

  static void light() {
    if (_isMobileTouch) {
      HapticFeedback.lightImpact();
    }
  }

  static void medium() {
    if (_isMobileTouch) {
      HapticFeedback.mediumImpact();
    }
  }
}
