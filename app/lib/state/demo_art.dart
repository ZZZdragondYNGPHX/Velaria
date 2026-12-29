import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/painting.dart';

/// 纯内存程序化氛围插画 / 肖像生成器（24-bit BMP，零外部文件依赖）。
///
/// 为 `DemoVelariaGateway` 与测试提供真实可渲染的 `MemoryImage`，
/// 在书封、原位插画卡、全屏灯箱拉帘对比与茶金遮罩画布中均呈温润画意层次。
abstract final class DemoArtFactory {
  static final Map<String, MemoryImage> _cache = <String, MemoryImage>{};

  static MemoryImage imageFor(
    String assetId, {
    int width = 160,
    int height = 100,
  }) {
    final key = '$assetId:${width}x$height';
    return _cache.putIfAbsent(
      key,
      () => MemoryImage(_generateBmp(assetId, width: width, height: height)),
    );
  }

  static Uint8List _generateBmp(
    String assetId, {
    required int width,
    required int height,
  }) {
    final palette = _paletteFor(assetId);
    final rowStride = ((width * 3 + 3) ~/ 4) * 4;
    final pixelBytes = rowStride * height;
    final fileSize = 54 + pixelBytes;
    final data = Uint8List(fileSize);
    final view = ByteData.sublistView(data);

    // BMP File Header (14 bytes)
    data[0] = 0x42; // 'B'
    data[1] = 0x4D; // 'M'
    view.setUint32(2, fileSize, Endian.little);
    view.setUint32(10, 54, Endian.little);

    // DIB BITMAPINFOHEADER (40 bytes)
    view.setUint32(14, 40, Endian.little);
    view.setInt32(18, width, Endian.little);
    view.setInt32(22, height, Endian.little); // bottom-up
    view.setUint16(26, 1, Endian.little);
    view.setUint16(28, 24, Endian.little);
    view.setUint32(34, pixelBytes, Endian.little);

    final hash = assetId.codeUnits.fold<int>(37, (a, b) => a * 31 + b).abs();
    final sunX = 0.25 + ((hash % 50) / 100.0);
    final sunY = 0.26 + (((hash ~/ 7) % 24) / 100.0);
    final horizon = 0.62 + (((hash ~/ 13) % 10) / 100.0);

    for (var y = 0; y < height; y++) {
      final ny = 1.0 - (y / math.max(1, height - 1)); // 0=top, 1=bottom
      final rowOffset = 54 + y * rowStride;
      for (var x = 0; x < width; x++) {
        final nx = x / math.max(1, width - 1);

        // 1. 天幕渐变
        final skyT = (ny / horizon).clamp(0.0, 1.0);
        var r = _lerp(palette.skyTop[0], palette.skyHorizon[0], skyT);
        var g = _lerp(palette.skyTop[1], palette.skyHorizon[1], skyT);
        var b = _lerp(palette.skyTop[2], palette.skyHorizon[2], skyT);

        // 2. 暖灯/星月光晕
        final dx = (nx - sunX) * (width / height);
        final dy = ny - sunY;
        final dist = math.sqrt(dx * dx + dy * dy);
        final glow = math.exp(-dist * 4.2);
        r = _lerp(r, palette.glow[0], glow * 0.72);
        g = _lerp(g, palette.glow[1], glow * 0.72);
        b = _lerp(b, palette.glow[2], glow * 0.72);

        // 3. 远山/建筑屋脊轮廓与水面倒影
        final ridge =
            horizon -
            0.09 * math.sin(nx * math.pi * 2.3 + (hash % 5)) -
            0.045 * math.cos(nx * math.pi * 5.7 + 1.1);
        if (ny > ridge && ny <= horizon) {
          final mist = ((ny - ridge) / 0.14).clamp(0.0, 1.0);
          r = _lerp(palette.silhouette[0], palette.skyHorizon[0], mist * 0.35);
          g = _lerp(palette.silhouette[1], palette.skyHorizon[1], mist * 0.35);
          b = _lerp(palette.silhouette[2], palette.skyHorizon[2], mist * 0.35);
        } else if (ny > horizon) {
          final waterT = ((ny - horizon) / (1.0 - horizon)).clamp(0.0, 1.0);
          final ripple = math.sin(ny * 46.0 + nx * 8.0) * 0.5 + 0.5;
          r = _lerp(palette.water[0], palette.silhouette[0], waterT * 0.55);
          g = _lerp(palette.water[1], palette.silhouette[1], waterT * 0.55);
          b = _lerp(palette.water[2], palette.silhouette[2], waterT * 0.55);
          final shimmer = math.exp(-(nx - sunX).abs() * 7.5) * ripple * 0.48;
          r = _lerp(r, palette.glow[0], shimmer);
          g = _lerp(g, palette.glow[1], shimmer);
          b = _lerp(b, palette.glow[2], shimmer);
        }

        // 4. 柔和暗角（胶片画框质感）
        final vx = nx - 0.5;
        final vy = ny - 0.5;
        final vig = (1.0 - (vx * vx + vy * vy) * 0.85).clamp(0.62, 1.0);
        final idx = rowOffset + x * 3;
        data[idx] = (b * vig).round().clamp(0, 255); // B
        data[idx + 1] = (g * vig).round().clamp(0, 255); // G
        data[idx + 2] = (r * vig).round().clamp(0, 255); // R
      }
    }
    return data;
  }

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  static _ArtPalette _paletteFor(String assetId) {
    if (assetId.contains('amber') ||
        assetId.contains('lantern') ||
        assetId.contains('shen')) {
      return const _ArtPalette(
        skyTop: [36, 44, 58],
        skyHorizon: [138, 96, 62],
        glow: [244, 198, 118],
        silhouette: [30, 27, 26],
        water: [44, 52, 62],
      );
    }
    if (assetId.contains('rain') ||
        assetId.contains('pier') ||
        assetId.contains('lu')) {
      return const _ArtPalette(
        skyTop: [26, 42, 54],
        skyHorizon: [82, 114, 126],
        glow: [222, 178, 108],
        silhouette: [20, 29, 36],
        water: [32, 48, 58],
      );
    }
    if (assetId.contains('crimson') ||
        assetId.contains('tea') ||
        assetId.contains('nsfw')) {
      return const _ArtPalette(
        skyTop: [52, 28, 34],
        skyHorizon: [152, 82, 62],
        glow: [242, 194, 134],
        silhouette: [34, 20, 24],
        water: [48, 28, 34],
      );
    }
    if (assetId.contains('paper') || assetId.contains('bailu')) {
      return const _ArtPalette(
        skyTop: [108, 118, 112],
        skyHorizon: [214, 196, 168],
        glow: [250, 236, 204],
        silhouette: [54, 52, 48],
        water: [94, 104, 102],
      );
    }
    return const _ArtPalette(
      skyTop: [40, 48, 66],
      skyHorizon: [124, 108, 92],
      glow: [232, 184, 112],
      silhouette: [28, 28, 34],
      water: [38, 46, 58],
    );
  }
}

class _ArtPalette {
  const _ArtPalette({
    required this.skyTop,
    required this.skyHorizon,
    required this.glow,
    required this.silhouette,
    required this.water,
  });

  final List<double> skyTop;
  final List<double> skyHorizon;
  final List<double> glow;
  final List<double> silhouette;
  final List<double> water;
}
