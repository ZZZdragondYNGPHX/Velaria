import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/widgets/engines/micro_assets.dart';
import 'package:velaria/widgets/engines/micro_frontend_bridge.dart';

import 'test_helpers.dart';

void main() {
  group('B 层沙箱微前端 CSP 安全头与 HTML 沙箱注入', () {
    test('强注入严格 CSP 策略，剥离作者伪造 CSP/refresh/base，并注入 window.Velaria 垫片与主题 CSS 变量', () {
      const hostileHtml = '''
<!DOCTYPE html>
<html>
<head>
  <meta http-equiv="Content-Security-Policy" content="default-src * 'unsafe-eval'">
  <meta http-equiv="refresh" content="0;url=https://evil.example">
  <base href="https://evil.example/">
  <title>剧本状态盘</title>
</head>
<body><div id="root"></div></body>
</html>
''';

      final html = buildSandboxedCardHtml(
        rawHtml: hostileHtml,
        theme: VelaTheme.stageLight,
        initialState: const <String, Object?>{
          'hp': 88,
          'note': '</script><script>alert(1)</script>',
        },
      );

      // 1. 权威 CSP 必须强注入且作者伪造标签已被剥离
      expect(html, contains(kVelariaCardCspBase));
      expect(html, contains("connect-src 'self' data: blob:"));
      expect(html, contains("object-src 'none'"));
      expect(html, contains("base-uri 'none'"));
      expect(html, isNot(contains("'unsafe-eval'")));
      expect(html, isNot(contains('http-equiv="refresh"')));
      expect(html, isNot(contains('<base ')));

      // 2. 状态 JSON 内的 </script> 必须被安全转义，杜绝脚本标签逃逸
      expect(html, isNot(contains('</script><script>alert(1)</script>')));
      expect(html, contains(r'\u003c/script\u003e'));

      // 3. 主题 CSS 变量完整注入
      expect(html, contains('--vela-bg: #f5f1e9;'));
      expect(html, contains('--vela-paper: #fcfbf7;'));
      expect(html, contains('--vela-ink: #211d19;'));
      expect(html, contains('--vela-accent: #c85228;'));
      expect(html, contains('--vela-gold: #a6752d;'));

      // 4. window.Velaria 垫片与外链跳转拦截
      expect(html, contains("Object.defineProperty(window, 'Velaria'"));
      expect(html, contains('getState:'));
      expect(html, contains('onStateChange:'));
      expect(html, contains('sendAction:'));
      expect(html, contains('assetUrl:'));
      expect(html, contains('get theme()'));
      expect(html, contains('window.open = function() { return null; }'));
    });

    test('畸形 HTML（在 <head> 之前偷放 <script>）仍由权威 CSP 领衔包裹', () {
      const malformed = '<script>fetch("https://evil.test")</script><head></head><div>ok</div>';
      final html = buildSandboxedCardHtml(
        rawHtml: malformed,
        theme: VelaTheme.stageDark,
      );

      final cspPos = html.indexOf('http-equiv="Content-Security-Policy"');
      final authorScriptPos = html.indexOf('fetch("https://evil.test")');
      expect(cspPos, greaterThan(0));
      expect(authorScriptPos, greaterThan(cspPos));
    });

    test('URL 白名单与资产 ID 净化彻底阻断外网、本地文件与路径穿越', () {
      expect(isVelariaAllowedCardUrl(Uri.parse('about:blank')), isTrue);
      expect(isVelariaAllowedCardUrl(Uri.parse('data:image/png;base64,AA==')), isTrue);
      expect(isVelariaAllowedCardUrl(Uri.parse('blob:null/123')), isTrue);
      expect(isVelariaAllowedCardUrl(Uri.parse('velaria-asset://asset/sha256_abc.png')), isTrue);

      // 严禁外网、file://、javascript:、路径穿越与异常 host
      expect(isVelariaAllowedCardUrl(Uri.parse('https://example.com/a.js')), isFalse);
      expect(isVelariaAllowedCardUrl(Uri.parse('http://127.0.0.1:8080/api')), isFalse);
      expect(isVelariaAllowedCardUrl(Uri.parse('file:///etc/passwd')), isFalse);
      expect(isVelariaAllowedCardUrl(Uri.parse('javascript:alert(1)')), isFalse);
      expect(isVelariaAllowedCardUrl(Uri.parse('velaria-asset://other/a.png')), isFalse);
      expect(isVelariaAllowedCardUrl(Uri.parse('velaria-asset://asset/..%2Fsecret')), isFalse);

      expect(resolveVelariaAssetUrl('bg_harbor-01.webp'), 'velaria-asset://asset/bg_harbor-01.webp');
      expect(resolveVelariaAssetUrl('../etc/passwd'), isEmpty);
      expect(resolveVelariaAssetUrl('https://evil.com/x.png'), isEmpty);
    });
  });

  group('VelariaCardBridgeController 桥接与 MicroFrontendCardHost', () {
    test('getState / onStateChange / sendAction / assetUrl / handleBridgeMessage 全链路生效', () {
      final sentActions = <String>[];
      final observedStates = <Map<String, Object?>>[];

      final bridge = VelariaCardBridgeController(
        initialState: const <String, Object?>{'gold': 10},
        onSendAction: sentActions.add,
      );
      addTearDown(bridge.dispose);

      expect(bridge.getState(), <String, Object?>{'gold': 10});

      final unsubscribe = bridge.onStateChange(observedStates.add);
      bridge.updateState(const <String, Object?>{'gold': 25, 'location': '灯塔'});
      expect(observedStates, hasLength(1));
      expect(observedStates.first['gold'], 25);

      unsubscribe();
      bridge.updateState(const <String, Object?>{'gold': 30});
      expect(observedStates, hasLength(1));

      // WebView 消息通道仅接受合法 sendAction
      expect(
        bridge.handleBridgeMessage('{"type":"sendAction","text":"  打开机关箱  "}'),
        isTrue,
      );
      expect(sentActions, <String>['打开机关箱']);
      expect(bridge.lastDispatchedAction, '打开机关箱');

      expect(bridge.handleBridgeMessage('{"type":"eval","code":"1+1"}'), isFalse);
      expect(bridge.handleBridgeMessage('not-json'), isFalse);
      expect(bridge.assetUrl('icon_sword.png'), 'velaria-asset://asset/icon_sword.png');
      expect(bridge.assetUrl('../../secret'), isEmpty);

      final pushJs = bridge.buildStatePushScript();
      expect(pushJs, contains('__velariaDispatchState'));
      expect(pushJs, contains(r'\"gold\":30'));

      final themeVars = bridge.themeCssVars(VelaTheme.stageDark);
      expect(themeVars['--vela-bg'], '#141316');
      expect(themeVars['--vela-gold'], '#dda958');
    });

    test('动作事件区分已受理、宿主冷却和页面冷却，重置会话清空回执', () async {
      final actions = <String>[];
      final bridge = VelariaCardBridgeController(
        elapsed: () => Duration.zero,
        onSendAction: actions.add,
      );
      addTearDown(bridge.dispose);
      const first = '{"type":"sendAction","text":"  开门  "}';
      final receipt = await bridge.handleAsyncBridgeMessage(first);
      expect(receipt, contains('velaria:action'));
      expect(receipt, contains('"ok":true'));
      expect(bridge.actionReceipt.value?.text, '开门');
      for (final type in ['sendAction', 'actionCooldown']) {
        final js = await bridge.handleAsyncBridgeMessage(
          '{"type":"$type","text":"关门"}',
        );
        expect(js, contains('"ok":false'));
        expect(js, contains('冷却'));
        expect(bridge.actionReceipt.value?.text, '关门');
      }
      expect(actions, ['开门']);
      expect(bridge.actionSeqListenable.value, 1);
      expect(bridge.lastDispatchedAction, '开门');
      bridge.resetForSession(sessionId: 'other');
      expect(bridge.actionReceipt.value, isNull);
    });

    testWidgets('无平台 WebView 时呈现结构化安全预览、响应实时状态更新与行动回放', (
      tester,
    ) async {
      final actions = <String>[];
      final bridge = VelariaCardBridgeController(
        initialState: const <String, Object?>{'san': 72, 'scene': '雾港'},
        onSendAction: actions.add,
      );
      addTearDown(bridge.dispose);

      await tester.pumpWidget(
        wrapVelaTestApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: MicroFrontendCardHost(
                title: '调查员状态面板',
                htmlSource: '<div>自定义面板</div>',
                bridge: bridge,
                previewActions: const <String>['检查提灯', '查阅线索'],
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('vela_micro_frontend_preview')), findsOneWidget);
      expect(find.text('调查员状态面板'), findsOneWidget);
      expect(find.text(VelaL10n.game.sandboxIsolated), findsOneWidget);
      expect(find.text('当前剧本包含自定义互动面板，已同步最新局内状态。'), findsOneWidget);
      expect(find.text('san: 72'), findsOneWidget);
      expect(find.textContaining('--vela-gold'), findsNothing);

      // 状态实时更新立即反映在预览面板
      bridge.updateState(const <String, Object?>{'san': 65, 'scene': '灯塔顶层'});
      await tester.pump();
      expect(find.text('san: 65'), findsOneWidget);
      expect(find.text('scene: 灯塔顶层'), findsOneWidget);

      // 点击行动回放按钮触发 bridge.sendAction 并显示回显
      await tester.tap(find.byKey(const Key('vela_micro_action_检查提灯')));
      await tester.pump();
      expect(actions, <String>['检查提灯']);
      expect(find.byKey(const Key('vela_micro_last_action')), findsOneWidget);
      expect(find.textContaining('检查提灯'), findsWidgets);

      // 开发者扩展槽（enableDispatchApi: true）保留主题 CSS 变量色票预览
      await tester.pumpWidget(
        wrapVelaTestApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: MicroFrontendCardHost(
                title: '扩展开发者面板',
                htmlSource: '<div>扩展面板</div>',
                bridge: bridge,
                enableDispatchApi: true,
              ),
            ),
          ),
        ),
      );
      expect(find.text('--vela-gold: #a6752d'), findsOneWidget);
    });

    testWidgets('提供 platformWebViewBuilder 时零摩擦传递沙箱配置包并双向透传桥接消息', (
      tester,
    ) async {
      final actions = <String>[];
      final bridge = VelariaCardBridgeController(
        initialState: const <String, Object?>{'hp': 100},
        onSendAction: actions.add,
      );
      addTearDown(bridge.dispose);

      VelariaSandboxedWebViewConfig? capturedConfig;

      await tester.pumpWidget(
        wrapVelaTestApp(
          theme: VelaTheme.stageDark,
          Scaffold(
            body: MicroFrontendCardHost(
              htmlSource: '<div id="hud">ready</div>',
              bridge: bridge,
              height: 220,
              platformWebViewBuilder: (context, config) {
                capturedConfig = config;
                return Center(
                  child: TextButton(
                    key: const Key('mock_webview_trigger'),
                    onPressed: () => config.onBridgeMessage(
                      '{"type":"sendAction","text":"施放照明术"}',
                    ),
                    child: const Text('Mock WebView'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('vela_micro_frontend_webview_slot')), findsOneWidget);
      expect(capturedConfig, isNotNull);
      expect(capturedConfig!.cspHeader, contains(kVelariaCardCspBase));
      expect(capturedConfig!.cspHeader, contains("frame-ancestors 'none'"));
      expect(capturedConfig!.sandboxedHtml, contains('--vela-bg: #141316;'));
      expect(capturedConfig!.isUrlAllowed(Uri.parse('https://evil.test')), isFalse);
      expect(capturedConfig!.isUrlAllowed(Uri.parse('velaria-asset://asset/a1')), isTrue);

      await tester.tap(find.byKey(const Key('mock_webview_trigger')));
      await tester.pump();
      expect(actions, <String>['施放照明术']);
    });

    test('Velaria.remoteAssetUrl 仅在剧本模式注入，无图床为空，扩展模式完全隐藏，长度对齐 256 码点', () {
      final withRemote = buildSandboxedCardHtml(
        rawHtml: '<div>card</div>',
        theme: VelaTheme.stageLight,
        remoteBaseUrl: 'velaria-app://local/remote/abc123/',
        enableDispatchApi: false,
      );
      expect(withRemote, contains('remoteAssetUrl: function(relPath)'));
      expect(withRemote, contains('Array.from(trimmed).length > 256'));
      expect(
        withRemote,
        contains('var _remoteBaseUrl = "velaria-app://local/remote/abc123";'),
      );
      expect(withRemote, contains('if (joined.length > 2304) return null;'));
      expect(withRemote, contains("img-src 'self' data: blob:;"));

      final withoutRemote = buildSandboxedCardHtml(
        rawHtml: '<div>card</div>',
        theme: VelaTheme.stageLight,
        remoteBaseUrl: null,
        enableDispatchApi: false,
      );
      expect(withoutRemote, contains('remoteAssetUrl: function(relPath)'));
      expect(withoutRemote, contains('var _remoteBaseUrl = "";'));

      final extensionHtml = buildSandboxedCardHtml(
        rawHtml: '<div>ext</div>',
        theme: VelaTheme.stageLight,
        remoteBaseUrl: 'velaria-app://local/remote/abc123',
        enableDispatchApi: true,
      );
      expect(extensionHtml, isNot(contains('remoteAssetUrl')));
      expect(extensionHtml, isNot(contains('_remoteBaseUrl')));
    });

    test('VelariaSandboxedWebViewConfig 单一派生远程媒体能力判断', () {
      Future<MicroImage?> reader(String _, String _) async => null;
      final bridge = VelariaCardBridgeController(
        initialSessionId: 's1',
        remoteMediaReader: reader,
        checkRemoteMediaOrigins: () => true,
      );
      addTearDown(bridge.dispose);

      VelariaSandboxedWebViewConfig makeConfig({
        bool hasOrigins = true,
        bool safeMode = false,
        bool dispatch = false,
      }) => VelariaSandboxedWebViewConfig(
        cspHeader: buildVelariaCardCspHeader(),
        bridge: bridge,
        theme: VelaTheme.stageLight,
        onBridgeMessage: bridge.handleBridgeMessage,
        isUrlAllowed: isVelariaAllowedCardUrl,
        hasRemoteMediaOrigins: hasOrigins,
        safeMode: safeMode,
        enableDispatchApi: dispatch,
      );

      expect(makeConfig().remoteMediaEnabled, isTrue);
      expect(makeConfig().effectiveRemoteMediaReader, same(reader));
      expect(makeConfig(safeMode: true).remoteMediaEnabled, isFalse);
      expect(makeConfig(safeMode: true).effectiveRemoteMediaReader, isNull);
      expect(makeConfig(hasOrigins: false).remoteMediaEnabled, isFalse);
      expect(makeConfig(dispatch: true).remoteMediaEnabled, isFalse);
    });
  });
}
