import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

/// 图像加载优先级：舞台/灯箱走高优，资源库缩略图走低优（并发上限 2）。
enum AssetLoadPriority { high, low }

typedef AssetBytesLoader = Future<Uint8List> Function(String assetId);

/// 有界像素 LRU 资产图像加载器：
/// - 严格按解码后像素 `width * height * 4` 计费（桌面 64MB / 移动 32MB）；
/// - 监听 `WidgetsBindingObserver.didHaveMemoryPressure` 立即释放全部已缓存纹理；
/// - 区分高优（舞台/灯箱，并发 ≤ 4）与低优（资源库缩略图，并发 ≤ 2），高优优先调度；
/// - 所有驱逐/销毁路径显式调用 `ui.Image.dispose()`，零解码泄漏。
class AssetImageCache with WidgetsBindingObserver {
  AssetImageCache({
    required this.loadBytes,
    int? maxBytes,
    this.maxHighConcurrency = 4,
    this.maxLowConcurrency = 2,
    bool registerMemoryPressureObserver = true,
  }) : maxBytes = maxBytes ?? defaultBudgetBytes,
       _observerRegistered = registerMemoryPressureObserver {
    if (registerMemoryPressureObserver) {
      WidgetsBinding.instance.addObserver(this);
    }
  }

  factory AssetImageCache.forClient(
    sdk.NativeClient client, {
    int? maxBytes,
    bool registerMemoryPressureObserver = true,
  }) {
    return AssetImageCache(
      loadBytes: (assetId) async {
        final reader = await client.asset(assetId);
        return reader.readAll();
      },
      maxBytes: maxBytes,
      registerMemoryPressureObserver: registerMemoryPressureObserver,
    );
  }

