import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/theme.dart';
import 'package:velaria/design/design.dart';
import 'package:velaria/pages/library/scenario_editors.dart';
import 'package:velaria/pages/library/scenario_workspace_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/desktop_micro_webview.dart';
import 'package:velaria/widgets/engines/micro_assets.dart';
import 'package:velaria/widgets/engines/micro_frontend_bridge.dart';
import 'package:velaria/widgets/extension_slot_sheet.dart';

Future<String> upload(NativeVelariaGateway gateway, Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(color, BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(1, 1);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return gateway.uploadAsset(png!.buffer.asUint8List(), 'image/png');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('移除 meta 后文档响应头仍拒绝外部连接，初始与推送状态保留 __proto__', (tester) async {
    final bridge = VelariaCardBridgeController(
      initialState: const {
        'assets': {'__proto__': 'map'},
      },
    );
    addTearDown(bridge.dispose);
    // 故意不提供 meta 策略。必须收到浏览器的策略违规事件，DNS 失败不算通过。
    final html =
        buildSandboxedCardHtml(
          theme: VelaTheme.stageLight,
          initialState: bridge.getState(),
          rawHtml: '''
<script>
const ownsMap = s => Object.prototype.hasOwnProperty.call(s.assets, '__proto__')
    && s.assets.__proto__ === 'map';
const initial = ownsMap(Velaria.getState());
const pushed = new Promise(resolve => Velaria.onStateChange(s => resolve(ownsMap(s))));
const violation = new Promise(resolve => document.addEventListener('securitypolicyviolation', e => {
  if (e.effectiveDirective === 'connect-src' && e.disposition === 'enforce') {
    resolve(e.originalPolicy.includes('frame-ancestors'));
  }
}));
const blocked = fetch('https://example.invalid/').then(() => false, () => true);
Promise.all([initial, pushed, violation, blocked]).then(values => Velaria.sendAction(values.join(' ')));
</script>''',
        ).replaceFirst(
          RegExp(r'<meta http-equiv="Content-Security-Policy"[^>]*>'),
          '',
        );
    expect(html, isNot(contains('Content-Security-Policy')));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VelariaDesktopWebView(
            config: VelariaSandboxedWebViewConfig(
              sandboxedHtml: html,
              cspHeader: buildVelariaCardCspHeader(includeFrameAncestors: true),
              bridge: bridge,
              theme: VelaTheme.stageLight,
              onBridgeMessage: bridge.handleBridgeMessage,
              isUrlAllowed: isVelariaAllowedCardUrl,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 100 && bridge.lastDispatchedAction == null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(bridge.lastDispatchedAction, 'true true true true');
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isLinux && !Platform.isWindows);

  testWidgets('卸载时取消未完成的贴图，迟到结果不影响新文档', (tester) async {
    final id = 'a' * 64;
    final pending = Completer<MicroImage?>();
    var reads = 0;
    final bridge = VelariaCardBridgeController(
      assetAccess: MicroAssetAccess(
        allowedAssetIds: () => {id},
        read: (_) {
          reads++;
          return pending.future;
        },
      ),
    );
    addTearDown(bridge.dispose);
    Widget host(String html) => MaterialApp(
      theme: buildVelaThemeData(VelaTheme.stageLight),
      home: Scaffold(
        body: MicroFrontendCardHost(
          htmlSource: html,
          bridge: bridge,
          platformWebViewBuilder: (_, config) =>
              VelariaDesktopWebView(config: config),
        ),
      ),
    );
    await tester.pumpWidget(
      host('''<script>new Image().src = Velaria.assetUrl('$id');</script>'''),
    );
    for (var i = 0; i < 100 && reads == 0; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(reads, 1);
    await tester.pumpWidget(
      host('''<script>Velaria.sendAction('已替换');</script>'''),
    );
    for (var i = 0; i < 100 && bridge.lastDispatchedAction == null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    pending.complete(null);
    await tester.pump(const Duration(milliseconds: 100));
    expect(bridge.lastDispatchedAction, '已替换');
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isLinux && !Platform.isWindows);

  testWidgets('桌面原生扩展抽屉加载 4 MiB 文档并保留 Canvas 与异步桥状态', (tester) async {
    const channel = MethodChannel('app.velaria/desktop_webview');
    final probe = await channel.invokeMapMethod<String, Object?>('isAvailable');
    expect(probe?['available'], isTrue, reason: probe?['reason'] as String?);
    expect(probe?['backend'], Platform.isLinux ? 'webkitgtk' : 'webview2');
    // Forward every call to the actual runner and check the native acknowledgement.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final mounts = <int>[];
    final unmounts = <int>[];
    messenger.setMockMessageHandler(channel.name, (data) async {
      final response = await messenger.delegate.send(channel.name, data);
      final call = channel.codec.decodeMethodCall(data!);
      if (call.method == 'mount' || call.method == 'unmount') {
        channel.codec.decodeEnvelope(response!);
        final ids = call.method == 'mount' ? mounts : unmounts;
        ids.add((call.arguments as Map)['instanceId'] as int);
      }
      return response;
    });
    addTearDown(() => messenger.setMockMessageHandler(channel.name, null));
    final gateway = DemoVelariaGateway();
    addTearDown(gateway.dispose);
    await gateway.setSafeMode(false);
    final shell = AppShellController(gateway: gateway);
    addTearDown(shell.dispose);
    final settings = SettingsController(gateway: gateway, shell: shell);
    addTearDown(settings.dispose);
    await settings.loadAll();

    final ext = ExtensionPackVm(
      id: 'canvas',
      pluginId: 'test.canvas',
      name: '画布',
      entryHtml:
          '''
<!--${'x' * (4 * 1024 * 1024)}-->
<canvas width="160" height="90"></canvas>
<script>
const ctx = document.querySelector('canvas').getContext('2d');
ctx.fillStyle = '#123456';
ctx.fillRect(0, 0, 160, 90);
let painted;
Velaria.onStateChange(async state => {
  if (state.pluginId !== 'test.canvas') return;
  if (!painted) {
    painted = Velaria.dispatch({type:'query',query:{type:'list_sessions'}}).then(sessions => {
      if (!Array.isArray(sessions)) return;
      ctx.fillStyle = '#abcdef';
      ctx.fillRect(0,0,1,1);
    });
  } else if (state.step === 'resume') {
    await painted;
    if (ctx.getImageData(0,0,1,1).data[0] === 171) Velaria.sendAction('画布已恢复 ' + innerWidth + ' ' + innerHeight);
  }
});
</script>''',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildVelaThemeData(VelaTheme.stageLight),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showExtensionSlotSheet(
                context: context,
                settingsController: settings,
                extensions: [ext],
              ),
              child: const Text('打开面板'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开面板'));
    await tester.pumpAndSettle();
    final finder = find.byType(MicroFrontendCardHost);
    final bridge =
        tester.widget<MicroFrontendCardHost>(finder).bridge
            as VelariaCardBridgeController;
    Future<void> waitFor(bool Function() ready) async {
      for (var i = 0; i < 150 && !ready(); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        ready(),
        isTrue,
        reason: find
            .byType(Text)
            .evaluate()
            .map((e) => (e.widget as Text).data)
            .join(' '),
      );
    }

    await waitFor(() => bridge.lastDispatchListenable.value?.result is List);
    final release = VelariaDesktopWebViewCoordinator.instance.suppress();
    bridge.updateState({'pluginId': ext.pluginId, 'step': 'resume'});
    await tester.pump(const Duration(milliseconds: 100));
    expect(bridge.actionReceipt.value, isNull);
    release();
    await waitFor(() => bridge.actionReceipt.value != null);
    expect(bridge.actionError, contains('未连接舞台'));
    expect(bridge.lastDispatchedAction, isNull);
    final result = bridge.actionReceipt.value!.text.split(' ');
    final size = tester.getSize(finder);
    expect(result.first, '画布已恢复');
    expect(int.parse(result[1]), closeTo(size.width, 1));
    expect(int.parse(result[2]), closeTo(size.height, 1));
    Navigator.of(tester.element(finder)).pop();
    await tester.pumpAndSettle();
    expect(finder, findsNothing);
    await waitFor(() => unmounts.isNotEmpty);
    expect(mounts, hasLength(1));
    expect(unmounts, mounts);
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isLinux && !Platform.isWindows);

  testWidgets('工作台实时加载未保存的 SQLite 贴图，弹窗隐藏后复用同一原生窗口', (tester) async {
    final dir = await Directory.systemTemp.createTemp('velaria-preview-');
    addTearDown(() => dir.delete(recursive: true));
    final gateway = await NativeVelariaGateway.open(
      databasePath: '${dir.path}/preview.sqlite',
      startBackgroundEventLoop: false,
    );
    await gateway.setSafeMode(false);
    addTearDown(gateway.dispose);
    final shell = AppShellController(gateway: gateway);
    addTearDown(shell.dispose);
    final library = LibraryController(gateway: gateway, shell: shell);
    addTearDown(library.dispose);
    const channel = MethodChannel('app.velaria/desktop_webview');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final visibility = <(int, bool)>[];
    // Flutter 动画结束时，最后一帧发出的原生通道回执可能还未到达。
    Future<void> waitForNative(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(done(), isTrue, reason: '原生窗口可见性记录 $visibility');
    }

    final mounts = <int>[];
    messenger.setMockMessageHandler(channel.name, (bytes) async {
      final response = await messenger.delegate.send(channel.name, bytes);
      final call = channel.codec.decodeMethodCall(bytes!);
      if (call.method == 'setBounds' || call.method == 'mount') {
        channel.codec.decodeEnvelope(response!);
        final args = call.arguments as Map;
        final id = args['instanceId'] as int;
        if (call.method == 'mount') mounts.add(id);
        visibility.add((id, args['visible'] as bool));
      }
      return response;
    });
    addTearDown(() => messenger.setMockMessageHandler(channel.name, null));
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [VelariaDesktopRouteObserver()],
        theme: buildVelaThemeData(VelaTheme.workshopLight),
        home: ScenarioWorkspacePage(
          library: library,
          initial: const Scenario(title: '预览', openings: ['靠岸']),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('node_3')));
    await tester.pumpAndSettle();
    final draft = tester
        .widget<ScenarioEditor>(find.byType(ScenarioEditor))
        .draft;
    final id = await upload(gateway, const Color(0xff123456));
    draft.addUiAsset(id);
    draft.renameUiAsset(0, 'map_bg');
    draft.edit('html', '<main>首版</main>');
    await tester.pumpAndSettle();
    final shortcut = find.byKey(const Key('draft_preview'));
    await tester.ensureVisible(shortcut);
    await tester.pumpAndSettle();
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    final host = find.byType(MicroFrontendCardHost);
    final bridge =
        tester.widget<MicroFrontendCardHost>(host).bridge
            as VelariaCardBridgeController;
    final rect = tester.getRect(host);
    expect(rect.width, greaterThan(360));
    expect(bridge.getState()['assets'], {'map_bg': id});
    expect(draft.dirty, isTrue);
    await waitForNative(() => mounts.isNotEmpty);
    expect(mounts, hasLength(1));
    draft.edit('html', '''
<canvas width="1" height="1"></canvas><script>
const image = new Image();
image.onload = () => {
  const ctx = document.querySelector('canvas').getContext('2d');
  ctx.drawImage(image,0,0);
  const pixel = Array.from(ctx.getImageData(0,0,1,1).data).join(',');
  window.addEventListener('velaria:action', ({detail}) => {
    if (detail.text === '检查' && !detail.ok && detail.error.includes('预览')) {
      Velaria.sendAction('网页收到拒绝回执 ' + pixel);
    }
  });
  if (Velaria.sendAction('检查') !== true) throw Error('unexpected return');
};
image.src = Velaria.assetUrl(Velaria.getState().assets.map_bg);
</script>''');
    for (
      var i = 0;
      i < 150 && bridge.actionReceipt.value?.text.startsWith('网页') != true;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(bridge.actionReceipt.value?.text, '网页收到拒绝回执 18,52,86,255');
    // 被拒动作绝不扣冷却，紧随其后的预览回执也由预览门控拦截而非误报冷却
    expect(bridge.actionError, contains('预览'));
    expect(bridge.actionHistory, isEmpty);
    expect(mounts, hasLength(2));
    await tester.ensureVisible(find.byKey(const Key('add_bar')));
    await tester.pumpAndSettle();
    expect(tester.getRect(host), rect);
    final context = tester.element(host);
    final modal = showVelaModal<void>(
      context: context,
      title: '遮挡检查',
      builder: (_) => const Text('已打开'),
    );
    await tester.pumpAndSettle();
    await waitForNative(() => visibility.last == (mounts.last, false));
    Navigator.of(context).pop();
    await tester.pumpAndSettle();
    await modal;
    await waitForNative(() => visibility.last == (mounts.last, true));
    expect(mounts, hasLength(2));
    expect(await gateway.listSessions(), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isLinux && !Platform.isWindows);

  testWidgets('SQLite 贴图可同源读回像素，其他库内图片被拒绝', (tester) async {
    final dir = await Directory.systemTemp.createTemp('velaria-canvas-');
    addTearDown(() => dir.delete(recursive: true));
    final gateway = await NativeVelariaGateway.open(
      databasePath: '${dir.path}/stage.sqlite',
      startBackgroundEventLoop: false,
    );
    addTearDown(gateway.dispose);
    final allowed = await upload(gateway, const Color(0xff123456));
    final foreign = await upload(gateway, const Color(0xffabcdef));
    String document(String setup, String deny) =>
        '''
<canvas width="1" height="1"></canvas>
<script>
async function load(id) {
  const image = new Image();
  return new Promise((resolve, reject) => {
    image.onload = () => resolve(image);
    image.onerror = () => reject(new Error('image failed: ' + image.src));
    image.src = Velaria.assetUrl(id);
  });
}
(async () => {
  $setup
  const canvas = document.querySelector('canvas');
  const ctx = canvas.getContext('2d');
  ctx.drawImage(image,0,0);
  const pixel = Array.from(ctx.getImageData(0,0,1,1).data).join(',');
  const png = canvas.toDataURL().startsWith('data:image/png;base64,');
  const denied = await load('$deny').then(() => false, () => true);
  Velaria.sendAction([image.src, pixel, png, denied].join(' '));
})().catch(e => Velaria.sendAction(String(e)));
</script>''';
    final html = await gateway.uploadAsset(
      utf8.encode(
        document(
          'const image = await load(Velaria.getState().assets.map_bg);',
          foreign,
        ),
      ),
      'text/html',
    );
    final shell = AppShellController(gateway: gateway);
    addTearDown(shell.dispose);
    final stage = StageSessionController(gateway: gateway, shell: shell);
    addTearDown(stage.dispose);
    await stage.startRehearsal(
      Scenario(
        title: '贴图',
        openings: const ['开幕'],
        uiBundleAssetId: html,
        uiAssets: [ScenarioUiAsset(name: 'map_bg', imageAssetId: allowed)],
      ),
    );
    final bridge = VelariaCardBridgeController(
      initialState: stage.cardBridge.getState(),
      assetAccess: stage.cardBridge.assetAccess,
    );
    addTearDown(bridge.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildVelaThemeData(VelaTheme.stageLight),
        home: Scaffold(
          body: MicroFrontendCardHost(
            htmlSource: stage.activeStage!.microFrontendHtml!,
            bridge: bridge,
            platformWebViewBuilder: (_, config) =>
                VelariaDesktopWebView(config: config),
          ),
        ),
      ),
    );
    for (var i = 0; i < 150 && bridge.lastDispatchedAction == null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final origin = Platform.isLinux
        ? 'velaria-app://local'
        : 'https://velaria.local';
    debugPrint(
      'SQLite canvas (URL RGBA PNG denied) ${bridge.lastDispatchedAction}',
    );
    expect(
      bridge.lastDispatchedAction,
      matches(
        RegExp('^${RegExp.escape(origin)}/asset/[0-9a-f]{32}/$allowed 18,52,86,255 true true\$'),
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await stage.finishRehearsal();
    expect(await gateway.readAssetBytes(allowed), isNotNull);

    // Reverse the permissions in a real plugin panel. The previous scenario's
    // image must fail here, even though the previous document just decoded it.
    await gateway.setSafeMode(false);
    final kv = await gateway.uploadAsset(
      utf8.encode(
        '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8">'
        '<rect width="8" height="8" style="fill:red"/></svg>',
      ),
      'image/svg+xml',
    );
    final uploadId = await upload(gateway, const Color(0xff440055));
    const plugin = 'test.assets';
    await gateway.client.putPluginKv(plugin, 'icon', {'imageAssetId': kv});
    final source = document('''
  const state = Velaria.getState();
  if (state.assetIds[0] !== state.assets[0]) throw new Error('wrong manifest');
  const image = await load(state.assetIds[0]);
  const icon = await Velaria.kv.get('icon');
  const svg = await load(icon.imageAssetId);
  const probe = document.createElement('canvas').getContext('2d');
  probe.drawImage(svg, 0, 0);
  if (!svg.naturalWidth || !svg.naturalHeight ||
      probe.getImageData(4, 4, 1, 1).data[3] === 0) throw new Error('empty SVG');
  const own = await Velaria.dispatch({type:'command', command:{
    type:'upload_asset',mimeType:'image/png',base64:'${base64Encode((await gateway.readAssetBytes(uploadId))!)}'
  }});
  await load(own.id);
''', allowed);
    await gateway.saveExtension(
      ExtensionPackVm(
        id: '',
        pluginId: plugin,
        name: '贴图面板',
        entryHtml: source,
        assetIds: [foreign],
      ),
    );
    final settings = SettingsController(gateway: gateway, shell: shell);
    addTearDown(settings.dispose);
    await settings.loadAll();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildVelaThemeData(VelaTheme.stageLight),
        home: const Scaffold(body: Text('插件')),
      ),
    );
    final context = tester.element(find.text('插件'));
    final closed = showExtensionSlotSheet(
      context: context,
      settingsController: settings,
      extensions: settings.extensions
          .where((e) => e.namespace == plugin)
          .toList(),
    );
    await tester.pumpAndSettle();
    final panel =
        tester
                .widget<MicroFrontendCardHost>(
                  find.byType(MicroFrontendCardHost),
                )
                .bridge
            as VelariaCardBridgeController;
    for (var i = 0; i < 150 && panel.actionReceipt.value == null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    debugPrint(
      'Plugin canvas (URL RGBA PNG denied) ${panel.actionReceipt.value?.text}',
    );
    expect(
      panel.actionReceipt.value?.text,
      matches(
        RegExp('^${RegExp.escape(origin)}/asset/[0-9a-f]{32}/$foreign 171,205,239,255 true true\$'),
      ),
    );
    Navigator.of(context).pop();
    await tester.pumpAndSettle();
    await closed;
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isLinux && !Platform.isWindows);

  testWidgets('真实 WebView 跑通剧本 B 层同源 fetch(dataAssets)、Velaria.data / state / commitState 与畸形拦截', (
    tester,
  ) async {
    final dir = await Directory.systemTemp.createTemp('velaria-phase2-wv-');
    addTearDown(() => dir.delete(recursive: true));
    final gateway = await NativeVelariaGateway.open(
      databasePath: '${dir.path}/phase2_wv.sqlite',
      startBackgroundEventLoop: true,
    );
    addTearDown(gateway.dispose);
    await gateway.setSafeMode(false);

    final dataId = await gateway.uploadAsset(
      Uint8List.fromList(utf8.encode('{"hero":{"title":"灯塔守望者","atk":15}}')),
      'application/json',
    );
    final htmlId = await gateway.uploadAsset(
      Uint8List.fromList(
        utf8.encode('''
<div id="out">boot</div>
<script>
(async () => {
  const noDispatch = typeof Velaria.dispatch === 'undefined' && typeof Velaria.requestUrl === 'undefined';
  const state0 = Velaria.getState();
  // 1. 直接验证同源 fetch(Velaria.assetUrl(state.dataAssets.codex)) 本身返回 200 JSON（不靠桥接回退遮盖）
  const assetUrl = Velaria.assetUrl(state0.dataAssets.codex);
  const fetchRes = await fetch(assetUrl);
  const directStatus = fetchRes.status;
  const directOk = fetchRes.ok === true;
  const directJson = await fetchRes.json();

  // 2. 验证 Velaria.data.list / get
  const names = Velaria.data.list();
  const table = await Velaria.data.get('codex');
  const missing = await Velaria.data.get('nope');

  // 3. 验证 JS 端严格拒绝 undefined / NaN / Infinity / 函数 / Symbol / 非普通对象 / 显式 null 畸形补丁
  async function expectReject(fn) {
    try {
      await fn();
      return false;
    } catch (_) {
      return true;
    }
  }
  const rejectUndef = await expectReject(() => Velaria.state.set('bad', undefined));
  const rejectNan = await expectReject(() => Velaria.state.set('bad', NaN));
  const rejectInf = await expectReject(() => Velaria.state.set('bad', Infinity));
  const rejectFn = await expectReject(() => Velaria.state.set('bad', () => 1));
  const rejectSym = await expectReject(() => Velaria.state.set('bad', Symbol('s')));
  const rejectDateNan = await expectReject(() => Velaria.state.set('bad', new Date(NaN)));
  const rejectMap = await expectReject(() => Velaria.state.set('bad', new Map([['hp', 5]])));
  const rejectSet = await expectReject(() => Velaria.state.set('bad', new Set([1, 2])));
  const rejectRegex = await expectReject(() => Velaria.state.set('bad', /abc/));
  const rejectKvMap = await expectReject(() => Velaria.commitState({ kvPatch: new Map([['hp', 5]]) }));
  const rejectNullClaims = await expectReject(() => Velaria.commitState({ patch: { claims: null }, kvPatch: { shouldNotWrite: 1 } }));
  const rejectTypoArr = await expectReject(() => Velaria.commitState({ kvPatch: [{ key: 'visited', val: 1 }] }));
  const allMalformedRejected = rejectUndef && rejectNan && rejectInf && rejectFn && rejectSym && rejectDateNan && rejectMap && rejectSet && rejectRegex && rejectKvMap && rejectNullClaims && rejectTypoArr;

  // 4. 正常 state.set / get / commitState 与连续快速零 Token 提交（不受 1.2s 冷却限制）
  await Velaria.state.set('visited', { room: 'dock', count: 1 });
  const got = await Velaria.state.get('visited');
  const committed = await Velaria.commitState({
    patch: {
      advanceMinutes: 5,
      claims: [{ subjectEntityId: '我', predicate: 'tracker:hp', value: '82' }]
    },
    kvPatch: { phase: 'done' }
  });
  await Velaria.commitState({ kvPatch: { burst: 1 } });
  await Velaria.commitState({ kvPatch: { burst: 2 } });
  await Velaria.commitState({ kvPatch: { burst: 3 } });
  const allKv = await Velaria.state.list();
  const latest = Velaria.getState();
  Velaria.sendAction([
    noDispatch,
    directStatus,
    directOk,
    directJson && directJson.hero && directJson.hero.title,
    names.join(','),
    table && table.hero && table.hero.title,
    missing === null,
    allMalformedRejected,
    got && got.room,
    committed && committed.ok === true,
    allKv && allKv.phase,
    allKv && allKv.burst,
    latest['生命'],
  ].join('|'));
})().catch(e => Velaria.sendAction('ERR:' + String(e)));
</script>'''),
      ),
      'text/html',
    );

    final scenario = await gateway.putScenario(
      Scenario(
        workId: 'wv_phase2',
        title: 'WebView 游戏卡实测',
        openings: const ['开场。'],
        trackers: const [
          sdk.TrackerDef(
            key: 'hp',
            label: '生命',
            kind: sdk.TrackerKind.bar,
            min: 0,
            max: 100,
            initialValue: 100,
          ),
        ],
        dataAssets: [ScenarioDataAsset(name: 'codex', dataAssetId: dataId)],
        uiBundleAssetId: htmlId,
      ),
    );

    final shell = AppShellController(gateway: gateway);
    final stage = StageSessionController(gateway: gateway, shell: shell);
    addTearDown(() {
      stage.dispose();
      shell.dispose();
    });
    final created = await gateway.createSession(scenarioId: scenario.id);
    await stage.openSession(created.session.id);

    final results = <String>[];
    final bridge = VelariaCardBridgeController(
      initialSessionId: stage.activeStage!.session.id,
      initialState: stage.cardBridge.getState(),
      assetAccess: stage.cardBridge.assetAccess,
      onSendAction: results.add,
      onScenarioListKv: stage.listActiveScenarioKv,
      onScenarioCommitState: ({patch, kvPatch = const []}) async {
        final res = await stage.commitScenarioState(
          patch: patch,
          kvPatch: kvPatch,
        );
        return res;
      },
    );
    // 同步 stage 的状态更新到测试 bridge，让 WebView 内 Velaria.getState() 拿到最新生命值
    void forwardState() => bridge.updateState(stage.cardBridge.getState());
    stage.cardBridge.stateListenable.addListener(forwardState);
    addTearDown(() {
      stage.cardBridge.stateListenable.removeListener(forwardState);
      bridge.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildVelaThemeData(VelaTheme.stageLight),
        home: Scaffold(
          body: MicroFrontendCardHost(
            htmlSource: stage.activeStage!.microFrontendHtml!,
            bridge: bridge,
            platformWebViewBuilder: (_, config) =>
                VelariaDesktopWebView(config: config),
          ),
        ),
      ),
    );
    for (var i = 0; i < 150 && results.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    debugPrint('Phase2 WebView bridge result: $results');
    expect(results, [
      'true|200|true|灯塔守望者|codex|灯塔守望者|true|true|dock|true|done|3|82',
    ]);
    expect(
      stage.activeStage!.trackers
          .firstWhere((t) => t.defId == 'hp')
          .numericValue,
      82,
    );
    final persistedKv = await gateway.listScenarioKv(created.session.id);
    final kvMap = {for (final e in persistedKv) e.key: e.value};
    expect(kvMap.containsKey('bad'), isFalse);
    expect(kvMap.containsKey('shouldNotWrite'), isFalse);
    expect(kvMap['phase'], 'done');
    expect(kvMap['burst'], 3);
    expect((kvMap['visited'] as Map)['room'], 'dock');
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isLinux && !Platform.isWindows);

  testWidgets('真实桌面 WebView 同源 fetch(Velaria.remoteAssetUrl) 返回 200+immutable 且拒绝非法路径与无图床/扩展', (
    tester,
  ) async {
    final webpBytes = Uint8List.fromList([
      0x52, 0x49, 0x46, 0x46, 0x10, 0x00, 0x00, 0x00,
      0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20,
    ]);
    final requests = <(String, String)>[];
    final results = <String>[];
    final bridge = VelariaCardBridgeController(
      initialSessionId: 'sess_remote_1',
      onSendAction: results.add,
    );
    addTearDown(bridge.dispose);

    const html = '''
<div id="out">remote</div>
<script>
(async () => {
  const url = Velaria.remoteAssetUrl('v1/portraits/test.webp');
  const res = await fetch(url);
  const status = res.status;
  const ok = res.ok === true;
  const cc = (res.headers.get('cache-control') || '').toLowerCase();
  const nosniff = (res.headers.get('x-content-type-options') || '').toLowerCase();
  const ctype = (res.headers.get('content-type') || '').toLowerCase();
  const buf = new Uint8Array(await res.arrayBuffer());
  const head = String.fromCharCode(buf[0], buf[1], buf[2], buf[3]) + '-' +
               String.fromCharCode(buf[8], buf[9], buf[10], buf[11]);

  // 端到端实测中文目录 + 中文文件名 + 空格路径（单次解码直达 reader）
  const cnUrl = Velaria.remoteAssetUrl('立绘/星穹 岚.webp');
  const cnRes = await fetch(cnUrl);
  const cnBuf = new Uint8Array(await cnRes.arrayBuffer());
  const cnHead = String.fromCharCode(cnBuf[0], cnBuf[1], cnBuf[2], cnBuf[3]) + '-' +
                 String.fromCharCode(cnBuf[8], cnBuf[9], cnBuf[10], cnBuf[11]);
  const cnOk = cnRes.status === 200 &&
    (cnRes.headers.get('content-type') || '').toLowerCase().startsWith('image/webp') &&
    (cnRes.headers.get('cache-control') || '').toLowerCase().includes('immutable') &&
    (cnRes.headers.get('x-content-type-options') || '').toLowerCase() === 'nosniff' &&
    cnBuf.length === buf.length &&
    cnHead === 'RIFF-WEBP';

  // 验证非法路径与超 256 码点中文路径全部被 JS 侧安全拦截返回 null
  const badInputs = [
    '',
    '   ',
    '/v1/portraits/test.webp',
    'https://cdn.example.com/v1/portraits/test.webp',
    'http://cdn.example.com/v1/portraits/test.webp',
    'v1/../secret.webp',
    'v1/./test.webp',
    'v1//test.webp',
    'v1\\\\portraits\\\\test.webp',
    'v1/portraits/test.webp?x=1',
    'v1/portraits/test.webp#h',
    'v1/portraits/bad\\nname.webp',
    '立'.repeat(257),
  ];
  const allBadBlocked = badInputs.every(p => Velaria.remoteAssetUrl(p) === null);

  // 验证外链仍被零外链 CSP 严格拦截
  const cspBlocked = await fetch('https://cdn.example.com/v1/portraits/test.webp')
    .then(() => false, () => true);

  Velaria.sendAction([
    url,
    cnUrl,
    status,
    ok,
    cc.includes('immutable'),
    nosniff === 'nosniff',
    ctype.startsWith('image/webp'),
    buf.length,
    head,
    cnOk,
    allBadBlocked,
    cspBlocked,
  ].join('|'));
})().catch(e => Velaria.sendAction('ERR:' + String(e)));
</script>''';

    await tester.pumpWidget(
      MaterialApp(
        theme: buildVelaThemeData(VelaTheme.stageLight),
        home: Scaffold(
          body: MicroFrontendCardHost(
            htmlSource: html,
            bridge: bridge,
            hasRemoteMediaOrigins: true,
            remoteMediaReader: (sid, rel) async {
              requests.add((sid, rel));
              if (sid == 'sess_remote_1' &&
                  (rel == 'v1/portraits/test.webp' || rel == '立绘/星穹 岚.webp')) {
                return (mimeType: 'image/webp', bytes: webpBytes);
              }
              return null;
            },
            platformWebViewBuilder: (_, config) =>
                VelariaDesktopWebView(config: config),
          ),
        ),
      ),
    );
    for (var i = 0; i < 150 && results.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    debugPrint('Remote media WebView result: $results');
    expect(results, hasLength(1));
    final parts = results.single.split('|');
    final origin = Platform.isLinux
        ? 'velaria-app://local'
        : 'https://velaria.local';
    expect(
      parts[0],
      matches(
        RegExp(
          '^${RegExp.escape(origin)}/remote/[0-9a-f]{32}/v1/portraits/test\\.webp\$',
        ),
      ),
    );
    expect(
      parts[1],
      matches(
        RegExp(
          '^${RegExp.escape(origin)}/remote/[0-9a-f]{32}/%E7%AB%8B%E7%BB%98/%E6%98%9F%E7%A9%B9%20%E5%B2%9A\\.webp\$',
        ),
      ),
    );
    expect(
      parts.sublist(2),
      [
        '200',
        'true',
        'true',
        'true',
        'true',
        '${webpBytes.length}',
        'RIFF-WEBP',
        'true',
        'true',
        'true',
      ],
    );
    expect(requests, [
      ('sess_remote_1', 'v1/portraits/test.webp'),
      ('sess_remote_1', '立绘/星穹 岚.webp'),
    ]);

    // 无 mediaOrigins 时 Velaria.remoteAssetUrl 返回 null
    results.clear();
    final offlineBridge = VelariaCardBridgeController(
      initialSessionId: 'sess_offline',
      onSendAction: results.add,
    );
    addTearDown(offlineBridge.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildVelaThemeData(VelaTheme.stageLight),
        home: Scaffold(
          body: MicroFrontendCardHost(
            htmlSource: '''
<script>
Velaria.sendAction(String(Velaria.remoteAssetUrl('v1/portraits/test.webp')));
</script>''',
            bridge: offlineBridge,
            hasRemoteMediaOrigins: false,
            platformWebViewBuilder: (_, config) =>
                VelariaDesktopWebView(config: config),
          ),
        ),
      ),
    );
    for (var i = 0; i < 150 && results.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(results, ['null']);

    // 扩展插件模式完全不暴露 remoteAssetUrl
    results.clear();
    final extBridge = VelariaCardBridgeController(
      initialSessionId: 'sess_ext',
      onSendAction: results.add,
    );
    addTearDown(extBridge.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildVelaThemeData(VelaTheme.stageLight),
        home: Scaffold(
          body: MicroFrontendCardHost(
            htmlSource: '''
<script>
Velaria.sendAction(typeof Velaria.remoteAssetUrl);
</script>''',
            bridge: extBridge,
            enableDispatchApi: true,
            hasRemoteMediaOrigins: true,
            platformWebViewBuilder: (_, config) =>
                VelariaDesktopWebView(config: config),
          ),
        ),
      ),
    );
    for (var i = 0; i < 150 && results.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(results, ['undefined']);
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !Platform.isLinux && !Platform.isWindows);
}
