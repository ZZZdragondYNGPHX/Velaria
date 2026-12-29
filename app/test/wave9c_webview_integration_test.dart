import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';
import 'package:velaria/widgets/extension_slot_sheet.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'design/test_helpers.dart';

class _FakeWebViewPlatform extends WebViewPlatform {
  final List<_FakePlatformWebViewController> controllers =
      <_FakePlatformWebViewController>[];
  final List<_FakePlatformWebViewWidget> widgets =
      <_FakePlatformWebViewWidget>[];

  Object nextScrollHeightResult = 360;

  void reset() {
    controllers.clear();
    widgets.clear();
    nextScrollHeightResult = 360;
  }

  _FakePlatformWebViewController get latestController => controllers.last;
  _FakePlatformWebViewWidget get latestWidget => widgets.last;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final c = _FakePlatformWebViewController(params, this);
    controllers.add(c);
    return c;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) {
    return _FakePlatformNavigationDelegate(params);
  }

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) {
    final w = _FakePlatformWebViewWidget(params);
    widgets.add(w);
    return w;
  }
}

class _FakePlatformNavigationDelegate extends PlatformNavigationDelegate {
  _FakePlatformNavigationDelegate(super.params) : super.implementation();

  NavigationRequestCallback? onNavigationRequest;
  PageEventCallback? onPageFinished;

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async {
    this.onNavigationRequest = onNavigationRequest;
  }

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async {
    this.onPageFinished = onPageFinished;
  }

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {}

  @override
  Future<void> setOnProgress(ProgressCallback onProgress) async {}

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async {}

  @override
  Future<void> setOnUrlChange(UrlChangeCallback onUrlChange) async {}

  @override
  Future<void> setOnHttpError(
    HttpResponseErrorCallback onHttpError,
  ) async {}

  @override
  Future<void> setOnHttpAuthRequest(
    HttpAuthRequestCallback onHttpAuthRequest,
  ) async {}

  @override
  Future<void> setOnSSlAuthError(
    SslAuthErrorCallback onSslAuthError,
  ) async {}
}

class _FakePlatformWebViewController extends PlatformWebViewController {
  _FakePlatformWebViewController(super.params, this.platform)
    : super.implementation();

  final _FakeWebViewPlatform platform;
  JavaScriptMode? jsMode;
  final List<String> callLog = <String>[];
  final List<Color> backgroundColors = <Color>[];
  final List<String> loadedHtmls = <String>[];
  final List<String> evaluatedScripts = <String>[];
  final Map<String, void Function(JavaScriptMessage)> channels =
      <String, void Function(JavaScriptMessage)>{};
  _FakePlatformNavigationDelegate? navigationDelegate;
  final List<_FakePlatformNavigationDelegate> navigationDelegates =
      <_FakePlatformNavigationDelegate>[];
  bool throwOnLoadHtml = false;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {
    callLog.add('setJavaScriptMode');
    jsMode = javaScriptMode;
  }

  @override
  Future<void> setBackgroundColor(Color color) async {
    callLog.add('setBackgroundColor');
    backgroundColors.add(color);
  }

  @override
  Future<void> addJavaScriptChannel(
    JavaScriptChannelParams javaScriptChannelParams,
  ) async {
    callLog.add('addJavaScriptChannel');
    channels[javaScriptChannelParams.name] =
        javaScriptChannelParams.onMessageReceived;
  }

  @override
  Future<void> removeJavaScriptChannel(String name) async {
    channels.remove(name);
  }

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {
    callLog.add('setNavigationDelegate');
    final delegate = handler as _FakePlatformNavigationDelegate;
    navigationDelegate = delegate;
    navigationDelegates.add(delegate);
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    callLog.add('loadHtmlString');
    if (throwOnLoadHtml) {
      throw StateError('webview load failed');
    }
    loadedHtmls.add(html);
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    evaluatedScripts.add(javaScript);
  }

  @override
  Future<Object> runJavaScriptReturningResult(String javaScript) async {
    callLog.add('measure');
    return platform.nextScrollHeightResult;
  }

  void simulatePageFinished([String url = 'about:blank']) {
    navigationDelegate?.onPageFinished?.call(url);
  }

  void simulateHostMessage(String rawJson) {
    final handler = channels['VelariaHost'];
    if (handler == null) {
      throw StateError('VelariaHost channel not registered');
    }
    handler(JavaScriptMessage(message: rawJson));
  }
}

class _FakePlatformWebViewWidget extends PlatformWebViewWidget {
  _FakePlatformWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) {
    return const SizedBox.expand(
      key: Key('fake_native_webview_surface'),
    );
  }
}