  static int get defaultBudgetBytes {
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      return 32 * 1024 * 1024; // 32MB 移动端
    }
    return 64 * 1024 * 1024; // 64MB 桌面端
  }

  final AssetBytesLoader loadBytes;
  final int maxBytes;
  final int maxHighConcurrency;
  final int maxLowConcurrency;
  final bool _observerRegistered;

  final LinkedHashMap<_CacheKey, _CachedDecodedEntry> _entries =
      LinkedHashMap<_CacheKey, _CachedDecodedEntry>();
  final Map<_CacheKey, _LoadTask> _inFlight = <_CacheKey, _LoadTask>{};
  final Map<String, ui.Size> _intrinsicSizes = <String, ui.Size>{};
  final Queue<_LoadTask> _highQueue = Queue<_LoadTask>();
  final Queue<_LoadTask> _lowQueue = Queue<_LoadTask>();

  int _currentBytes = 0;
  int _activeHigh = 0;
  int _activeLow = 0;
  bool _disposed = false;

  int get currentBytes => _currentBytes;
  int get entryCount => _entries.length;
  int get activeLowLoads => _activeLow;
  int get activeHighLoads => _activeHigh;

  /// 若该资产已解码过，返回记录的原图固有像素尺寸（不受缩略图 `cacheWidth/cacheHeight` 影响）。
  ui.Size? intrinsicSizeOf(String assetId) => _intrinsicSizes[assetId];

  /// 为指定资产构造支持有界 LRU 与优先级的 `ImageProvider`。
  ImageProvider providerFor(
    String assetId, {
    AssetLoadPriority priority = AssetLoadPriority.high,
    int? cacheWidth,
    int? cacheHeight,
    double scale = 1.0,
  }) {
    return VelaAssetImageProvider(
      cache: this,
      assetId: assetId,
      priority: priority,
      cacheWidth: cacheWidth,
      cacheHeight: cacheHeight,
      scale: scale,
    );
  }

  /// 直接读取资产原始字节（供音频或 B 层微前端复用）。
  Future<Uint8List> readRawBytes(String assetId) => loadBytes(assetId);

  /// 命中时返回 `clone()` 后的独立句柄，调用方负责释放该句柄。
  ui.Image? _getCachedClone(_CacheKey key) {
    if (_disposed) return null;
    final entry = _entries.remove(key);
    if (entry == null) return null;
    _entries[key] = entry;
    return entry.image.clone();
  }

  /// 按优先级调度并解码资产图片，带去重与有界像素 LRU 缓存。
  Future<ui.Image> _loadDecodedImage(
    _CacheKey key, {
    required AssetLoadPriority priority,
    required ImageDecoderCallback decode,
  }) async {
    if (_disposed) {
      throw StateError('AssetImageCache has been disposed');
    }
    final cached = _getCachedClone(key);
    if (cached != null) return cached;

    final existing = _inFlight[key];
    if (existing != null) {
      final waiter = Completer<ui.Image>();
      existing.waiters.add(waiter);
      return waiter.future;
    }

    final waiter = Completer<ui.Image>();
    final task = _LoadTask(
      key: key,
      priority: priority,
      decode: decode,
      waiters: <Completer<ui.Image>>[waiter],
    );
    _inFlight[key] = task;

    if (priority == AssetLoadPriority.high) {
      _highQueue.addLast(task);
    } else {
      _lowQueue.addLast(task);
    }
    _pumpQueue();

    return waiter.future;
  }

  void _pumpQueue() {
    if (_disposed) return;

    while (_highQueue.isNotEmpty && _activeHigh < maxHighConcurrency) {
      final task = _highQueue.removeFirst();
      _activeHigh += 1;
      unawaited(_runTask(task, isHigh: true));
    }

    while (_lowQueue.isNotEmpty && _activeLow < maxLowConcurrency) {
      // 高优队列非空时优先让高优拿到解码带宽
      if (_highQueue.isNotEmpty) break;
      final task = _lowQueue.removeFirst();
      _activeLow += 1;
      unawaited(_runTask(task, isHigh: false));
    }
  }

  Future<void> _runTask(_LoadTask task, {required bool isHigh}) async {
    ui.Codec? codec;
    ui.Image? decoded;
    try {
      if (_disposed) {
        throw StateError('AssetImageCache has been disposed');
      }
      final bytes = await loadBytes(task.key.assetId);
      if (_disposed) {
        throw StateError('AssetImageCache has been disposed');
      }
      if (bytes.isEmpty) {
        throw const FormatException('空图像资产数据');
      }

      // ImmutableBuffer 所有权直接移交给 decode（Flutter 的
      // instantiateImageCodecWithSize 会在内部 finally 释放该 buffer），
      // 严禁在此再次调用 buffer.dispose() 造成双重释放。
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      codec = await task.decode(
        buffer,
        getTargetSize: (intrinsicWidth, intrinsicHeight) {
          if (intrinsicWidth > 0 && intrinsicHeight > 0) {
            _intrinsicSizes[task.key.assetId] = ui.Size(
              intrinsicWidth.toDouble(),
              intrinsicHeight.toDouble(),
            );
          }
          return ui.TargetImageSize(
            width: task.key.cacheWidth,
            height: task.key.cacheHeight,
          );
        },
      );
      final frame = await codec.getNextFrame();
      decoded = frame.image;

      if (_disposed) {
        throw StateError('AssetImageCache has been disposed');
      }

      final cost = decoded.width * decoded.height * 4;
      _putCache(task.key, decoded, cost);

      if (identical(_inFlight[task.key], task)) {
        _inFlight.remove(task.key);
      }
      for (final waiter in task.waiters) {
        if (!waiter.isCompleted) {
          waiter.complete(decoded.clone());
        }
      }
    } catch (error, stack) {
      if (identical(_inFlight[task.key], task)) {
        _inFlight.remove(task.key);
      }
      for (final waiter in task.waiters) {
        if (!waiter.isCompleted) {
          waiter.completeError(error, stack);
        }
      }
    } finally {
      // 原始 decoded 句柄在写入缓存与分发给全部调用方 clone 后立即释放，零泄漏
      try {
        decoded?.dispose();
      } catch (_) {}
      try {
        codec?.dispose();
      } catch (_) {}
      if (identical(_inFlight[task.key], task)) {
        _inFlight.remove(task.key);
      }
      if (isHigh) {
        _activeHigh -= 1;
      } else {
        _activeLow -= 1;
      }
      _pumpQueue();
    }
  }

  void _putCache(_CacheKey key, ui.Image image, int byteCost) {
    final existing = _entries.remove(key);
    if (existing != null) {
      _currentBytes -= existing.byteCost;
      existing.image.dispose();
    }

    // 单图超过预算时仍返回给当前调用方，但不常驻缓存以免挤空其余条目
    if (byteCost <= maxBytes) {
      _entries[key] = _CachedDecodedEntry(
        image: image.clone(),
        byteCost: byteCost,
      );
      _currentBytes += byteCost;
      _evictToBudget();
    }
  }

  void _evictToBudget() {
    while (_currentBytes > maxBytes && _entries.isNotEmpty) {
      final oldestKey = _entries.keys.first;
      final removed = _entries.remove(oldestKey);
      if (removed != null) {
        _currentBytes -= removed.byteCost;
        removed.image.dispose();
      }
    }
    if (_currentBytes < 0) _currentBytes = 0;
  }

  /// 释放指定资产 ID 的所有尺寸缓存（例如资产被删除后）。
  void evictAsset(String assetId) {
    _intrinsicSizes.remove(assetId);
    final keys = _entries.keys
        .where((k) => k.assetId == assetId)
        .toList(growable: false);
    for (final k in keys) {
      final removed = _entries.remove(k);
      if (removed != null) {
        _currentBytes -= removed.byteCost;
        removed.image.dispose();
      }
    }
    if (_currentBytes < 0) _currentBytes = 0;
  }

  /// 立即清空全部像素缓存，释放底层 GPU/CPU 纹理。
  void evictAll() {
    for (final entry in _entries.values) {
      entry.image.dispose();
    }
    _entries.clear();
    _currentBytes = 0;
  }

  @override
  void didHaveMemoryPressure() {
    evictAll();
    PaintingBinding.instance.imageCache.clear();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_observerRegistered) {
      WidgetsBinding.instance.removeObserver(this);
    }
    while (_highQueue.isNotEmpty) {
      final t = _highQueue.removeFirst();
      for (final w in t.waiters) {
        if (!w.isCompleted) {
          w.completeError(StateError('AssetImageCache disposed'));
        }
      }
    }
    while (_lowQueue.isNotEmpty) {
      final t = _lowQueue.removeFirst();
      for (final w in t.waiters) {
        if (!w.isCompleted) {
          w.completeError(StateError('AssetImageCache disposed'));
        }
      }
    }
    _inFlight.clear();
    _intrinsicSizes.clear();
    evictAll();
  }
}

