import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/theme.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/loopback_micro_server.dart';
import 'package:velaria/widgets/engines/micro_assets.dart';
import 'package:velaria/widgets/engines/micro_frontend_bridge.dart';

void main() {
  final packed = '1' * 64;
  final global = '2' * 64;
  final local = '3' * 64;
  final uploaded = '4' * 64;
  final foreign = '5' * 64;
  final bytes = Uint8List.fromList([1, 2, 3]);

  test('Demo 上传 ID 可通过真实贴图白名单', () async {
    final gateway = DemoVelariaGateway();
    addTearDown(gateway.dispose);
    final id = await gateway.uploadAsset(bytes, 'image/png');
    expect(isMicroAssetId(id), isTrue);
    final access = MicroAssetAccess(
      allowedAssetIds: () => {id},
      read: gateway.readMicroImage,
    );
    expect((await access.resolve(id))?.bytes, bytes);
  });

  test('剧本授权包含 dataAssets、不包含 HTML/scripts 或其他场景的资源，并按快照键缓存避免重复构集', () async {
    final dataId = '6' * 64;
    final scriptId = '7' * 64;
    var scenario = Scenario(
      uiBundleAssetId: foreign,
      coverAssetId: global,
      uiAssets: [ScenarioUiAsset(name: 'bg', imageAssetId: packed)],
      dataAssets: [ScenarioDataAsset(name: 'items', dataAssetId: dataId)],
      scripts: [
        ScenarioScript(
          id: 'rules',
          name: '规则',
          event: sdk.HookEvent.beforePromptAssemble,
          scriptAssetId: scriptId,
        ),
      ],
    );
    expect(scenario.namedUiAssets, {'bg': packed});
    expect(scenario.namedDataAssets, {'items': dataId});
    expect(scenario.imageAssetIds, {global, packed, dataId});
    expect(scenario.imageAssetIds.contains(scriptId), isFalse);
    expect(scenario.assetIds, {global, packed, dataId, scriptId, foreign});
    var allowedCalls = 0;
    final read = <String>[];
    final access = MicroAssetAccess(
      allowedAssetIds: () {
        allowedCalls++;
        return scenario.imageAssetIds;
      },
      snapshotKey: () => scenario,
      read: (id) async {
        read.add(id);
        return (
          mimeType: id == global
              ? 'text/html'
              : (id == dataId ? 'application/json' : 'image/png'),
          bytes: bytes,
        );
      },
    );
    for (final bad in [
      foreign,
      scriptId,
      'f',
      'A' * 64,
      '$packed/..',
      '../$packed',
    ]) {
      expect(await access.resolve(bad), isNull);
    }
    expect(read, isEmpty);
    expect(await access.resolve(global), isNull);
    expect((await access.resolve(packed))?.bytes, bytes);
    expect((await access.resolve(packed))?.bytes, bytes);
    expect((await access.resolve(dataId))?.bytes, bytes);
    expect(allowedCalls, 1);

    // 快照变更时自动刷新白名单缓存
    scenario = Scenario(
      uiAssets: [ScenarioUiAsset(name: 'next', imageAssetId: uploaded)],
    );
    expect(await access.resolve(packed), isNull);
    expect((await access.resolve(uploaded))?.bytes, bytes);
    expect(allowedCalls, 2);
  });

  test('白名单允许安全图片、安全音频和 JSON，拒绝 HTML、脚本和空资产', () async {
    var asset = (mimeType: 'image/svg+xml', bytes: bytes);
    final access = MicroAssetAccess(
      allowedAssetIds: () => {packed},
      read: (_) async => asset,
    );
    for (final mime in [
      'image/png',
      'image/svg+xml',
      'image/jpeg',
      'image/webp',
      'image/gif',
      'image/avif',
      'image/bmp',
      'audio/mpeg',
      'audio/ogg',
      'audio/wav',
      'audio/webm',
      'audio/mp4',
      'audio/aac',
      'audio/flac',
      'application/json',
    ]) {
      asset = (mimeType: mime, bytes: bytes);
      expect(await access.resolve(packed), asset, reason: mime);
    }
    expect(await access.resolve(foreign), isNull);
    for (final mime in ['text/html', 'application/javascript', 'text/plain']) {
      asset = (mimeType: mime, bytes: bytes);
      expect(await access.resolve(packed), isNull, reason: mime);
    }
    asset = (mimeType: 'image/svg+xml', bytes: Uint8List(0));
    expect(await access.resolve(packed), isNull);
  });

  test('插件资产缓存 KV 引用并在 upload/put/delete/session/onMount 时精准失效，且拦截全部宿主命令', () async {
    var hasKv = true;
    String? session = 'story';
    var kvQueries = 0;
    PanelAssets panel() => PanelAssets(
      pluginId: 'one',
      sessionId: () => session,
      assetIds: [packed],
      read: (id) async => (mimeType: 'image/png', bytes: bytes),
      dispatchRaw: (request) async {
        if (request['type'] == 'command') {
          final cmd = request['command'] as Map;
          if (cmd['type'] == 'delete_plugin_kv') {
            hasKv = false;
            return null;
          }
          if (cmd['type'] == 'put_plugin_kv') {
            hasKv = true;
            return null;
          }
          return {'id': uploaded};
        }
        kvQueries++;
        final query = request['query'] as Map;
        expect(query['pluginId'], 'one');
        expect(query['type'], 'list_plugin_kv');
        if (!hasKv) return {};
        return query['sessionId'] == null
            ? {
                'assetId': foreign,
                'icons': [
                  {'imageAssetId': global},
                ],
                'any': {'id': foreign},
              }
            : {
                'background': {'assetId': local},
              };
      },
    );
    final current = panel();
    for (final id in [global, local, packed]) {
      expect(await current.access.resolve(id), isNotNull);
    }
    final queriesAfterFirst = kvQueries;
    // 重复读取命中 KV 缓存，不再重复跑 KV RPC
    expect(await current.access.resolve(global), isNotNull);
    expect(await current.access.resolve(local), isNotNull);
    expect(kvQueries, queriesAfterFirst);

    for (final id in [foreign, uploaded]) {
      expect(await current.access.resolve(id), isNull);
    }
    expect(kvQueries, queriesAfterFirst);

    Future<Object?> send(Map<String, Object?> command) =>
        current.dispatch({'type': 'command', 'command': command});
    Future<Object?> ask(Map<String, Object?> query) =>
        current.dispatch({'type': 'query', 'query': query});

    await expectLater(
      send({
        'type': 'put_plugin_kv',
        'pluginId': 'one',
        'value': {'assetId': foreign},
      }),
      throwsStateError,
    );
    await expectLater(
      send({'type': 'put_plugin_kv', 'pluginId': 'other', 'value': {}}),
      throwsStateError,
    );
    for (final op in [
      'export_scenario_pack',
      'export_plugin_pack',
      'import_scenario_package',
      'export_scenario_package',
      'import_plugin_package',
      'export_plugin_package',
      'apply_plugin_update',
      'cancel_plugin_update',
      'commit_scenario_state',
    ]) {
      await expectLater(send({'type': op}), throwsStateError, reason: op);
    }
    for (final op in [
      'inspect_scenario_package',
      'inspect_plugin_package',
      'list_scenario_kv',
    ]) {
      await expectLater(ask({'type': op}), throwsStateError, reason: op);
    }
    await expectLater(
      send({
        'type': 'send_message',
        'sessionId': 'story',
        'content': 'hi',
        'scenarioKvPatch': [
          {'key': 'secret', 'value': 1},
        ],
      }),
      throwsStateError,
    );
    await expectLater(
      send({
        'type': 'send_message',
        'sessionId': 'story',
        'content': 'hi',
        'scenarioKvPatch': {'secret': 1},
      }),
      throwsStateError,
    );
    // 空 scenarioKvPatch 不误拦普通插件发消息
    await send({
      'type': 'send_message',
      'sessionId': 'story',
      'content': 'hi',
      'scenarioKvPatch': const <Object?>[],
    });

    await send({'type': 'upload_asset'});
    expect(await current.access.resolve(uploaded), isNotNull);
    expect(await panel().access.resolve(uploaded), isNull);
    current.access.onMount!();
    expect(await current.access.resolve(uploaded), isNull);
    final pendingUpload = send({'type': 'upload_asset'});
    current.access.onMount!();
    await pendingUpload;
    expect(await current.access.resolve(uploaded), isNull);

    // 会话切换自动失效 KV 缓存
    session = null;
    expect(await current.access.resolve(local), isNull);
    expect(await current.access.resolve(global), isNotNull);

    // delete_plugin_kv 精准失效 KV 缓存
    await send({'type': 'delete_plugin_kv', 'pluginId': 'one', 'key': 'icons'});
    expect(await current.access.resolve(global), isNull);

    // put_plugin_kv 精准失效并恢复 KV 缓存
    await send({
      'type': 'put_plugin_kv',
      'pluginId': 'one',
      'key': 'icons',
      'value': {'assetId': packed},
    });
    expect(await current.access.resolve(global), isNotNull);
  });

  test('KV 资产缓存随 headCommitId 失效、并发冷读去重且迟到旧结果不覆盖新缓存', () async {
    String? session = 'story';
    String? headCommit = 'commit_1';
    var kvQueries = 0;
    Completer<Map<String, Object?>>? gate;

    final panel = PanelAssets(
      pluginId: 'one',
      sessionId: () => session,
      headCommitId: () => headCommit,
      assetIds: const [],
      read: (id) async => (mimeType: 'image/png', bytes: bytes),
      dispatchRaw: (request) async {
        final query = request['query'] as Map;
        if (query['sessionId'] == null) {
          return <String, Object?>{};
        }
        kvQueries++;
        if (gate != null) {
          final currentGate = gate!;
          gate = null;
          return currentGate.future;
        }
        return {
          'current': {
            'assetId': headCommit == 'commit_1' ? local : uploaded,
          },
        };
      },
    );

    // 1. 同一缓存代次并发冷读共享同一个 Future，只打一次会话 KV RPC
    final firstGate = Completer<Map<String, Object?>>();
    gate = firstGate;
    final concurrent = Future.wait([
      panel.access.resolve(local),
      panel.access.resolve(local),
      panel.access.resolve(local),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(kvQueries, 1);
    firstGate.complete({
      'current': {'assetId': local},
    });
    final results = await concurrent;
    expect(results.every((r) => r != null), isTrue);
    expect(kvQueries, 1);

    // 2. 流式正文增量期间 headCommitId 不变，syncStageState 不会无谓失效缓存
    panel.syncStageState();
    expect(await panel.access.resolve(local), isNotNull);
    expect(kvQueries, 1);

    // 3. 发生分支切换/回退/新提交时 headCommitId 改变，递增代次并失效 KV 缓存
    headCommit = 'commit_2';
    panel.syncStageState();
    expect(await panel.access.resolve(local), isNull);
    expect(await panel.access.resolve(uploaded), isNotNull);
    expect(kvQueries, 2);

    // 4. 在途旧冷读落后于失效后的新代次时，迟到结果绝不覆盖新缓存
    headCommit = 'commit_3';
    panel.syncStageState();
    final staleGate = Completer<Map<String, Object?>>();
    gate = staleGate;
    final staleFuture = panel.access.resolve(local);
    await Future<void>.delayed(Duration.zero);
    expect(kvQueries, 3);

    // 在 staleFuture 尚未返回前切回 commit_1 并触发新代次读取
    headCommit = 'commit_1';
    panel.syncStageState();
    expect(await panel.access.resolve(local), isNotNull);
    expect(kvQueries, 4);

    // 旧代次迟到返回只含 uploaded，不得覆盖 commit_1 的缓存，且调用方重试最新代次拿到新结果
    staleGate.complete({
      'current': {'assetId': uploaded},
    });
    expect(await staleFuture, isNotNull);
    expect(await panel.access.resolve(local), isNotNull);
    expect(await panel.access.resolve(uploaded), isNull);
    expect(kvQueries, 4);
  });

  test('PanelAssets 订阅 pluginKvChanges 精准失效并在途旧读自动重试最新代次', () async {
    final kvEvents =
        StreamController<({String? pluginId, String? sessionId})>.broadcast();
    addTearDown(kvEvents.close);

    var currentAsset = local;
    var kvQueries = 0;
    Completer<Map<String, Object?>>? gate;

    final panel = PanelAssets(
      pluginId: 'one',
      sessionId: () => 'story',
      headCommitId: () => 'commit_1',
      assetIds: const [],
      read: (id) async => (mimeType: 'image/png', bytes: bytes),
      pluginKvChanges: kvEvents.stream,
      dispatchRaw: (request) async {
        final query = request['query'] as Map;
        if (query['sessionId'] == null) return <String, Object?>{};
        kvQueries++;
        if (gate != null) {
          final currentGate = gate!;
          gate = null;
          return currentGate.future;
        }
        return {
          'current': {'assetId': currentAsset},
        };
      },
    );
    addTearDown(panel.dispose);

    // 1. 首次冷读缓存 local
    expect(await panel.access.resolve(local), isNotNull);
    expect(await panel.access.resolve(uploaded), isNull);
    expect(kvQueries, 1);

    // 2. 其他插件或其他会话事件不触发失效
    kvEvents.add((pluginId: 'other', sessionId: 'story'));
    kvEvents.add((pluginId: 'one', sessionId: 'other_story'));
    await Future<void>.delayed(Duration.zero);
    expect(await panel.access.resolve(local), isNotNull);
    expect(kvQueries, 1);

    // 3. 在途旧读期间收到本插件事件失效，旧读返回后自动重试最新代次拿到 uploaded
    final firstGate = Completer<Map<String, Object?>>();
    gate = firstGate;
    currentAsset = local;
    kvEvents.add((pluginId: 'one', sessionId: 'story'));
    await Future<void>.delayed(Duration.zero);
    final inFlight = panel.access.resolve(uploaded);
    await Future<void>.delayed(Duration.zero);
    expect(kvQueries, 2);

    currentAsset = uploaded;
    kvEvents.add((pluginId: 'one', sessionId: 'story'));
    await Future<void>.delayed(Duration.zero);
    firstGate.complete({
      'current': {'assetId': local},
    });
    expect(await inFlight, isNotNull);
    expect(kvQueries, 3);

    // 4. 全局恢复事件（pluginId == null）同样触发失效
    currentAsset = local;
    kvEvents.add((pluginId: null, sessionId: null));
    await Future<void>.delayed(Duration.zero);
    expect(await panel.access.resolve(local), isNotNull);
    expect(kvQueries, 4);

    // 5. dispose 后取消订阅，不再响应事件
    panel.dispose();
    currentAsset = uploaded;
    kvEvents.add((pluginId: 'one', sessionId: 'story'));
    await Future<void>.delayed(Duration.zero);
    expect(await panel.access.resolve(uploaded), isNull);
    expect(kvQueries, 4);
  });

  test('同步失效立即阻断新请求与仍在读取的贴图', () async {
    final started = Completer<void>();
    final finish = Completer<void>();
    final bridge = VelariaCardBridgeController(
      assetAccess: MicroAssetAccess(
        allowedAssetIds: () => {packed},
        read: (_) async {
          started.complete();
          await finish.future;
          return (mimeType: 'image/png', bytes: bytes);
        },
      ),
    );
    addTearDown(bridge.dispose);
    final server = await LoopbackMicroServer.start(
      VelariaSandboxedWebViewConfig(
        bridge: bridge,
        theme: VelaTheme.stageLight,
        rawHtml: '<img>',
        cspHeader: buildVelariaCardCspHeader(includeFrameAncestors: true),
        isUrlAllowed: isVelariaAllowedCardUrl,
        onBridgeMessage: bridge.handleBridgeMessage,
      ),
    );
    addTearDown(server.close);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    Future<void> denied(String path) async {
      final request = await client.getUrl(server.indexUri.resolve(path));
      final response = await request.close();
      expect(response.statusCode, HttpStatus.notFound);
      expect(await response.expand((bytes) => bytes).toList(), isEmpty);
    }

    final pending = denied('asset/$packed');
    await started.future;
    server.invalidate();
    finish.complete();
    await pending;
    await denied('index.html');
    await denied('asset/$packed');
  });

  test('回环源文档保持 no-store，资产 200 返回 immutable 缓存且仅服务当前 nonce 与白名单', () async {
    final bridge = VelariaCardBridgeController(
      initialSessionId: 'first',
      assetAccess: MicroAssetAccess(
        allowedAssetIds: () => {packed},
        read: (id) async => (mimeType: 'image/png', bytes: bytes),
      ),
    );
    addTearDown(bridge.dispose);
    final csp = buildVelariaCardCspHeader(includeFrameAncestors: true);
    final config = VelariaSandboxedWebViewConfig(
      bridge: bridge,
      theme: VelaTheme.stageLight,
      rawHtml: '<img>',
      cspHeader: csp,
      isUrlAllowed: isVelariaAllowedCardUrl,
      onBridgeMessage: bridge.handleBridgeMessage,
    );
    final server = await LoopbackMicroServer.start(config);
    addTearDown(server.close);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    final index = server.indexUri;
    expect(index.host, '127.0.0.1');
    expect(index.path, matches(r'^/[a-f0-9]{32}/index\.html$'));
    Future<List<int>> get(String path, int status) async {
      final req = await client.getUrl(index.resolve(path));
      final response = await req.close();
      expect(response.statusCode, status, reason: path);
      final isAssetOk = status == 200 && path.startsWith('asset/');
      expect(
        response.headers.value('cache-control'),
        isAssetOk ? 'private, max-age=31536000, immutable' : 'no-store',
        reason: path,
      );
      expect(response.headers.value('x-content-type-options'), 'nosniff');
      if (status == 200) {
        expect(
          response.headers.value('content-security-policy'),
          path.startsWith('asset/')
              ? "default-src 'none'; style-src 'unsafe-inline'"
              : csp,
        );
      }
      if (path == 'asset/$packed' && status == 200) {
        expect(response.headers.contentType?.mimeType, 'image/png');
      }
      return response.fold<List<int>>([], (buf, chunk) => buf..addAll(chunk));
    }

    expect(
      utf8.decode(await get('index.html', 200)),
      contains(index.resolve('asset/').toString()),
    );
    expect(await get('asset/$packed', 200), bytes);
    for (final path in [
      '/index.html',
      '/other/asset/$packed',
      '../asset/$packed',
      'asset/$foreign',
      'asset/abc',
      'asset/$packed?x=1',
      'asset/$packed/more',
      'index.html?x=1',
    ]) {
      expect(await get(path, 404), isEmpty);
    }
    bridge.resetForSession(sessionId: 'second');
    expect(await get('asset/$packed', 404), isEmpty);
    await server.close();
    await expectLater(
      Socket.connect(index.host, index.port),
      throwsA(isA<SocketException>()),
    );
  });

  test('isValidRemoteMediaRelPath 与 parseRemoteMediaRelPath 校验多级中文路径并统一 256 码点上限', () {
    expect(
      isValidRemoteMediaRelPath('v1/portraits/npc_vesper_mask_full.webp'),
      isTrue,
    );
    expect(isValidRemoteMediaRelPath('立绘/星穹 岚.webp'), isTrue);
    expect(isValidRemoteMediaRelPath('a' * 256), isTrue);
    expect(isValidRemoteMediaRelPath('立' * 256), isTrue);
    expect(isValidRemoteMediaRelPath('🎭' * 256), isTrue);
    for (final bad in [
      '',
      '/',
      '/v1/a.webp',
      'v1//a.webp',
      'v1/a.webp/',
      '.',
      '..',
      'v1/./a.webp',
      'v1/../a.webp',
      r'v1\a.webp',
      'v1/a?b.webp',
      'v1/a#b.webp',
      'v1/a\x00b.webp',
      'v1/a\nb.webp',
      'v1/a\x7fb.webp',
      'a' * 257,
      '立' * 257,
      '🎭' * 257,
    ]) {
      expect(isValidRemoteMediaRelPath(bad), isFalse, reason: bad);
    }

    expect(
      parseRemoteMediaRelPath('v1/portraits/npc_vesper_mask_full.webp'),
      'v1/portraits/npc_vesper_mask_full.webp',
    );
    expect(
      parseRemoteMediaRelPath('v1/portraits/hero%2001.webp?v=2#top'),
      'v1/portraits/hero 01.webp',
    );
    expect(
      parseRemoteMediaRelPath('v1/%E7%AB%8B%E7%BB%98/a.webp'),
      'v1/立绘/a.webp',
    );
    expect(
      parseRemoteMediaRelPath('%E7%AB%8B%E7%BB%98/%E6%98%9F%E7%A9%B9%20%E5%B2%9A.webp?v=1'),
      '立绘/星穹 岚.webp',
    );
    // 256 个百分号编码中文字符（256 × 9 = 2304 字节）完整放行
    expect(
      parseRemoteMediaRelPath('%E7%AB%8B' * 256),
      '立' * 256,
    );
    for (final bad in [
      '',
      '/',
      '/v1/a.webp',
      'v1//a.webp',
      'v1/a.webp/',
      '.',
      '..',
      'v1/./a.webp',
      'v1/../a.webp',
      'v1/%2e%2e/a.webp',
      'v1/%2E/a.webp',
      'v1/a%2Fb.webp',
      'v1/a%5Cb.webp',
      'v1/a%3Fb.webp',
      'v1/a%23b.webp',
      r'v1\a.webp',
      'v1/a%00b.webp',
      'v1/a%0Ab.webp',
      'v1/a%7Fb.webp',
      'v1/%ZZ.webp',
      'v1/%FF.webp',
      '%FF.webp',
      'a' * 257,
      '%E7%AB%8B' * 257,
    ]) {
      expect(parseRemoteMediaRelPath(bad), isNull, reason: bad);
    }
  });

  test('kAllowedRemoteMediaMimes 严格对齐后端 11 种白名单并排除 SVG/BMP/WebM/AAC', () {
    expect(kAllowedMicroAssetMimes.length, 15);
    expect(kAllowedRemoteMediaMimes, const <String>{
      'image/png',
      'image/jpeg',
      'image/webp',
      'image/gif',
      'image/avif',
      'audio/mpeg',
      'audio/ogg',
      'audio/wav',
      'audio/mp4',
      'audio/flac',
      'application/json',
    });
    for (final blocked in const [
      'image/svg+xml',
      'image/bmp',
      'audio/webm',
      'audio/aac',
      'text/html',
    ]) {
      expect(kAllowedRemoteMediaMimes.contains(blocked), isFalse, reason: blocked);
    }
  });

  test('PanelAssets 拦截远程媒体宿主专有命令', () async {
    final panel = PanelAssets(
      pluginId: 'one',
      sessionId: () => 'story',
      assetIds: const [],
      read: (_) async => null,
      dispatchRaw: (_) async => null,
    );
    await expectLater(
      panel.dispatch({
        'type': 'command',
        'command': {'type': 'resolve_scenario_remote_media'},
      }),
      throwsStateError,
    );
    await expectLater(
      panel.dispatch({
        'type': 'command',
        'command': {'type': 'clear_remote_media_cache'},
      }),
      throwsStateError,
    );
    await expectLater(
      panel.dispatch({
        'type': 'query',
        'query': {'type': 'remote_media_cache_stats'},
      }),
      throwsStateError,
    );
  });

  test('LoopbackMicroServer /remote/<mountNonce>/<nested/relPath> 返回 200+immutable 并严拒越权与非法路径', () async {
    final webpBytes = Uint8List.fromList([
      0x52, 0x49, 0x46, 0x46, 0x04, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50,
    ]);
    final requests = <(String, String)>[];
    final bridge = VelariaCardBridgeController(initialSessionId: 'sess_1');
    addTearDown(bridge.dispose);

    Future<MicroImage?> reader(String sid, String rel) async {
      requests.add((sid, rel));
      if (rel == 'v1/portraits/npc_vesper_mask_full.webp' ||
          rel == 'v1/portraits/hero 01.webp' ||
          rel == '立绘/星穹 岚.webp') {
        return (mimeType: 'image/webp', bytes: webpBytes);
      }
      if (rel == 'v1/bad.svg') {
        return (mimeType: 'image/svg+xml', bytes: Uint8List.fromList([60, 62]));
      }
      if (rel == 'v1/bad.webm') {
        return (mimeType: 'audio/webm', bytes: webpBytes);
      }
      if (rel == 'v1/bad.html') {
        return (mimeType: 'text/html', bytes: Uint8List.fromList([60, 62]));
      }
      if (rel == 'v1/throws.webp') {
        throw StateError('network error');
      }
      return null;
    }

    final server = await LoopbackMicroServer.start(
      VelariaSandboxedWebViewConfig(
        bridge: bridge,
        theme: VelaTheme.stageLight,
        rawHtml: '<img>',
        cspHeader: buildVelariaCardCspHeader(includeFrameAncestors: true),
        isUrlAllowed: isVelariaAllowedCardUrl,
        onBridgeMessage: bridge.handleBridgeMessage,
        hasRemoteMediaOrigins: true,
        remoteMediaReader: reader,
      ),
    );
    addTearDown(server.close);

    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));

    Future<({int status, HttpHeaders headers, List<int> body})> fetchRaw(
      String rawPath,
    ) async {
      final uri = Uri.parse('http://${server.indexUri.authority}$rawPath');
      final req = await client.getUrl(uri);
      final res = await req.close();
      final body = await res.fold<List<int>>([], (b, c) => b..addAll(c));
      return (status: res.statusCode, headers: res.headers, body: body);
    }

    // index.html 注入 remoteBaseUrl 且保持零外链 CSP
    final indexRes = await fetchRaw(server.indexUri.path);
    expect(indexRes.status, 200);
    final html = utf8.decode(indexRes.body);
    expect(html, contains(server.remoteBaseUri.toString()));
    expect(html, contains("img-src 'self' data: blob:"));
    expect(html, contains('remoteAssetUrl:'));

    // 合法多级相对路径返回 200 + immutable + nosniff + 受控 MIME
    final ok = await fetchRaw(
      '/remote/${server.mountNonce}/v1/portraits/npc_vesper_mask_full.webp',
    );
    expect(ok.status, 200);
    expect(ok.body, webpBytes);
    expect(ok.headers.contentType?.mimeType, 'image/webp');
    expect(
      ok.headers.value('cache-control'),
      'private, max-age=31536000, immutable',
    );
    expect(ok.headers.value('x-content-type-options'), 'nosniff');

    // 带 query 和百分号编码段（含中文目录/空格文件名）也正常解码并命中
    final okWithQuery = await fetchRaw(
      '/remote/${server.mountNonce}/v1/portraits/hero%2001.webp?v=1',
    );
    expect(okWithQuery.status, 200);
    expect(okWithQuery.body, webpBytes);
    final okChinese = await fetchRaw(
      '/remote/${server.mountNonce}/%E7%AB%8B%E7%BB%98/%E6%98%9F%E7%A9%B9%20%E5%B2%9A.webp',
    );
    expect(okChinese.status, 200);
    expect(okChinese.body, webpBytes);
    expect(requests, [
      ('sess_1', 'v1/portraits/npc_vesper_mask_full.webp'),
      ('sess_1', 'v1/portraits/hero 01.webp'),
      ('sess_1', '立绘/星穹 岚.webp'),
    ]);

    // 错误 nonce / 非法路径 / 越权 MIME（含 SVG/WebM）/ reader 异常均返回 404
    for (final badPath in [
      '/remote/${'0' * 32}/v1/portraits/npc_vesper_mask_full.webp',
      '/remote/${server.mountNonce}/',
      '/remote/${server.mountNonce}/v1//a.webp',
      '/remote/${server.mountNonce}/v1/%2e%2e/secret.webp',
      '/remote/${server.mountNonce}/v1/a%2Fb.webp',
      '/remote/${server.mountNonce}/v1/a%5Cb.webp',
      '/remote/${server.mountNonce}/v1/a%00b.webp',
      '/remote/${server.mountNonce}/${'a' * 257}',
      '/remote/${server.mountNonce}/v1/bad.svg',
      '/remote/${server.mountNonce}/v1/bad.webm',
      '/remote/${server.mountNonce}/v1/bad.html',
      '/remote/${server.mountNonce}/v1/throws.webp',
      '/remote/${server.mountNonce}/v1/missing.webp',
    ]) {
      final res = await fetchRaw(badPath);
      expect(res.status, 404, reason: badPath);
      expect(res.body, isEmpty, reason: badPath);
      expect(res.headers.value('cache-control'), 'no-store', reason: badPath);
    }

    // 切会话立即阻断旧服务器
    bridge.resetForSession(sessionId: 'sess_2');
    final afterSwitch = await fetchRaw(
      '/remote/${server.mountNonce}/v1/portraits/npc_vesper_mask_full.webp',
    );
    expect(afterSwitch.status, 404);

    // 安全模式 / 无 mediaOrigins / 扩展模式均返回 404 且不注入有效 remoteBaseUrl
    for (final scenario in [
      (name: 'safeMode', hasOrigins: true, safeMode: true, dispatch: false),
      (name: 'noOrigins', hasOrigins: false, safeMode: false, dispatch: false),
      (name: 'extension', hasOrigins: true, safeMode: false, dispatch: true),
    ]) {
      final b = VelariaCardBridgeController(initialSessionId: 'sess_1');
      addTearDown(b.dispose);
      final s = await LoopbackMicroServer.start(
        VelariaSandboxedWebViewConfig(
          bridge: b,
          theme: VelaTheme.stageLight,
          rawHtml: '<img>',
          cspHeader: buildVelariaCardCspHeader(includeFrameAncestors: true),
          isUrlAllowed: isVelariaAllowedCardUrl,
          onBridgeMessage: b.handleBridgeMessage,
          hasRemoteMediaOrigins: scenario.hasOrigins,
          remoteMediaReader: reader,
          safeMode: scenario.safeMode,
          enableDispatchApi: scenario.dispatch,
        ),
      );
      addTearDown(s.close);
      final req = await client.getUrl(
        Uri.http(
          s.indexUri.authority,
          '/remote/${s.mountNonce}/v1/portraits/npc_vesper_mask_full.webp',
        ),
      );
      final res = await req.close();
      expect(res.statusCode, 404, reason: scenario.name);
      await res.drain<void>();

      final docReq = await client.getUrl(s.indexUri);
      final docRes = await docReq.close();
      final docHtml = await utf8.decodeStream(docRes);
      expect(docHtml, isNot(contains('/remote/${s.mountNonce}')), reason: scenario.name);
      if (scenario.dispatch) {
        expect(docHtml, isNot(contains('remoteAssetUrl')), reason: scenario.name);
      } else {
        expect(docHtml, contains('var _remoteBaseUrl = "";'), reason: scenario.name);
      }
    }
  });
}