void main() {
  group('Wave 9C · 主题 CSS 变量别名与结构化 microFrontendState', () {
    test('buildVelariaThemeCssVars 包含 --vela-surface 与 --vela-muted 并在浅/暗主题下正确分化', () {
      final lightVars = buildVelariaThemeCssVars(VelaTheme.stageLight);
      final darkVars = buildVelariaThemeCssVars(VelaTheme.stageDark);

      expect(lightVars['--vela-surface'], isNotNull);
      expect(lightVars['--vela-muted'], isNotNull);
      expect(lightVars['--vela-surface'], lightVars['--vela-bg']);
      expect(lightVars['--vela-muted'], lightVars['--vela-ink-soft']);

      expect(darkVars['--vela-surface'], isNotNull);
      expect(darkVars['--vela-muted'], isNotNull);
      expect(darkVars['--vela-surface'], darkVars['--vela-bg']);
      expect(darkVars['--vela-muted'], darkVars['--vela-ink-soft']);

      expect(lightVars['--vela-surface'], isNot(darkVars['--vela-surface']));
      expect(lightVars['--vela-muted'], isNot(darkVars['--vela-muted']));

      final html = buildSandboxedCardHtml(
        rawHtml: '<div>Rebirth High Terminal</div>',
        theme: VelaTheme.stageDark,
      );
      expect(html, contains('--vela-surface: #141316;'));
      expect(html, contains('--vela-muted:'));
    });

    testWidgets('结构化 microFrontendState 携带真实轨道 key/entities/threads，且降级预览过滤 List/Map 字段', (
      tester,
    ) async {
      final gateway = DemoVelariaGateway();
      addTearDown(gateway.dispose);

      // 1. 保存《重生高中》风格角色（真实轨道 key：cash / brain_load / ai_model / focus）
      final rebirthChar = await gateway.saveCharacter(
        const CharacterVm(
          id: 'char_rebirth_high',
          name: '林知夏',
          subtitle: '重生高中 · 终端领航员',
          group: '重生高中',
          profileMarkdown: '# 林知夏\n高二三班同桌。',
          openings: <String>['早读铃声刚响，黑板右上角写着距高考 312 天。'],
          appearance: '校服外套微卷袖口',
          outfits: <String, String>{'晨间': '蓝白校服'},
          voiceName: '清亮少女音',
          trackers: <TrackerDefVm>[
            TrackerDefVm(
              id: 'cash',
              label: '手头资金',
              kind: TrackerKind.numeric,
              min: 0,
              max: 9999,
              initialNumeric: 520,
              unit: '元',
            ),
            TrackerDefVm(
              id: 'brain_load',
              label: '脑力负荷',
              kind: TrackerKind.numeric,
              min: 0,
              max: 100,
              initialNumeric: 28,
              unit: '%',
            ),
            TrackerDefVm(
              id: 'ai_model',
              label: '当前模型',
              kind: TrackerKind.text,
              initialText: 'Qwen-7B 本地蒸馏',
            ),
          ],
          uiBundleHtml: '<div id="terminal">重生高中 11KB 终端</div>',
          uiBundleTitle: '重生高中 · 终端面板',
        ),
      );

      final stage = await gateway.startSession(characterId: rebirthChar.id);
      final state = stage.microFrontendState;

      expect(state['time'], stage.session.clockLabel);
      expect(state['时钟'], stage.session.clockLabel);
      expect(state['层数'], 1);
      expect(state['手头资金'], 520);
      expect(state['脑力负荷'], 28);

      final trackers = state['trackers'] as List<Object?>;
      expect(trackers, hasLength(3));
      final trackerByKey = <String, Map<String, Object?>>{
        for (final item in trackers.cast<Map<String, Object?>>())
          item['key'] as String: item,
      };
      expect(trackerByKey.keys, containsAll(<String>['cash', 'brain_load', 'ai_model']));
      expect(trackerByKey['cash']!['value'], 520);
      expect(trackerByKey['cash']!['unit'], '元');
      expect(trackerByKey['brain_load']!['max'], 100.0);
      expect(trackerByKey['ai_model']!['value'], 'Qwen-7B 本地蒸馏');

      final entities = state['entities'] as List<Object?>;
      expect(entities, isNotEmpty);
      expect((entities.first as Map<String, Object?>)['name'], '林知夏');
      expect((entities.first as Map<String, Object?>)['present'], isTrue);

      // 也验证内置雾港会话同时含 threads 结构化字段
      final wugang = await gateway.loadSession('sess_wugang_1');
      final wugangThreads = wugang.microFrontendState['threads'] as List<Object?>;
      expect(wugangThreads, isNotEmpty);
      final firstThread = wugangThreads.first as Map<String, Object?>;
      expect(firstThread['id'], isNotEmpty);
      expect(firstThread['title'], isNotEmpty);
      expect(firstThread['status'], 'open');

      // 2. 降级预览态（无 WebView）：过滤 List / Map 字段，只显示清晰标量键值
      final bridge = VelariaCardBridgeController(
        initialState: <String, Object?>{
          ...state,
          'nestedMeta': <String, Object?>{'internal': true},
        },
      );
      addTearDown(bridge.dispose);

      await tester.pumpWidget(
        wrapVelaTestApp(
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: MicroFrontendCardHost(
                title: '重生高中 · 终端面板',
                htmlSource: rebirthChar.uiBundleHtml!,
                bridge: bridge,
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('vela_micro_frontend_preview')), findsOneWidget);
      expect(find.text('手头资金: 520'), findsOneWidget);
      expect(find.text('脑力负荷: 28'), findsOneWidget);
      expect(find.textContaining('trackers:'), findsNothing);
      expect(find.textContaining('entities:'), findsNothing);
      expect(find.textContaining('threads:'), findsNothing);
      expect(find.textContaining('nestedMeta:'), findsNothing);
    });
  });

  group('Wave 9C · 平台安全探针与原生 WebView 沙箱桥接全链路', () {
    test('桌面宿主独立探测，移动端未注册时返回 null', () {
      expect(WebViewPlatform.instance, isNull);
      expect(resolveVelariaPlatformWebViewBuilder(), isVelariaDesktopWebViewPlatform ? isNotNull : isNull);

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        expect(resolveVelariaPlatformWebViewBuilder(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('注入假 WebViewPlatform：Android/iOS 返回真构建器，Linux/Windows 走桌面宿主；完整贯通导航拦截、主题无刷同步、高度自适应与手势协同', (
      tester,
    ) async {
      final fakePlatform = _FakeWebViewPlatform();
      WebViewPlatform.instance = fakePlatform;

      // 桌面端独立于移动端 WebViewPlatform
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      expect(resolveVelariaPlatformWebViewBuilder(), isNotNull);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(resolveVelariaPlatformWebViewBuilder(), isNotNull);

      // Android / iOS 返回真实构建器
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final builder = resolveVelariaPlatformWebViewBuilder();
        expect(builder, isNotNull);

        final sentActions = <String>[];
        final bridge = VelariaCardBridgeController(
          initialState: const <String, Object?>{'cash': 520},
          onSendAction: sentActions.add,
        );
        addTearDown(bridge.dispose);

        Widget buildHost({
          required VelaTheme theme,
          required String html,
        }) {
          return wrapVelaTestApp(
            theme: theme,
            Scaffold(
              body: SingleChildScrollView(
                child: MicroFrontendCardHost(
                  title: '重生高中终端',
                  htmlSource: html,
                  bridge: bridge,
                  platformWebViewBuilder: builder,
                ),
              ),
            ),
          );
        }

        fakePlatform.nextScrollHeightResult = 360;
        await tester.pumpWidget(
          buildHost(
            theme: VelaTheme.stageLight,
            html: '<div id="app">Card A</div>',
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const Key('vela_micro_frontend_webview_slot')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('fake_native_webview_surface')),
          findsOneWidget,
        );

        final ctrl = fakePlatform.latestController;
        expect(ctrl.jsMode, JavaScriptMode.unrestricted);
        expect(ctrl.backgroundColors.last, VelaTheme.stageLight.canvas);
        expect(ctrl.loadedHtmls, hasLength(1));
        expect(ctrl.loadedHtmls.first, contains('window.VelariaHost'));

        // 导航白名单拦截：放行 about:blank 与 velaria-asset，拦死外网与本地文件
        final nav = ctrl.navigationDelegate!.onNavigationRequest!;
        expect(
          await nav(
            const NavigationRequest(url: 'about:blank', isMainFrame: true),
          ),
          NavigationDecision.navigate,
        );
        expect(
          await nav(
            const NavigationRequest(
              url: 'velaria-asset://asset/bg_01.png',
              isMainFrame: false,
            ),
          ),
          NavigationDecision.navigate,
        );
        expect(
          await nav(
            const NavigationRequest(
              url: 'https://evil.example/steal',
              isMainFrame: true,
            ),
          ),
          NavigationDecision.prevent,
        );
        expect(
          await nav(
            const NavigationRequest(
              url: 'file:///etc/passwd',
              isMainFrame: true,
            ),
          ),
          NavigationDecision.prevent,
        );

        // 页面加载完成：推送初始态、测量高度 360（<= 520 不抢垂直滚动手势）
        ctrl.simulatePageFinished();
        await tester.pumpAndSettle();

        expect(
          ctrl.evaluatedScripts.any(
            (s) =>
                s.contains('__velariaDispatchState') && s.contains(r'\"cash\":520'),
          ),
          isTrue,
        );
        final boxShort = tester.getSize(
          find.byKey(const Key('vela_platform_webview_box')),
        );
        expect(boxShort.height, 360.0);
        expect(
          fakePlatform.latestWidget.params.gestureRecognizers
              .map((f) => f.type)
              .toSet(),
          <Type>{HorizontalDragGestureRecognizer},
        );

        // 状态更新后内容高度涨至 680（> 640）：限高 640 并同时挂载横向与垂直滚动手势
        fakePlatform.nextScrollHeightResult = '680';
        bridge.updateState(const <String, Object?>{'cash': 880});
        await tester.pumpAndSettle();

        expect(
          ctrl.evaluatedScripts.any(
            (s) =>
                s.contains('__velariaDispatchState') && s.contains(r'\"cash\":880'),
          ),
          isTrue,
        );
        final boxTall = tester.getSize(
          find.byKey(const Key('vela_platform_webview_box')),
        );
        expect(boxTall.height, kVelariaWebViewMaxHeight);
        expect(
          fakePlatform.latestWidget.params.gestureRecognizers
              .map((f) => f.type)
              .toSet(),
          <Type>{
            HorizontalDragGestureRecognizer,
            VerticalDragGestureRecognizer,
          },
        );

        // 切换明暗主题：无刷瞬切，绝不重载 HTML
        await tester.pumpWidget(
          buildHost(
            theme: VelaTheme.stageDark,
            html: '<div id="app">Card A</div>',
          ),
        );
        await tester.pumpAndSettle();
        expect(ctrl.loadedHtmls, hasLength(1));
        expect(ctrl.backgroundColors.last, VelaTheme.stageDark.canvas);
        expect(
          ctrl.evaluatedScripts.any(
            (s) =>
                s.contains('__velariaUpdateTheme') &&
                s.contains('"brightness":"dark"') &&
                s.contains('--vela-surface'),
          ),
          isTrue,
        );

        // 切换原始 HTML（如扩展 A -> 扩展 B）：触发重新 loadHtmlString
        await tester.pumpWidget(
          buildHost(
            theme: VelaTheme.stageDark,
            html: '<div id="app">Card B</div>',
          ),
        );
        await tester.pump();
        expect(ctrl.loadedHtmls, hasLength(2));
        expect(ctrl.loadedHtmls.last, contains('Card B'));

        // VelariaHost 通道触发 sendAction
        ctrl.simulateHostMessage('{"type":"sendAction","text":"打开终端日志"}');
        await tester.pump();
        expect(sentActions, <String>['打开终端日志']);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('showExtensionSlotSheet 在原生 WebView 可用时挂载 webview 槽并打通异步 dispatch 双向回调', (
      tester,
    ) async {
      final fakePlatform = _FakeWebViewPlatform();
      WebViewPlatform.instance = fakePlatform;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        tester.view.physicalSize = const Size(420, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gateway = DemoVelariaGateway();
        await gateway.setSafeMode(false);
        addTearDown(gateway.dispose);
        final shell = AppShellController(gateway: gateway);
        addTearDown(shell.dispose);
        final settings = SettingsController(gateway: gateway, shell: shell);
        addTearDown(settings.dispose);

        const ext = ExtensionPackVm(
          id: 'ext_live_panel',
          name: '剧目监视器',
          slot: ExtensionSlotVm.sidebarPage,
          entryHtml: '<button id="run">查询剧目</button>',
          description: '验证原生 WebView 异步 dispatch 双向桥',
          version: '1.0.0',
        );

        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    key: const Key('open_ext_sheet_btn'),
                    onPressed: () => showExtensionSlotSheet(
                      context: ctx,
                      settingsController: settings,
                      extensions: const <ExtensionPackVm>[ext],
                    ),
                    child: const Text('打开扩展'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_ext_sheet_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_micro_frontend_webview_slot')),
          findsOneWidget,
        );
        final ctrl = fakePlatform.latestController;
        ctrl.simulatePageFinished();
        await tester.pumpAndSettle();

        // 模拟扩展 HTML 内部执行 `await window.Velaria.dispatch({type: 'query', query: {type: 'list_sessions'}})`
        ctrl.simulateHostMessage(
          jsonEncode(<String, Object?>{
            'type': 'dispatch',
            'id': 'req_42',
            'request': <String, Object?>{
              'type': 'query',
              'query': <String, Object?>{'type': 'list_sessions'},
            },
          }),
        );
        await tester.pumpAndSettle();

        expect(
          ctrl.evaluatedScripts.any(
            (s) =>
                s.contains('__velariaResolveDispatch') &&
                s.contains('"req_42", true') &&
                s.contains('sess_wugang_1'),
          ),
          isTrue,
        );
        await settings.setSafeMode(true);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_micro_frontend_webview_slot')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_extension_slot_sheet')),
          findsNothing,
        );
        await expectLater(
          settings.dispatchRawRequest({
            'type': 'query',
            'query': {'type': 'list_sessions'},
          }),
          throwsStateError,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('窄屏移动端 showExtensionSlotSheet 使用固定高度槽、注册 EagerGestureRecognizer 且键盘弹起正常收窄无溢出', (
      tester,
    ) async {
      final fakePlatform = _FakeWebViewPlatform();
      WebViewPlatform.instance = fakePlatform;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        tester.view.physicalSize = const Size(390, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gateway = DemoVelariaGateway();
        await gateway.setSafeMode(false);
        addTearDown(gateway.dispose);
        final shell = AppShellController(gateway: gateway);
        addTearDown(shell.dispose);
        final settings = SettingsController(gateway: gateway, shell: shell);
        addTearDown(settings.dispose);

        const extA = ExtensionPackVm(
          id: 'ext_mobile_a',
          name: '页签甲',
          slot: ExtensionSlotVm.sidebarPage,
          entryHtml: '<div class="tabs">A</div>',
          version: '1.0.0',
        );
        const extB = ExtensionPackVm(
          id: 'ext_mobile_b',
          name: '页签乙',
          slot: ExtensionSlotVm.sidebarPage,
          entryHtml: '<div class="tabs">B</div>',
          version: '1.0.0',
        );

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildVelaThemeData(VelaTheme.stageLight),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    key: const Key('open_mobile_ext_sheet_btn'),
                    onPressed: () => showExtensionSlotSheet(
                      context: ctx,
                      settingsController: settings,
                      extensions: const <ExtensionPackVm>[extA, extB],
                    ),
                    child: const Text('打开扩展'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_mobile_ext_sheet_btn')));
        await tester.pumpAndSettle();

        final sheetFinder = find.byKey(const Key('vela_extension_slot_sheet'));
        final hostFinder = find.byType(MicroFrontendCardHost);
        final webViewFinder = find.byType(VelariaPlatformWebView);

        expect(sheetFinder, findsOneWidget);
        expect(hostFinder, findsOneWidget);
        expect(webViewFinder, findsOneWidget);
        expect(
          find.ancestor(of: hostFinder, matching: find.byType(ListView)),
          findsNothing,
        );

        final webView = tester.widget<VelariaPlatformWebView>(webViewFinder);
        expect(webView.config.fixedHeight, isTrue);

        final sheetRect = tester.getRect(sheetFinder);
        final webViewRect = tester.getRect(webViewFinder);
        expect(webViewRect.height, greaterThan(0));
        expect(webViewRect.height, lessThanOrEqualTo(sheetRect.height));
        expect(webViewRect.bottom, lessThanOrEqualTo(sheetRect.bottom));
        expect(
          fakePlatform.latestWidget.params.gestureRecognizers
              .map((f) => f.type)
              .toSet(),
          <Type>{EagerGestureRecognizer},
        );

        // 模拟软键盘弹起（300dp）：抽屉与 WebView 同步收窄且无 RenderFlex overflow
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();

        final sheetRectKeyboard = tester.getRect(sheetFinder);
        final webViewRectKeyboard = tester.getRect(webViewFinder);
        expect(webViewRectKeyboard.height, greaterThan(0));
        expect(webViewRectKeyboard.height, lessThan(webViewRect.height));
        expect(
          webViewRectKeyboard.bottom,
          lessThanOrEqualTo(sheetRectKeyboard.bottom),
        );
        expect(webViewRectKeyboard.bottom, lessThanOrEqualTo(480.0));

        // 模拟极矮横屏（640×360）叠加软键盘（200dp）：压缩头部、零溢出且 WebView 保持正高度
        tester.view.physicalSize = const Size(640, 360);
        tester.view.viewInsets = const FakeViewPadding(bottom: 200);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final sheetRectLandscape = tester.getRect(sheetFinder);
        final webViewRectLandscape = tester.getRect(webViewFinder);
        expect(webViewRectLandscape.height, greaterThan(0));
        expect(
          webViewRectLandscape.bottom,
          lessThanOrEqualTo(sheetRectLandscape.bottom),
        );

        // 收起键盘后恢复扩展页签头
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_ext_slot_tab_ext_mobile_a')), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('手机 HUD 底抽屉：HTML 互动卡经 VelariaHost 触发 sendAction 后发起消息并自动温和关闭抽屉', (
      tester,
    ) async {
      final fakePlatform = _FakeWebViewPlatform();
      WebViewPlatform.instance = fakePlatform;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gateway = DemoVelariaGateway();
        await gateway.setSafeMode(false);
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          VelaApp(gateway: gateway, openLatestOnStart: true),
        );
        await tester.pumpAndSettle();

        // 打开手机 HUD 底抽屉一步直达默认展开互动卡 -> 挂载真实 WebView 槽
        await tester.tap(find.byKey(const Key('vela_stage_mobile_hud_toggle')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_micro_frontend_webview_slot')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_stage_game_card_band')),
          findsOneWidget,
        );

        final ctrl = fakePlatform.latestController;
        ctrl.simulatePageFinished();
        await tester.pumpAndSettle();

        final host = find.byType(MicroFrontendCardHost);
        expect(tester.widget<MicroFrontendCardHost>(host).height, tester.getSize(host).height);
        expect(find.ancestor(of: host, matching: find.byType(Scrollable)), findsNothing);
        expect(ctrl.callLog, isNot(contains('measure')));
        // 玩家在 WebView 内点击快捷行动按钮 -> 触发 sendAction -> 发送消息并温和关闭 HUD 底抽屉
        ctrl.simulateHostMessage(
          '{"type":"sendAction","text":"借灯细看账簿夹页"}',
        );
        await tester.pumpAndSettle();

        // HUD 底抽屉已关闭
        expect(find.byKey(const Key('vela_stage_game_card_band')), findsNothing);
        // 舞台已收到玩家消息并渲染在正文阅读流
        expect(
          find.text('借灯细看账簿夹页', findRichText: true),
          findsOneWidget,
        );
        final latest = await gateway.loadSession('sess_wugang_1');
        expect(
          latest.passages.any((p) => p.content == '借灯细看账簿夹页'),
          isTrue,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  testWidgets('移动面板遮挡或停用时拒绝新动作，恢复后可交互，卸载清空通道与页面', (tester) async {
    final platform = _FakeWebViewPlatform();
    WebViewPlatform.instance = platform;
    final requests = <Map<String, Object?>>[];
    final drafts = <String>[];
    final bridge = VelariaCardBridgeController(
      onFillDraft: drafts.add,
      onDispatchRequest: (request) async {
        requests.add(request);
        return true;
      },
    );
    addTearDown(bridge.dispose);
    Future<void> mount(bool enabled) => tester.pumpWidget(
      wrapVelaTestApp(
        TickerMode(
          enabled: enabled,
          child: MicroFrontendCardHost(
            htmlSource: '<main/>',
            bridge: bridge,
            enableDispatchApi: true,
            platformWebViewBuilder: (_, config) =>
                VelariaPlatformWebView(config: config),
          ),
        ),
      ),
    );

    await mount(false);
    await tester.pump();
    final ctrl = platform.latestController;
    expect(ctrl.loadedHtmls.last, contains('fillDraft: function(text)'));
    void send() {
      ctrl.simulateHostMessage('{"type":"fillDraft","text":"保留为草稿"}');
      ctrl.simulateHostMessage('{"type":"sendAction","text":"出发"}');
      ctrl.simulateHostMessage(
        '{"type":"dispatch","id":"write","request":{"type":"command"}}',
      );
    }

    Future<void> checkDenied() async {
      ctrl.evaluatedScripts.clear();
      send();
      await tester.pump();
      expect(requests, isEmpty);
      expect(drafts, isEmpty);
      expect(bridge.lastDispatchedAction, isNull);
      expect(bridge.actionError, contains('不在前台'));
      expect(
        ctrl.evaluatedScripts.where((s) => s.contains('不在前台')),
        hasLength(3),
      );
    }

    await checkDenied();
    await mount(true);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await checkDenied();
    ctrl.evaluatedScripts.clear();
    ctrl.simulateHostMessage(
      '{"type":"dispatch","id":"read","request":{"type":"query","query":{"type":"app_settings"}}}',
    );
    await tester.pump();
    expect(requests, hasLength(1));
    expect(
      ctrl.evaluatedScripts.any(
        (s) => s.contains('__velariaResolveDispatch') && s.contains('"read", true'),
      ),
      isTrue,
    );
    requests.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    final context = tester.element(find.byType(VelariaPlatformWebView));
    unawaited(showDialog<void>(
      context: context,
      builder: (_) => const AlertDialog(title: Text('遮挡')),
    ));
    await tester.pumpAndSettle();
    await checkDenied();
    Navigator.of(context).pop();
    await tester.pumpAndSettle();
    send();
    await tester.pump();
    expect(requests, hasLength(1));
    expect(bridge.lastDispatchedAction, '出发');
    expect(drafts, ['保留为草稿']);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(ctrl.channels, isEmpty);
    expect(ctrl.loadedHtmls.last, '<!doctype html>');
  });

  group('Wave 9D · WebView 串行配置/错误回退/代次隔离、扩展重复点标签保护与忙态 HUD 保护', () {
    testWidgets('WebView 严格串行完成配置后再加载、加载报错显示重试卡且清除 loading、旧文档迟到完成通知被忽略', (
      tester,
    ) async {
      final fakePlatform = _FakeWebViewPlatform();
      WebViewPlatform.instance = fakePlatform;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final builder = resolveVelariaPlatformWebViewBuilder()!;
        final bridge = VelariaCardBridgeController(
          initialState: const <String, Object?>{'hp': 100},
        );
        addTearDown(bridge.dispose);

        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: MicroFrontendCardHost(
                htmlSource: '<div>Doc A</div>',
                bridge: bridge,
                platformWebViewBuilder: builder,
              ),
            ),
          ),
        );
        await tester.pump();

        final ctrl = fakePlatform.latestController;
        expect(
          ctrl.callLog.take(5).toList(),
          <String>[
            'setJavaScriptMode',
            'setBackgroundColor',
            'addJavaScriptChannel',
            'setNavigationDelegate',
            'loadHtmlString',
          ],
        );

        // 记录 Doc A 的 delegate，切至 Doc B 后模拟 Doc A 迟到 onPageFinished -> 必被忽略
        final docADelegate = ctrl.navigationDelegate!;
        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: MicroFrontendCardHost(
                htmlSource: '<div>Doc B</div>',
                bridge: bridge,
                platformWebViewBuilder: builder,
              ),
            ),
          ),
        );
        await tester.pump();

        docADelegate.onPageFinished?.call('about:blank');
        await tester.pump();
        expect(ctrl.evaluatedScripts, isEmpty);

        // Doc C 加载失败 -> 立即清除 loading 占位并显示错误回退卡与重试按钮
        ctrl.throwOnLoadHtml = true;
        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: MicroFrontendCardHost(
                htmlSource: '<div>Doc C</div>',
                bridge: bridge,
                platformWebViewBuilder: builder,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_platform_webview_error')),
          findsOneWidget,
        );
        expect(find.text('加载互动面板…'), findsNothing);

        // 恢复正常并点击重试 -> 成功加载
        ctrl.throwOnLoadHtml = false;
        await tester.tap(
          find.byKey(const Key('vela_platform_webview_retry_btn')),
        );
        await tester.pump();
        ctrl.simulatePageFinished();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_platform_webview_error')),
          findsNothing,
        );
        expect(ctrl.loadedHtmls.last, contains('Doc C'));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('扩展槽重复点击当前已选中标签不重置桥代次，在途 dispatch Promise 正常回调', (
      tester,
    ) async {
      final fakePlatform = _FakeWebViewPlatform();
      WebViewPlatform.instance = fakePlatform;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        tester.view.physicalSize = const Size(420, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final dispatchGate = Completer<void>();
        final gateway = _GatedWave9CGateway(dispatchGate: dispatchGate);
        await gateway.setSafeMode(false);
        addTearDown(gateway.dispose);
        final shell = AppShellController(gateway: gateway);
        addTearDown(shell.dispose);
        final settings = SettingsController(gateway: gateway, shell: shell);
        addTearDown(settings.dispose);

        const extA = ExtensionPackVm(
          id: 'ext_a',
          name: '扩展甲',
          slot: ExtensionSlotVm.sidebarPage,
          entryHtml: '<div>A</div>',
        );
        const extB = ExtensionPackVm(
          id: 'ext_b',
          name: '扩展乙',
          slot: ExtensionSlotVm.sidebarPage,
          entryHtml: '<div>B</div>',
        );

        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    key: const Key('open_ext_sheet_btn'),
                    onPressed: () => showExtensionSlotSheet(
                      context: ctx,
                      settingsController: settings,
                      extensions: const <ExtensionPackVm>[extA, extB],
                    ),
                    child: const Text('打开扩展'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_ext_sheet_btn')));
        await tester.pumpAndSettle();

        final ctrl = fakePlatform.latestController;
        ctrl.simulatePageFinished();
        await tester.pumpAndSettle();

        // 发起在途 dispatch
        ctrl.simulateHostMessage(
          jsonEncode(<String, Object?>{
            'type': 'dispatch',
            'id': 'req_keep',
            'request': <String, Object?>{
              'type': 'query',
              'query': <String, Object?>{'type': 'list_sessions'},
            },
          }),
        );
        await tester.pump();

        // 重复点击当前已选中的 ext_a 标签
        await tester.tap(find.byKey(const Key('vela_ext_slot_tab_ext_a')));
        await tester.pump();

        // 放行 dispatch：桥代次未被重置，Promise 正常 resolve
        dispatchGate.complete();
        await tester.pumpAndSettle();

        expect(
          ctrl.evaluatedScripts.any(
            (s) =>
                s.contains('__velariaResolveDispatch') &&
                s.contains('"req_keep", true'),
          ),
          isTrue,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('Android 宽屏展开和关闭动画期间只有一个剧本 WebView', (tester) async {
      tester.view.physicalSize = const Size(1320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final gateway = DemoVelariaGateway();
      await gateway.setSafeMode(false);
      addTearDown(gateway.dispose);
      final platform = _FakeWebViewPlatform();
      WebViewPlatform.instance = platform;
      await tester.pumpWidget(
        VelaApp(gateway: gateway, openLatestOnStart: true),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_micro_frontend_toggle')));
      await tester.pumpAndSettle();
      final host = find.byType(VelariaPlatformWebView, skipOffstage: false);
      void singleHost(int count) {
        expect(host, findsOneWidget);
        expect(
          find.byType(MicroFrontendCardHost, skipOffstage: false),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const Key('fake_native_webview_surface'),
            skipOffstage: false,
          ),
          findsOneWidget,
        );
        expect(platform.controllers, hasLength(count));
      }

      singleHost(1);
      await tester.tap(find.byKey(const Key('vela_stage_interactive_panel_btn')));
      await tester.pump();
      expect(host, findsNothing);
      await tester.pumpAndSettle();
      singleHost(2);
      expect(find.byKey(const Key('vela_stage_full_card')), findsOneWidget);
      Navigator.of(tester.element(host)).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      singleHost(2);
      await tester.pumpAndSettle();
      singleHost(3);
      expect(find.byKey(const Key('vela_stage_full_card')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('移动剧情后台暂停增量，控制脚本仍可达，恢复仅补发最新快照', (tester) async {
      final platform = _FakeWebViewPlatform();
      WebViewPlatform.instance = platform;
      final gate = Completer<void>();
      final gateway = _GatedWave9CGateway(sendMessageGate: gate);
      addTearDown(gateway.dispose);
      await gateway.setSafeMode(false);
      final shell = AppShellController(gateway: gateway);
      addTearDown(shell.dispose);
      final stage = StageSessionController(gateway: gateway, shell: shell);
      addTearDown(stage.dispose);
      await stage.openSession('sess_wugang_1');
      Future<void> mount(bool visible) => tester.pumpWidget(
        wrapVelaTestApp(
          TickerMode(
            enabled: visible,
            child: MicroFrontendCardHost(
              htmlSource: '<main/>',
              bridge: stage.cardBridge,
              platformWebViewBuilder: (_, config) =>
                  VelariaPlatformWebView(config: config),
            ),
          ),
        ),
      );

      await mount(true);
      await tester.pump();
      final ctrl = platform.latestController;
      ctrl.simulatePageFinished();
      await tester.pumpAndSettle();
      final generation = stage.sendMessage('出发');
      final scripts = ctrl.evaluatedScripts;
      Iterable<String> story() => scripts.where((s) => s.contains('velaria:story-'));
      expect(story(), isNotEmpty);
      scripts.clear();
      gateway.stream!(delta: '甲');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      gateway.stream!(delta: '乙');
      await tester.pump(const Duration(milliseconds: 60));
      expect(story(), isEmpty);
      stage.cardBridge.cancelPendingCalls();
      expect(scripts.join(), contains('__velariaRejectPendingScenario'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(story().single, contains('velaria:story-change'));
      expect(story().single, contains('"streaming":"甲乙"'));

      scripts.clear();
      await mount(false);
      gateway.stream!(delta: '丙');
      await tester.pump(const Duration(milliseconds: 60));
      expect(story(), isEmpty);
      await mount(true);
      expect(story().single, contains('"streaming":"甲乙丙"'));
      scripts.clear();
      gateway.stream!(delta: '丁');
      await tester.pump(const Duration(milliseconds: 60));
      expect(story().single, contains('"type":"delta","text":"丁"'));
      gate.complete();
      await generation;
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('独立面板读取纯文字舞台，流式正文不重复推状态，拒绝忙态和无会话动作', (tester) async {
      final platform = _FakeWebViewPlatform();
      WebViewPlatform.instance = platform;
      final gate = Completer<void>();
      final gateway = _GatedWave9CGateway(sendMessageGate: gate);
      addTearDown(gateway.dispose);
      await gateway.setSafeMode(false);
      final shell = AppShellController(gateway: gateway);
      addTearDown(shell.dispose);
      final stage = StageSessionController(gateway: gateway, shell: shell);
      addTearDown(stage.dispose);
      final settings = SettingsController(gateway: gateway, shell: shell);
      addTearDown(settings.dispose);
      await stage.openSession('sess_bailu_1');
      expect(stage.activeStage!.hasMicroFrontend, isFalse);
      await tester.pumpWidget(wrapVelaTestApp(const Scaffold(body: Text('舞台'))));
      final context = tester.element(find.text('舞台'));
      unawaited(showExtensionSlotSheet(
        context: context,
        settingsController: settings,
        stageController: stage,
        extensions: const [
          ExtensionPackVm(id: 'memo', name: '笔记', slot: ExtensionSlotVm.stagePanel, entryHtml: '<main/>'),
        ],
        platformWebViewBuilder: (_, config) => VelariaPlatformWebView(config: config),
      ));
      await tester.pumpAndSettle();
      final bridge = tester.widget<MicroFrontendCardHost>(find.byType(MicroFrontendCardHost)).bridge as VelariaCardBridgeController;
      expect(bridge.getState().keys, containsAll(['time','entities','threads','trackers','suggestions']));
      expect((bridge.getState()['entities'] as List).single['name'], '白露');
      final controller = platform.latestController;
      controller.simulatePageFinished();
      await tester.pumpAndSettle();
      int pushes() => controller.evaluatedScripts.where((s) => s.contains('__velariaDispatchState')).length;
      expect(pushes(), 1);
      final generation = stage.sendMessage('出发');
      for (final delta in ['春', '风', '至']) {
        gateway.stream!(delta: delta);
        await tester.pump(const Duration(milliseconds: 40));
      }
      controller.simulateHostMessage('{"type":"sendAction","text":"再次出发"}');
      await tester.pump();
      expect(bridge.actionError, contains('演绎'));
      expect(gateway.sendMessageCalls, 1);
      expect(pushes(), 1);
      gate.complete();
      await generation;
      await tester.pumpAndSettle();
      expect(pushes(), 2);
      await stage.refreshActiveStageIfOpen();
      bridge.updateState(jsonDecode(jsonEncode(bridge.getState())) as Map<String,dynamic>);
      expect(pushes(), 2);
      stage.leaveStage();
      controller.simulateHostMessage('{"type":"sendAction","text":"离场"}');
      await tester.pump();
      expect(bridge.actionError, contains('暂无活跃会话'));
      expect(gateway.sendMessageCalls, 1);
      expect(bridge.actionHistory, isEmpty);
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('忙态点击 HUD 互动卡按钮不会吞动作又误关抽屉，且生成态自动折叠移动端行动灵感', (
      tester,
    ) async {
      final fakePlatform = _FakeWebViewPlatform();
      WebViewPlatform.instance = fakePlatform;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final sendGate = Completer<void>();
        final gateway = _GatedWave9CGateway(sendMessageGate: sendGate);
        await gateway.setSafeMode(false);
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          VelaApp(gateway: gateway, openLatestOnStart: true),
        );
        await tester.pumpAndSettle();

        // 先展开移动端行动灵感
        await tester.tap(find.byKey(const Key('vela_stage_suggestions_toggle')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_action_suggestion_chips')),
          findsOneWidget,
        );

        // 打开 HUD 抽屉一步直达展开互动卡（此时灵感栏仍展开），经 WebView 触发 sendAction 启动生成
        await tester.tap(find.byKey(const Key('vela_stage_mobile_hud_toggle')));
        await tester.pumpAndSettle();

        final firstCtrl = fakePlatform.latestController;
        firstCtrl.simulatePageFinished();
        await tester.pumpAndSettle();

        // 触发生成（暂停在 sendGate 使舞台处于忙态 isGenerating == true），检验 _onStageChanged 自动折叠灵感栏
        firstCtrl.simulateHostMessage(
          '{"type":"sendAction","text":"先试探灯塔守夜人"}',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // HUD 已关闭且行动灵感已被 _onStageChanged 自动收起
        expect(find.byKey(const Key('vela_stage_game_card_band')), findsNothing);
        expect(
          find.byKey(const Key('vela_action_suggestion_chips')),
          findsNothing,
        );

        // 忙态下重新打开 HUD 抽屉（互动卡保持展开态）
        await tester.tap(find.byKey(const Key('vela_stage_mobile_hud_toggle')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final ctrl = fakePlatform.latestController;
        ctrl.simulatePageFinished();
        await tester.pump();

        // 忙态点击互动卡按钮：不关闭 HUD 抽屉、不发起重复发送
        ctrl.simulateHostMessage(
          '{"type":"sendAction","text":"忙态点击不应关抽屉"}',
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.byKey(const Key('vela_stage_game_card_band')),
          findsOneWidget,
        );
        expect(find.text('正在演绎中，请稍候'), findsOneWidget);
        expect(ctrl.evaluatedScripts.any((s) =>
            s.contains('velaria:action') && s.contains('"ok":false') && s.contains('正在演绎中')), isTrue);
        expect(gateway.sendMessageCalls, 1);

        // 结束首次生成且冷却结束后正常接受并关闭 HUD 抽屉
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1210)),
        );
        sendGate.complete();
        await tester.pumpAndSettle();

        ctrl.simulateHostMessage(
          '{"type":"sendAction","text":"空闲后正常发送"}',
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('vela_stage_game_card_band')), findsNothing);
        expect(gateway.sendMessageCalls, 2);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}

class _GatedWave9CGateway extends DemoVelariaGateway {
  _GatedWave9CGateway({this.dispatchGate, this.sendMessageGate})
    : super(withPluginSuggestions: true);

  final Completer<void>? dispatchGate;
  final Completer<void>? sendMessageGate;
  int sendMessageCalls = 0;
  StageStreamCallback? stream;

  @override
  Future<Object?> dispatchRawRequest(Map<String, Object?> request) async {
    if (dispatchGate != null && !dispatchGate!.isCompleted) {
      await dispatchGate!.future;
    }
    return super.dispatchRawRequest(request);
  }

  @override
  Future<StageStateVm> sendMessage(
    String sessionId,
    String text, {
    sdk.CognitivePatch? prePatch,
    List<KvPatchItem> scenarioKvPatch = const <KvPatchItem>[],
    String? outcomeBrief,
    bool skipReply = false,
    String? directorPreviewId,
    DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    sendMessageCalls += 1;
    stream = onStream;
    if (sendMessageGate != null && !sendMessageGate!.isCompleted) {
      await sendMessageGate!.future;
    }
    return super.sendMessage(sessionId, text, onStream: onStream);
  }
}