@immutable
class _CacheKey {
  const _CacheKey({
    required this.assetId,
    this.cacheWidth,
    this.cacheHeight,
  });

  final String assetId;
  final int? cacheWidth;
  final int? cacheHeight;

  @override
  bool operator ==(Object other) =>
      other is _CacheKey &&
      other.assetId == assetId &&
      other.cacheWidth == cacheWidth &&
      other.cacheHeight == cacheHeight;

  @override
  int get hashCode => Object.hash(assetId, cacheWidth, cacheHeight);
}

class _CachedDecodedEntry {
  const _CachedDecodedEntry({required this.image, required this.byteCost});

  final ui.Image image;
  final int byteCost;
}

class _LoadTask {
  const _LoadTask({
    required this.key,
    required this.priority,
    required this.decode,
    required this.waiters,
  });

  final _CacheKey key;
  final AssetLoadPriority priority;
  final ImageDecoderCallback decode;
  final List<Completer<ui.Image>> waiters;
}

@immutable
class VelaAssetImageKey {
  const VelaAssetImageKey({
    required this.cache,
    required this.assetId,
    required this.priority,
    required this.scale,
    this.cacheWidth,
    this.cacheHeight,
  });

  final AssetImageCache cache;
  final String assetId;
  final AssetLoadPriority priority;
  final double scale;
  final int? cacheWidth;
  final int? cacheHeight;

  @override
  bool operator ==(Object other) =>
      other is VelaAssetImageKey &&
      identical(other.cache, cache) &&
      other.assetId == assetId &&
      other.scale == scale &&
      other.cacheWidth == cacheWidth &&
      other.cacheHeight == cacheHeight;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(cache), assetId, scale, cacheWidth, cacheHeight);
}

/// 直连 `AssetImageCache` 的有界 LRU `ImageProvider`。
class VelaAssetImageProvider extends ImageProvider<VelaAssetImageKey> {
  const VelaAssetImageProvider({
    required this.cache,
    required this.assetId,
    this.priority = AssetLoadPriority.high,
    this.cacheWidth,
    this.cacheHeight,
    this.scale = 1.0,
  });

  final AssetImageCache cache;
  final String assetId;
  final AssetLoadPriority priority;
  final int? cacheWidth;
  final int? cacheHeight;
  final double scale;

  @override
  Future<VelaAssetImageKey> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<VelaAssetImageKey>(
      VelaAssetImageKey(
        cache: cache,
        assetId: assetId,
        priority: priority,
        scale: scale,
        cacheWidth: cacheWidth,
        cacheHeight: cacheHeight,
      ),
    );
  }

  @override
  ImageStreamCompleter loadImage(
    VelaAssetImageKey key,
    ImageDecoderCallback decode,
  ) {
    final cacheKey = _CacheKey(
      assetId: key.assetId,
      cacheWidth: key.cacheWidth,
      cacheHeight: key.cacheHeight,
    );
    final immediate = key.cache._getCachedClone(cacheKey);
    if (immediate != null) {
      return OneFrameImageStreamCompleter(
        SynchronousFuture<ImageInfo>(
          ImageInfo(image: immediate, scale: key.scale),
        ),
      );
    }

    return OneFrameImageStreamCompleter(
      _loadAsync(key, cacheKey, decode),
    );
  }

  Future<ImageInfo> _loadAsync(
    VelaAssetImageKey key,
    _CacheKey cacheKey,
    ImageDecoderCallback decode,
  ) async {
    final image = await key.cache._loadDecodedImage(
      cacheKey,
      priority: key.priority,
      decode: decode,
    );
    return ImageInfo(image: image, scale: key.scale);
  }

  @override
  bool operator ==(Object other) =>
      other is VelaAssetImageProvider &&
      identical(other.cache, cache) &&
      other.assetId == assetId &&
      other.scale == scale &&
      other.cacheWidth == cacheWidth &&
      other.cacheHeight == cacheHeight;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(cache), assetId, scale, cacheWidth, cacheHeight);
}
