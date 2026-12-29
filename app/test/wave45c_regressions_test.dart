import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/app.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/pages/settings/dev_diagnostics_sheet.dart';
import 'package:velaria/pages/stage/image_workshop_sheet.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/asset_image_cache.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/stage_audio_player.dart';
import 'package:velaria/state/velaria_backend.dart';

/// 纯 Dart 生成真实有效 RGBA PNG 字节，供 AssetImageCache / ImageMaskCanvas 真解码测试使用。
Uint8List _buildSolidRgbaPng(int width, int height, int r, int g, int b) {
  final stride = 1 + width * 4;
  final raw = Uint8List(height * stride);
  for (var y = 0; y < height; y++) {
    final row = y * stride;
    raw[row] = 0;
    for (var x = 0; x < width; x++) {
      final p = row + 1 + x * 4;
      raw[p] = r;
      raw[p + 1] = g;
      raw[p + 2] = b;
      raw[p + 3] = 255;
    }
  }
  final compressed = Uint8List.fromList(zlib.encode(raw));

  final ihdr = Uint8List(13);
  final ihdrView = ByteData.sublistView(ihdr);
  ihdrView.setUint32(0, width, Endian.big);
  ihdrView.setUint32(4, height, Endian.big);
  ihdr[8] = 8;
  ihdr[9] = 6;
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;

  final crcTable = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    return c;
  }, growable: false);

  int crc32(Uint8List bytes, int start, int length) {
    var crc = 0xFFFFFFFF;
    for (var i = start; i < start + length; i++) {
      crc = crcTable[(crc ^ bytes[i]) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  Uint8List chunk(String type, Uint8List data) {
    final out = Uint8List(12 + data.length);
    final view = ByteData.sublistView(out);
    view.setUint32(0, data.length, Endian.big);
    for (var i = 0; i < 4; i++) {
      out[4 + i] = type.codeUnitAt(i);
    }
    out.setRange(8, 8 + data.length, data);
    view.setUint32(8 + data.length, crc32(out, 4, 4 + data.length), Endian.big);
    return out;
  }

  final builder = BytesBuilder(copy: false)
    ..add(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..add(chunk('IHDR', ihdr))
    ..add(chunk('IDAT', compressed))
    ..add(chunk('IEND', Uint8List(0)));
  return builder.takeBytes();
}

(int, int) _readPngDimensions(Uint8List png) {
  expect(png.length, greaterThanOrEqualTo(24));
  expect(png.sublist(0, 8), const <int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ]);
  final view = ByteData.sublistView(png);
  return (view.getUint32(16, Endian.big), view.getUint32(20, Endian.big));
}

/// 轻量假 AudioPlayer：无需原生音频插件，真实记录播放源、速率、字节与停止次数。
class _FakeAudioPlayer implements AudioPlayer {
  final StreamController<Duration> _posCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<void> _completeCtrl =
      StreamController<void>.broadcast();

  final List<String> playedPaths = <String>[];
  final List<Uint8List> playedBytesSnapshots = <Uint8List>[];
  final List<double> setRates = <double>[];
  int stopCalls = 0;
  int disposeCalls = 0;
  Completer<void>? playGate;
  Object? playError;
  Completer<void>? stopGate;

  @override
  Stream<Duration> get onPositionChanged => _posCtrl.stream;

  @override
  Stream<Duration> get onDurationChanged => _durCtrl.stream;

  @override
  Stream<void> get onPlayerComplete => _completeCtrl.stream;

  @override
  Future<void> setPlaybackRate(double playbackRate) async {
    setRates.add(playbackRate);
  }

  @override
  Future<void> play(
    Source source, {
    double? volume,
    double? balance,
    AudioContext? ctx,
    Duration? position,
    PlayerMode? mode,
  }) async {
    final gate = playGate;
    final err = playError;
    if (gate != null) {
      await gate.future;
    }
    if (err != null) {
      throw err;
    }
    if (source is DeviceFileSource) {
      playedPaths.add(source.path);
      final f = File(source.path);
      if (await f.exists()) {
        playedBytesSnapshots.add(await f.readAsBytes());
      }
    }
  }

  @override
  Future<void> stop() async {
    stopCalls += 1;
    if (stopGate != null) {
      await stopGate!.future;
    }
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<void> dispose() async {
    disposeCalls += 1;
    await _posCtrl.close();
    await _durCtrl.close();
    await _completeCtrl.close();
  }

  void emitComplete() => _completeCtrl.add(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 追踪解码次数的 ImageProvider（验证折叠态 NSFW 绝对零解码）。
class _TrackingImageProvider extends ImageProvider<_TrackingImageProvider> {
  _TrackingImageProvider({required this.pngBytes, required this.onDecode});

  final Uint8List pngBytes;
  final VoidCallback onDecode;

  @override
  Future<_TrackingImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<_TrackingImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _TrackingImageProvider key,
    ImageDecoderCallback decode,
  ) {
    onDecode();
    return MultiFrameImageStreamCompleter(
      codec: _decodeAsync(decode),
      scale: 1.0,
    );
  }

  Future<ui.Codec> _decodeAsync(ImageDecoderCallback decode) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(pngBytes);
    return decode(buffer);
  }
}

/// 辅助解析一个 ImageProvider 为 ImageInfo（供真实 AssetImageCache 解码验证）。
Future<ImageInfo> _resolveImageInfo(ImageProvider provider) {
  final completer = Completer<ImageInfo>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      stream.removeListener(listener);
      if (!completer.isCompleted) {
        completer.complete(info);
      }
    },
    onError: (error, stack) {
      stream.removeListener(listener);
      if (!completer.isCompleted) {
        completer.completeError(error, stack);
      }
    },
  );
  stream.addListener(listener);
  return completer.future;
}

class _SpyWorkshopGateway extends DemoVelariaGateway {
  Uint8List? lastMaskPngBytes;
  bool? lastHasMask;
  String? lastRefAssetId;

  @override
  Future<StageStateVm> refineIllustration(
    String sessionId, {
    required String illustrationId,
    required String parentCandidateId,
    required String promptDraft,
    required String modelName,
    required String styleName,
    required bool hasMask,
    Uint8List? maskPngBytes,
    String? referenceAssetId,
  }) {
    lastHasMask = hasMask;
    lastMaskPngBytes = maskPngBytes;
    lastRefAssetId = referenceAssetId;
    return super.refineIllustration(
      sessionId,
      illustrationId: illustrationId,
      parentCandidateId: parentCandidateId,
      promptDraft: promptDraft,
      modelName: modelName,
      styleName: styleName,
      hasMask: hasMask,
      maskPngBytes: maskPngBytes,
      referenceAssetId: referenceAssetId,
    );
  }
}

class _DelayedAudioAnnotationGateway extends DemoVelariaGateway {
  Completer<AudioLineVm?>? updateGate;
  String? lastUpdatedAnnotationId;
  int prepareCallCount = 0;

  @override
  Future<List<AudioLineVm>> prepareAndSynthesizeAudio(
    String sessionId,
    String passageId, {
    bool? runDirector,
    bool force = false,
    String? ttsProfileId,
    String? voice,
  }) async {
    prepareCallCount += 1;
    return <AudioLineVm>[
      AudioLineVm(
        id: 'seg_0',
        passageId: passageId,
        annotationId: 'ann_0',
        speakerName: '沈清梧',
        voiceName: 'MiMo · 冰糖',
        duration: const Duration(seconds: 6),
        spokenText: '第一句台词。',
        expressiveText: '[soft] 第一句台词。',
      ),
      AudioLineVm(
        id: 'seg_1',
        passageId: passageId,
        annotationId: 'ann_1',
        speakerName: '沈清梧',
        voiceName: 'MiMo · 冰糖',
        duration: const Duration(seconds: 6),
        spokenText: '第二句台词。',
        expressiveText: '[calm] 第二句台词。',
      ),
    ];
  }

  @override
  Future<AudioLineVm?> updateAudioLine(
    String annotationId, {
    String? spokenText,
    String? expressiveText,
    String? speaker,
    String? emotion,
    String? direction,
  }) async {
    lastUpdatedAnnotationId = annotationId;
    if (updateGate != null) {
      return updateGate!.future;
    }
    return AudioLineVm(
      id: annotationId,
      passageId: 'p_4',
      annotationId: annotationId,
      speakerName: speaker ?? '沈清梧',
      voiceName: 'MiMo · 冰糖',
      duration: const Duration(seconds: 6),
      spokenText: spokenText ?? '第一句台词。',
      expressiveText: expressiveText,
      emotion: emotion ?? '',
      direction: direction ?? '',
    );
  }
}

class _FailingConnectionGateway extends DemoVelariaGateway {
  @override
  Future<ImageConnectionVm> saveImageConnection(
    ImageConnectionVm connection, {
    String? secretPlaintext,
  }) async {
    throw StateError('模拟远端连接校验失败');
  }
}

class _OutOfOrderDevLogGateway extends DemoVelariaGateway {
  final Map<String, Completer<List<DevLogEntryVm>>> gates =
      <String, Completer<List<DevLogEntryVm>>>{};

  @override
  Future<List<DevLogEntryVm>> listDevLogs({
    DevLogCategoryVm? category,
    DevLogLevelVm? level,
    String? traceId,
    String? search,
    int? limit,
  }) {
    final key = search ?? '';
    final gate = gates[key];
    if (gate != null) return gate.future;
    return super.listDevLogs(
      category: category,
      level: level,
      traceId: traceId,
      search: search,
      limit: limit,
    );
  }
}

void main() {
  group('Wave 4.5C · 前端审查 2 阻断 + 5 高风险 + 3 低风险全清零回归', () {
    test('[B1] StageAudioPlayer 真实音频字节触发播放（不自废序列号）+ 并发切轨/stop 取消过期请求与临时文件清理', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final fake = _FakeAudioPlayer();
      var completedCount = 0;
      final player = StageAudioPlayer(
        playerFactory: () => fake,
        onCompleted: () => completedCount += 1,
      );

      final wavBytes1 = Uint8List.fromList(<int>[
        0x52, 0x49, 0x46, 0x46, 0x24, 0x00, 0x00, 0x00, 0x57, 0x41, 0x56, 0x45,
      ]);
      final wavBytes2 = Uint8List.fromList(<int>[
        0x49, 0x44, 0x33, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10,
      ]);

      // 1. 正常播放：先 stop 再生成新 seq，绝不能把自己判为过期而静默返回 false
      final started = await player.playBytes(
        wavBytes1,
        mimeType: 'audio/wav',
        playbackRate: 1.25,
      );
      expect(started, isTrue);
      expect(player.hasActiveRealAudio, isTrue);
      expect(fake.playedPaths, hasLength(1));
      expect(fake.playedPaths.first, endsWith('.wav'));
      expect(fake.playedBytesSnapshots.first, wavBytes1);
      expect(fake.setRates, <double>[1.25]);
      final firstFile = File(fake.playedPaths.first);
      expect(await firstFile.exists(), isTrue);

      // 2. 切播第二段音频：旧临时文件被清理，新音频成功启动
      final started2 = await player.playBytes(
        wavBytes2,
        mimeType: 'audio/mpeg',
      );
      expect(started2, isTrue);
      expect(await firstFile.exists(), isFalse);
      expect(fake.playedPaths, hasLength(2));
      expect(fake.playedPaths.last, endsWith('.mp3'));
      expect(fake.playedBytesSnapshots.last, wavBytes2);
      final secondFile = File(fake.playedPaths.last);
      expect(await secondFile.exists(), isTrue);

      // 3. 在 play() 挂起期间外部调用 stop()：过期请求返回 false 且清理临时文件
      fake.playGate = Completer<void>();
      final inFlight = player.playBytes(wavBytes1, mimeType: 'audio/wav');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await player.stop();
      fake.playGate!.complete();
      fake.playGate = null;
      expect(await inFlight, isFalse);
      expect(player.hasActiveRealAudio, isFalse);
      expect(await secondFile.exists(), isFalse);

      // 4. 播放完成回调正常触发
      expect(await player.playBytes(wavBytes1, mimeType: 'audio/wav'), isTrue);
      fake.emitComplete();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(completedCount, 1);
      expect(player.hasActiveRealAudio, isFalse);

      await player.dispose();
      expect(fake.disposeCalls, 1);
    });

    test(
      '[B1 复核回归] 请求 A play() 挂起期间请求 B 启动成功，A 迟到返回或抛错均不破坏 B 的播放态、焦点与临时文件',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final focusEvents = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('app.velaria/audio_focus'),
              (call) async {
                focusEvents.add('${call.method}:${call.arguments}');
                if (call.method == 'request') return true;
                return null;
              },
            );
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
                const MethodChannel('app.velaria/audio_focus'),
                null,
              );
          debugDefaultTargetPlatformOverride = null;
        });

        final fake = _FakeAudioPlayer();
        final player = StageAudioPlayer(playerFactory: () => fake);
        final bytesA = Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6]);
        final bytesB = Uint8List.fromList(<int>[9, 8, 7, 6, 5, 4]);

        // 场景 1：A 在 play() 挂起 -> B 启动并播放成功 -> A 迟到正常返回 -> B 毫发无伤
        final gateA1 = Completer<void>();
        fake.playGate = gateA1;
        final futureA1 = player.playBytes(bytesA, mimeType: 'audio/wav');
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // 清除 playGate 让 B 顺利启动
        fake.playGate = null;
        final startedB1 = await player.playBytes(bytesB, mimeType: 'audio/mpeg');
        expect(startedB1, isTrue);
        expect(player.hasActiveRealAudio, isTrue);
        final fileB1 = File(fake.playedPaths.last);
        expect(await fileB1.exists(), isTrue);
        final stopCallsBeforeALate = fake.stopCalls;
        final focusCountBeforeALate = focusEvents.length;

        // A 迟到正常返回：不能停掉 B、不能释放 B 的焦点、不能删掉 B 的临时文件
        gateA1.complete();
        expect(await futureA1, isFalse);
        expect(player.hasActiveRealAudio, isTrue);
        expect(await fileB1.exists(), isTrue);
        expect(fake.stopCalls, stopCallsBeforeALate);
        expect(focusEvents.length, focusCountBeforeALate);

        // 场景 2：A 在 play() 挂起 -> B 启动并播放成功 -> A 迟到抛错 -> B 依然毫发无伤
        final gateA2 = Completer<void>();
        fake.playGate = gateA2;
        fake.playError = StateError('A 迟到解码异常');
        final futureA2 = player.playBytes(bytesA, mimeType: 'audio/wav');
        await Future<void>.delayed(const Duration(milliseconds: 20));

        fake.playGate = null;
        fake.playError = null;
        final startedB2 = await player.playBytes(bytesB, mimeType: 'audio/mpeg');
        expect(startedB2, isTrue);
        expect(player.hasActiveRealAudio, isTrue);
        final fileB2 = File(fake.playedPaths.last);
        expect(await fileB2.exists(), isTrue);
        final stopCallsBeforeAErr = fake.stopCalls;
        final focusCountBeforeAErr = focusEvents.length;

        gateA2.complete();
        expect(await futureA2, isFalse);
        expect(player.hasActiveRealAudio, isTrue);
        expect(await fileB2.exists(), isTrue);
        expect(fake.stopCalls, stopCallsBeforeAErr);
        expect(focusEvents.length, focusCountBeforeAErr);

        await player.dispose();
        expect(await fileB2.exists(), isFalse);
      },
    );

    testWidgets(
      '[B2] AssetImageCache 真实 PNG 解码零双释 ImmutableBuffer、不卡队列、有界 LRU 驱逐与零 ui.Image 句柄泄漏',
      (tester) async {
        final pngA = _buildSolidRgbaPng(8, 8, 220, 120, 60); // 256 bytes decoded
        final pngB = _buildSolidRgbaPng(4, 12, 80, 160, 210); // 192 bytes decoded
        final pngC = _buildSolidRgbaPng(8, 8, 50, 200, 100); // 256 bytes decoded
        final assets = <String, Uint8List>{
          'img_a': pngA,
          'img_b': pngB,
          'img_c': pngC,
        };
        final loadCounts = <String, int>{};

        // 预算 480 bytes：可同时容纳 img_a(256) + img_b(192) = 448；再加 img_c(256) 必驱逐最旧 img_a
        final cache = AssetImageCache(
          loadBytes: (id) async {
            loadCounts[id] = (loadCounts[id] ?? 0) + 1;
            return assets[id]!;
          },
          maxBytes: 480,
          maxHighConcurrency: 2,
          maxLowConcurrency: 2,
          registerMemoryPressureObserver: false,
        );

        await tester.runAsync(() async {
          // 1. 并发请求同一张真实 PNG：去重仅加载一次，两个调用方均拿到独立未释放句柄
          final p1 = _resolveImageInfo(
            cache.providerFor('img_a', priority: AssetLoadPriority.high),
          );
          final p2 = _resolveImageInfo(
            cache.providerFor('img_a', priority: AssetLoadPriority.high),
          );
          final infos = await Future.wait<ImageInfo>(<Future<ImageInfo>>[
            p1,
            p2,
          ]);
          expect(loadCounts['img_a'], 1);
          expect(infos[0].image.width, 8);
          expect(infos[0].image.height, 8);
          expect(infos[1].image.width, 8);
          expect(infos[1].image.height, 8);
          expect(cache.activeHighLoads, 0);
          expect(cache.entryCount, 1);
          expect(cache.currentBytes, 256);
          expect(cache.intrinsicSizeOf('img_a'), const Size(8, 8));

          // 2. 缓存命中（零额外 loadBytes）
          final hitInfo = await _resolveImageInfo(
            cache.providerFor('img_a', priority: AssetLoadPriority.low),
          );
          expect(loadCounts['img_a'], 1);
          expect(hitInfo.image.width, 8);

          // 3. 竖图 PNG 并发低优解码 + 触发有界 LRU 驱逐（验证队列不卡死、不双释）
          final bAndC = await Future.wait<ImageInfo>(<Future<ImageInfo>>[
            _resolveImageInfo(
              cache.providerFor('img_b', priority: AssetLoadPriority.low),
            ),
            _resolveImageInfo(
              cache.providerFor('img_c', priority: AssetLoadPriority.low),
            ),
          ]);
          expect(bAndC[0].image.width, 4);
          expect(bAndC[0].image.height, 12);
          expect(cache.intrinsicSizeOf('img_b'), const Size(4, 12));
          expect(bAndC[1].image.width, 8);
          expect(bAndC[1].image.height, 8);
          expect(cache.activeLowLoads, 0);
          expect(cache.activeHighLoads, 0);
          expect(cache.currentBytes, lessThanOrEqualTo(480));
          expect(cache.entryCount, 2);

          // 4. 释放全部调用方 ImageInfo + 清空缓存 -> 验证每个持有句柄均干净释放
          for (final info in <ImageInfo>[...infos, hitInfo, ...bAndC]) {
            info.dispose();
            expect(info.image.debugDisposed, isTrue);
          }
          cache.evictAll();
          expect(cache.entryCount, 0);
          expect(cache.currentBytes, 0);
        });

        cache.dispose();
      },
    );

    testWidgets(
      '[B2 补测] AssetImageCache 损坏 PNG 解码失败后正确释放并发额度并继续调度后续合法图片',
      (tester) async {
        final validPng = _buildSolidRgbaPng(8, 8, 90, 180, 140);
        final corruptPng = Uint8List.fromList(<int>[
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0xFF, 0xAA,
        ]);
        final assets = <String, Uint8List>{
          'bad_img': corruptPng,
          'good_img': validPng,
        };

        final cache = AssetImageCache(
          loadBytes: (id) async => assets[id]!,
          maxBytes: 4096,
          maxHighConcurrency: 1,
          maxLowConcurrency: 1,
          registerMemoryPressureObserver: false,
        );

        await tester.runAsync(() async {
          final badFuture = _resolveImageInfo(
            cache.providerFor('bad_img', priority: AssetLoadPriority.low),
          );
          final goodFuture = _resolveImageInfo(
            cache.providerFor('good_img', priority: AssetLoadPriority.low),
          );

          await expectLater(badFuture, throwsA(anything));
          final goodInfo = await goodFuture;
          expect(goodInfo.image.width, 8);
          expect(goodInfo.image.height, 8);
          expect(cache.activeLowLoads, 0);
          expect(cache.activeHighLoads, 0);
          expect(cache.entryCount, 1);
          goodInfo.dispose();
          cache.evictAll();
        });

        cache.dispose();
      },
    );

    testWidgets(
      '[H1] 切换 TTS 引擎或更改生图连接主机时弹出温和提示并解除旧 secretRef 绑定，绝不跨服务商泄露密钥',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        // 先为 tts_mimo 写入凭据，模拟已有密钥绑定
        final initialMimo = (await gw.listTtsProfiles()).firstWhere(
          (t) => t.id == 'tts_mimo',
        );
        await gw.saveTtsProfile(initialMimo, secretPlaintext: 'mimo-old-key');
        expect(
          (await gw.listTtsProfiles())
              .firstWhere((t) => t.id == 'tts_mimo')
              .hasSecret,
          isTrue,
        );

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        final scroll = find
            .descendant(
              of: find.byKey(const Key('vela_settings_models_section')),
              matching: find.byType(Scrollable),
            )
            .first;

        // 1. 打开 tts_mimo -> 切换引擎为 MiniMax -> 应立即展示温和解绑提示 -> 留空密钥保存 -> hasSecret 变 false
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_tts_profile_card_tts_mimo')),
          300,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_tts_profile_card_tts_mimo')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_tts_kind_miniMax')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_tts_secret_rebind_notice')),
          findsOneWidget,
        );

        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_tts_save_btn')),
          220,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_tts_save_btn')));
        await tester.pumpAndSettle();

        final afterSwitch = (await gw.listTtsProfiles()).firstWhere(
          (t) => t.id == 'tts_mimo',
        );
        expect(afterSwitch.providerKind, TtsProviderKindVm.miniMax);
        expect(afterSwitch.hasSecret, isFalse);

        // 2. 打开生图连接抽屉 -> 编辑含密钥的拼车连接 -> 更改主机为另一域名 -> 出现解绑提示 -> 留空密钥保存 -> hasSecret 变 false
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_image_connections_btn')),
          -260,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_image_connections_btn')),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('编辑连接').first);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('vela_conn_endpoint_field')),
          'https://other-host.example.org/v1',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_conn_secret_rebind_notice')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('vela_conn_save_btn')));
        await tester.pumpAndSettle();

        final conns = await gw.listImageConnections();
        final edited = conns.firstWhere(
          (c) => c.endpoint == 'https://other-host.example.org/v1',
        );
        expect(edited.hasSecret, isFalse);
        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets(
      '[H2 + H3] 单图工坊参考条 NSFW 零解码护栏 + 竖图真实纵横比对齐与导出遮罩 PNG 零偏移',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _SpyWorkshopGateway();
        final shell = AppShellController(gateway: gw);
        final settings = SettingsController(gateway: gw, shell: shell);
        final stage = StageSessionController(gateway: gw, shell: shell);
        addTearDown(() {
          stage.dispose();
          settings.dispose();
          shell.dispose();
        });
        await settings.loadAll();
        await stage.openSession('sess_wugang_1');

        // 构造真实 40×80 竖图 PNG（1:2 纵横比）与一张未揭示 NSFW 候选
        final portraitPng = _buildSolidRgbaPng(40, 80, 180, 140, 90);
        var nsfwDecodeCount = 0;
        final nsfwTracker = _TrackingImageProvider(
          pngBytes: portraitPng,
          onDecode: () => nsfwDecodeCount += 1,
        );

        final candPortrait = IllustrationCandidateVm(
          id: 'cand_portrait',
          assetId: 'asset_portrait',
          resolvedImage: MemoryImage(portraitPng),
          width: 40,
          height: 80,
          modelName: 'nai-5',
          styleName: '暖灯水粉手绘',
          positivePrompt: 'vertical portrait lantern',
        );
        final candNsfw = IllustrationCandidateVm(
          id: 'cand_nsfw',
          assetId: 'asset_nsfw',
          resolvedImage: nsfwTracker,
          width: 40,
          height: 80,
          isNsfw: true,
        );
        // 故意传入过期的 16:10 横图 aspectRatio，验证工坊与画布以真实竖图尺寸纠正
        final illus = IllustrationVm(
          id: 'illus_portrait',
          passageId: 'p_1',
          aspectRatio: 16 / 10,
          candidates: <IllustrationCandidateVm>[candPortrait, candNsfw],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildVelaThemeData(VelaTheme.stageLight),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    key: const Key('open_workshop_btn'),
                    onPressed: () => showImageWorkshopSheet(
                      context: context,
                      stageController: stage,
                      settingsController: settings,
                      illustration: illus,
                      candidateIndex: 0,
                    ),
                    child: const Text('打开工坊'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_workshop_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // [H2] 参考图选择条滚动可见并验证 NSFW 候选被 NsfwFrostedVeil 折叠且零解码
        // 画布自身已拦截单指涂抹防抢滚，因此从画布下方表单区拖动滚动抽屉
        final sheetRect = tester.getRect(
          find.byKey(const Key('vela_image_workshop_sheet')),
        );
        final formScrollAnchor = Offset(
          sheetRect.center.dx,
          sheetRect.bottom - 24,
        );
        for (var i = 0;
            i < 8 &&
                find
                    .byKey(const Key('vela_workshop_ref_cand_nsfw'))
                    .evaluate()
                    .isEmpty;
            i++) {
          await tester.dragFrom(formScrollAnchor, const Offset(0, -180));
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(
          find.byKey(const Key('vela_workshop_ref_cand_nsfw')),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('vela_workshop_ref_cand_nsfw')),
            matching: find.byKey(const Key('vela_nsfw_veil')),
          ),
          findsOneWidget,
        );
        expect(nsfwDecodeCount, 0);

        // 点击掀开后才按需解码
        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('vela_workshop_ref_cand_nsfw')),
            matching: find.byKey(const Key('vela_nsfw_reveal')),
          ),
        );
        await tester.pumpAndSettle();
        expect(nsfwDecodeCount, greaterThan(0));

        // [H3] 滚回顶部验证 ImageMaskCanvas 渲染尺寸为竖图（高 > 宽且比例 1:2）
        final topScrollAnchor = Offset(sheetRect.left + 12, sheetRect.top + 24);
        for (var i = 0; i < 6; i++) {
          await tester.dragFrom(topScrollAnchor, const Offset(0, 220));
          await tester.pumpAndSettle();
        }
        final canvasSize = tester.getSize(
          find.byKey(const Key('vela_image_mask_canvas')),
        );
        expect(canvasSize.height, greaterThan(canvasSize.width));
        expect(canvasSize.width / canvasSize.height, closeTo(0.5, 0.02));

        // 在竖图画布中心涂抹一笔并提交，校验导出 PNG 遮罩尺寸与真实竖图完全一致（40×80）
        final center = tester.getCenter(
          find.byKey(const Key('vela_image_mask_canvas')),
        );
        final gesture = await tester.startGesture(center);
        await gesture.moveBy(const Offset(10, 20));
        await gesture.up();
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_workshop_submit')));
        await tester.pumpAndSettle();

        expect(gw.lastHasMask, isTrue);
        expect(gw.lastMaskPngBytes, isNotNull);
        final (maskW, maskH) = _readPngDimensions(gw.lastMaskPngBytes!);
        expect(maskW, 40);
        expect(maskH, 80);
        await tester.pump(const Duration(seconds: 4));
      },
    );

    test(
      '[H4] Demo 分叉严格按目标楼层回退轨道值、召回快照与微前端态，绝不残留未来楼层状态',
      () async {
        final gw = DemoVelariaGateway();
        // 先在主线续写推进到第 6 层（trust: 68 -> 70，微前端新增「当前层: 6」「最新动向」）
        final advanced = await gw.sendMessage('sess_wugang_1', '我提灯推开后窗向外张望');
        expect(advanced.passages.last.floor, 6);
        expect(
          advanced.trackers
              .firstWhere((t) => t.defId == 'tr_trust')
              .numericValue,
          70,
        );
        expect(advanced.microFrontendState['当前层'], 6);
        expect(advanced.microFrontendState['门闩'], '已落锁');

        // 从第 2 层（p_2）分叉
        final branched = await gw.branchFromPassage(
          'sess_wugang_1',
          'p_2',
          '递信前分叉线',
        );
        expect(branched.passages, hasLength(2));
        expect(branched.passages.last.floor, 2);

        // 1. 轨道值已回退到第 2 层（62），不再残留 68 或 70
        final trust = branched.trackers.firstWhere(
          (t) => t.defId == 'tr_trust',
        );
        expect(trust.numericValue, 62);

        // 2. 召回快照不含任何 floor > 2 的候选或未来节点引用
        final validNodeIds = branched.starMap.nodes.map((n) => n.id).toSet();
        expect(
          branched.recallXRay.candidates.every((c) => c.floor <= 2),
          isTrue,
        );
        expect(
          branched.recallXRay.activeNodeIds.every(validNodeIds.contains),
          isTrue,
        );
        expect(
          branched.recallXRay.seedNodeIds.every(validNodeIds.contains),
          isTrue,
        );

        // 3. 微前端态已回退，不含第 4 层「已落锁」与第 6 层「当前层 / 最新动向」
        expect(branched.microFrontendState['门闩'], '未落锁');
        expect(branched.microFrontendState['信任'], 62);
        expect(branched.microFrontendState.containsKey('当前层'), isFalse);
        expect(branched.microFrontendState.containsKey('最新动向'), isFalse);
      },
    );

    test(
      '[H4 补测] Demo 第 4 层存书签 -> 读档 -> 第 2 层分叉，完整恢复 _floorHistory 还原第 2 层门闩与信任值 62',
      () async {
        final gw = DemoVelariaGateway();
        final initial = await gw.loadSession('sess_wugang_1');
        expect(initial.passages.last.floor, 4);
        expect(initial.microFrontendState['门闩'], '已落锁');
        expect(
          initial.trackers
              .firstWhere((t) => t.defId == 'tr_trust')
              .numericValue,
          68,
        );

        // 1. 第 4 层存书签
        final withBookmark = await gw.createBookmark('sess_wugang_1', '第四层留档');
        final bm = withBookmark.branches.firstWhere(
          (b) => b.isBookmark && b.name == '第四层留档',
        );

        // 2. 读档该书签
        final restored = await gw.switchBranch('sess_wugang_1', bm.id);
        expect(restored.passages.last.floor, 4);
        expect(restored.microFrontendState['门闩'], '已落锁');

        // 3. 在读档后的分支从第 2 层（p_2）分叉 -> 必须精准还原第 2 层门闩与信任值 62
        final branched = await gw.branchFromPassage(
          'sess_wugang_1',
          'p_2',
          '读档后二层分叉',
        );
        expect(branched.passages.last.floor, 2);
        expect(
          branched.trackers
              .firstWhere((t) => t.defId == 'tr_trust')
              .numericValue,
          62,
        );
        expect(branched.microFrontendState['门闩'], '未落锁');
        expect(branched.microFrontendState['信任'], 62);
      },
    );

    test(
      '[H5] 语音标注迟到保存严格校验 sessionId、播放令牌与 annotationId，绝不覆盖切句/切会话后的当前句段',
      () async {
        final gw = _DelayedAudioAnnotationGateway();
        final shell = AppShellController(gateway: gw);
        final stage = StageSessionController(gateway: gw, shell: shell);
        addTearDown(() {
          stage.dispose();
          shell.dispose();
        });

        await stage.openSession('sess_wugang_1');
        stage.toggleSpeakPassage('p_4');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(stage.activeAudioLine?.annotationId, 'ann_0');

        // 1. 场景 A：第 0 句异步保存挂起期间，停止并切到其他段/模拟切句；迟到返回不写错当前句
        final gateA = Completer<AudioLineVm?>();
        gw.updateGate = gateA;
        final saveA = stage.updateCurrentAudioLine(
          expressiveText: '(轻声) 修改后的第0句',
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        // 停止当前朗读并切到另一段（更改播放令牌与段落）
        stage.toggleSpeakPassage('p_1');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(stage.speakingPassageId, 'p_1');
        final p1LineBefore = stage.activeAudioLine;

        gateA.complete(
          const AudioLineVm(
            id: 'seg_0',
            passageId: 'p_4',
            annotationId: 'ann_0',
            speakerName: '沈清梧',
            voiceName: 'MiMo · 冰糖',
            duration: Duration(seconds: 6),
            spokenText: '第一句台词。',
            expressiveText: '(轻声) 修改后的第0句',
          ),
        );
        await saveA;
        // 当前正在播的 p_1 句段绝不被 p_4 的迟到保存覆盖
        expect(stage.speakingPassageId, 'p_1');
        expect(stage.activeAudioLine?.id, p1LineBefore?.id);
        expect(stage.activeAudioLine?.expressiveText, isNot('(轻声) 修改后的第0句'));

        // 2. 场景 B：异步保存挂起期间切换会话 -> 迟到返回直接丢弃，绝不污染新会话
        stage.stopAudio();
        stage.toggleSpeakPassage('p_4');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final gateB = Completer<AudioLineVm?>();
        gw.updateGate = gateB;
        final saveB = stage.updateCurrentAudioLine(
          expressiveText: '(极轻) 跨会话迟到标注',
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        await stage.openSession('sess_bailu_1');
        expect(stage.activeStage?.session.id, 'sess_bailu_1');

        gateB.complete(
          const AudioLineVm(
            id: 'seg_0',
            passageId: 'p_4',
            annotationId: 'ann_0',
            speakerName: '沈清梧',
            voiceName: 'MiMo · 冰糖',
            duration: Duration(seconds: 6),
            spokenText: '第一句台词。',
            expressiveText: '(极轻) 跨会话迟到标注',
          ),
        );
        await saveB;
        expect(stage.activeStage?.session.id, 'sess_bailu_1');
        expect(
          stage.activeStage!.passages.any(
            (p) => p.audioLine?.expressiveText == '(极轻) 跨会话迟到标注',
          ),
          isFalse,
        );

        // 3. 场景 C：同段播放第 0 句 -> 开启修改保存挂起 -> 自动切至第 1 句 -> 第 0 句迟到返回（resynthesize: true）
        // 仅更新第 0 句文本且绝不打断正在播放的第 1 句
        await stage.openSession('sess_wugang_1');
        gw.updateGate = null;
        gw.prepareCallCount = 0;
        stage.toggleSpeakPassage('p_4');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(stage.speakingPassageId, 'p_4');
        expect(stage.activeAudioLine?.annotationId, 'ann_0');
        final prepareCallsBefore = gw.prepareCallCount;

        final gateC = Completer<AudioLineVm?>();
        gw.updateGate = gateC;
        final saveC = stage.updateCurrentAudioLine(
          expressiveText: '(耳语) 第0句延迟修正',
          resynthesize: true,
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // 同段自动切至第 1 句（不改 _audioToken 与 speakingPassageId）
        stage.karaokeClock.onCompleted?.call();
        await Future<void>.delayed(const Duration(milliseconds: 190));
        expect(stage.speakingPassageId, 'p_4');
        expect(stage.activeAudioLine?.annotationId, 'ann_1');

        // 第 0 句迟到返回
        gateC.complete(
          const AudioLineVm(
            id: 'seg_0',
            passageId: 'p_4',
            annotationId: 'ann_0',
            speakerName: '沈清梧',
            voiceName: 'MiMo · 冰糖',
            duration: Duration(seconds: 6),
            spokenText: '第一句台词。',
            expressiveText: '(耳语) 第0句延迟修正',
          ),
        );
        await saveC;
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // 第 0 句文本已精准更新，当前仍在播第 1 句，且未触发重合成打断
        expect(stage.speakingSegments.first.expressiveText, '(耳语) 第0句延迟修正');
        expect(stage.activeAudioLine?.annotationId, 'ann_1');
        expect(stage.activeAudioLine?.spokenText, '第二句台词。');
        expect(gw.prepareCallCount, prepareCallsBefore);
      },
    );

    test('[L1] Demo 显式选择「自由舞台（无世界）」时不再回退角色默认世界', () async {
      final gw = DemoVelariaGateway();
      // 确认世界列表仍存在 world_wugang，且 char_shen 默认指向 world_wugang
      final worlds = await gw.listWorlds();
      expect(worlds.any((w) => w.id == 'world_wugang'), isTrue);

      final freeStage = await gw.startSession(
        characterId: 'char_shen',
        worldId: null,
      );
      expect(freeStage.session.worldId, isNull);
      expect(freeStage.session.worldName, '自由舞台');
      expect(freeStage.session.title, '沈清梧 · 自由舞台');
    });

    testWidgets(
      '[L2] 开发者诊断抽屉：复制脱敏包不附带原始搜索文本，且快速输入受查询代次保护不被迟到响应覆盖',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        String? copiedClipboard;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                final args = call.arguments as Map<Object?, Object?>;
                copiedClipboard = args['text'] as String?;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final gw = _OutOfOrderDevLogGateway();
        final slowGate = Completer<List<DevLogEntryVm>>();
        final fastGate = Completer<List<DevLogEntryVm>>();
        gw.gates['secret_query_a'] = slowGate;
        gw.gates['secret_query_ab'] = fastGate;

        final shell = AppShellController(gateway: gw);
        final settings = SettingsController(gateway: gw, shell: shell);
        addTearDown(() {
          settings.dispose();
          shell.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildVelaThemeData(VelaTheme.stageLight),
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  key: const Key('open_devlog_btn'),
                  onPressed: () => showDevDiagnosticsSheet(
                    context,
                    settingsController: settings,
                  ),
                  child: const Text('诊断'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_devlog_btn')));
        await tester.pumpAndSettle();

        // 连续输入两次：第一次慢响应，第二次快响应
        await tester.enterText(
          find.byKey(const Key('vela_devlog_search_field')),
          'secret_query_a',
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(const Key('vela_devlog_search_field')),
          'secret_query_ab',
        );
        await tester.pump();

        // 较新的第二次响应先返回
        fastGate.complete(<DevLogEntryVm>[
          const DevLogEntryVm(
            id: 202,
            timestampMs: 1700000000000,
            category: DevLogCategoryVm.system,
            level: DevLogLevelVm.info,
            summary: '最新查询结果_AB',
            traceId: 'trace-ab',
          ),
        ]);
        await tester.pumpAndSettle();
        expect(find.text('最新查询结果_AB'), findsOneWidget);

        // 较旧的第一次响应迟到返回 -> 被查询代次忽略，绝不覆盖最新列表
        slowGate.complete(<DevLogEntryVm>[
          const DevLogEntryVm(
            id: 101,
            timestampMs: 1700000000000,
            category: DevLogCategoryVm.system,
            level: DevLogLevelVm.warn,
            summary: '过期迟到结果_A',
            traceId: 'trace-a',
          ),
        ]);
        await tester.pumpAndSettle();
        expect(find.text('最新查询结果_AB'), findsOneWidget);
        expect(find.text('过期迟到结果_A'), findsNothing);

        // 复制排障日志：绝不包含搜索框原始文本，且完整包含已加载条目
        await tester.tap(find.byKey(const Key('vela_devlog_copy_btn')));
        await tester.pumpAndSettle();
        expect(copiedClipboard, isNotNull);
        expect(copiedClipboard, isNot(contains('secret_query_ab')));
        expect(copiedClipboard, contains('最新查询结果_AB'));
        expect(copiedClipboard, contains('#trace-ab'));

        // 诊断助手摘要仍保持原有结构化脱敏 JSON 契约
        final decoded =
            jsonDecode(
                  diagnosticSummary(
                    await settings.gateway.diagnosticsSnapshot(),
                  ),
                )
                as Map<String, dynamic>;
        expect(decoded.containsKey('filter'), isFalse);
        expect(decoded.containsKey('recentLogs'), isTrue);

        // 推进 4 秒清空 showNotice 自动消失定时器
        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets('[L3] 生图连接保存失败时保留表单不关闭且不丢失用户输入', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _FailingConnectionGateway();
      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();
      final scroll = find.byType(Scrollable).first;

      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_image_connections_btn')),
        200,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('vela_image_connections_btn')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('+ 拼车 (NAI)'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('vela_conn_name_field')),
        '我的珍贵拼车配置',
      );
      await tester.enterText(
        find.byKey(const Key('vela_conn_endpoint_field')),
        'https://my-custom-relay.example.net',
      );
      await tester.tap(find.byKey(const Key('vela_conn_save_btn')));
      await tester.pumpAndSettle();

      // 保存失败时表单保持打开，用户输入完好保留，并展示明确失败提示
      expect(find.byKey(const Key('vela_conn_name_field')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('vela_conn_name_field')))
            .controller!
            .text,
        '我的珍贵拼车配置',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('vela_conn_endpoint_field')),
            )
            .controller!
            .text,
        'https://my-custom-relay.example.net',
      );
      expect(find.byKey(const Key('vela_conn_save_error')), findsOneWidget);
    });
  });
}
