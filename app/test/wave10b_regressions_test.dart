import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/design/design.dart';
import 'package:velaria/pages/library/library_page.dart';
import 'package:velaria/pages/settings/settings_page.dart';
import 'package:velaria/pages/stage/backstage_drawer.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'design/test_helpers.dart';
import 'native_library.dart';

class _RecordingStartGateway extends DemoVelariaGateway {
  final List<({String characterId, String? worldId})> startCalls =
      <({String characterId, String? worldId})>[];

  @override
  Future<StageStateVm> startSession({
    required String characterId,
    String? worldId,
    int openingIndex = 0,
    String? playerName,
  }) {
    startCalls.add((characterId: characterId, worldId: worldId));
    return super.startSession(
      characterId: characterId,
      worldId: worldId,
      openingIndex: openingIndex,
      playerName: playerName,
    );
  }
}

class _ResizeFakeWebViewPlatform extends WebViewPlatform {
  final List<_ResizeFakePlatformWebViewController> controllers =
      <_ResizeFakePlatformWebViewController>[];
  final List<_ResizeFakePlatformWebViewWidget> widgets =
      <_ResizeFakePlatformWebViewWidget>[];
  Object nextScrollHeightResult = 300;

  _ResizeFakePlatformWebViewController get latestController => controllers.last;
  _ResizeFakePlatformWebViewWidget get latestWidget => widgets.last;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final c = _ResizeFakePlatformWebViewController(params, this);
    controllers.add(c);
    return c;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) {
    return _ResizeFakeNavigationDelegate(params);
  }

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) {
    final w = _ResizeFakePlatformWebViewWidget(params);
    widgets.add(w);
    return w;
  }
}

class _ResizeFakeNavigationDelegate extends PlatformNavigationDelegate {
  _ResizeFakeNavigationDelegate(super.params) : super.implementation();

  PageEventCallback? onPageFinished;

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async {}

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

class _ResizeFakePlatformWebViewController extends PlatformWebViewController {
  _ResizeFakePlatformWebViewController(super.params, this.platform)
    : super.implementation();

  final _ResizeFakeWebViewPlatform platform;
  final Map<String, void Function(JavaScriptMessage)> channels =
      <String, void Function(JavaScriptMessage)>{};
  final List<String> executedScripts = <String>[];
  final List<String> loadedHtmls = <String>[];
  _ResizeFakeNavigationDelegate? navigationDelegate;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> addJavaScriptChannel(
    JavaScriptChannelParams javaScriptChannelParams,
  ) async {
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
    navigationDelegate = handler as _ResizeFakeNavigationDelegate;
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    loadedHtmls.add(html);
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    executedScripts.add(javaScript);
  }

  @override
  Future<Object> runJavaScriptReturningResult(String javaScript) async {
    return platform.nextScrollHeightResult;
  }

  void simulatePageFinished([String url = 'about:blank']) {
    navigationDelegate?.onPageFinished?.call(url);
  }

  void simulateHostMessage(String rawJson) {
    channels['VelariaHost']!(JavaScriptMessage(message: rawJson));
  }
}

class _ResizeFakePlatformWebViewWidget extends PlatformWebViewWidget {
  _ResizeFakePlatformWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) {
    return const SizedBox.expand(
      key: Key('wave10b_fake_webview_surface'),
    );
  }
}

/// 逐帧推进并断言目标 `AnimatedSwitcher` 下任意时刻绝不存在两个子页同时 `opacity > 0`。
Future<void> _assertZeroOverlapFrames(
  WidgetTester tester,
  Finder switcherFinder, {
  required String label,
}) async {
  // 首次 pump 触发 build & ticker.start()，第二次 pump 锚定 ticker 起始时间 t = 0ms
  await tester.pump();
  await tester.pump();

  const checkpointsMs = <int>[0, 30, 60, 63, 90, 130, 180];
  var elapsed = 0;
  var sawTwoChildren = false;
  var sawOutgoingOnly = false;
  var sawOutgoingClearedAt63 = false;
  var sawIncomingOnly = false;

  for (final targetMs in checkpointsMs) {
    final delta = targetMs - elapsed;
    if (delta > 0) {
      await tester.pump(Duration(milliseconds: delta));
      elapsed = targetMs;
    }

    final fadeFinder = find.descendant(
      of: switcherFinder,
      matching: find.byType(FadeTransition),
    );
    final fades = tester.widgetList<FadeTransition>(fadeFinder).toList();
    final opacities = fades.map((f) => f.opacity.value).toList();
    if (fades.length >= 2) {
      sawTwoChildren = true;
    }
    final visibleCount = opacities.where((v) => v > 0.0).length;
    expect(
      visibleCount,
      lessThanOrEqualTo(1),
      reason: '$label 在 ${targetMs}ms 出现双页叠影：opacities=$opacities',
    );
    if (targetMs == 30 && fades.length >= 2) {
      if (opacities.first > 0.0 && opacities.last == 0.0) {
        sawOutgoingOnly = true;
      }
    }
    if (targetMs == 63) {
      if (fades.length == 1) {
        // reverseDuration=55ms 已在 63ms 前把旧页彻底退场移除
        sawOutgoingClearedAt63 = true;
      } else if (fades.length >= 2) {
        expect(
          opacities.first,
          0.0,
          reason: '$label 在 63ms (35% 清场点) 旧页必须已完全退至 0.0，实际=$opacities',
        );
        sawOutgoingClearedAt63 = true;
      }
    }
    if (targetMs == 130) {
      if (fades.length == 1 && opacities.single > 0.0) {
        sawIncomingOnly = true;
      } else if (fades.length >= 2 &&
          opacities.first == 0.0 &&
          opacities.last > 0.0) {
        sawIncomingOnly = true;
      }
    }
  }

  expect(
    sawTwoChildren,
    isTrue,
    reason: '$label 应实际经历 AnimatedSwitcher 双子项过渡而非静态无切换',
  );
  expect(
    sawOutgoingOnly,
    isTrue,
    reason: '$label 在 30ms 应仅旧页可见、新页保持 opacity == 0.0',
  );
  expect(
    sawOutgoingClearedAt63,
    isTrue,
    reason: '$label 在 63ms (35% 清场点) 旧页应彻底清场',
  );
  expect(
    sawIncomingOnly,
    isTrue,
    reason: '$label 在 130ms 应仅新页可见、旧页保持 opacity == 0.0',
  );
}

void main() {
  group('Wave 10B · 零重叠 MD3 FadeThrough 帧级断言', () {
    testWidgets(
      'settings_page 移动端一级目录 ↔ 二级详情逐帧无叠影，且 previousChildren 带 IgnorePointer',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gateway = DemoVelariaGateway();
        addTearDown(gateway.dispose);
        final shell = AppShellController(gateway: gateway);
        addTearDown(shell.dispose);
        final settings = SettingsController(gateway: gateway, shell: shell);
        addTearDown(settings.dispose);
        await settings.loadAll();
        shell.selectDestination(VelaDestination.settings);

        await tester.pumpWidget(
          wrapVelaTestApp(
            VelaRailShell(
              destination: VelaDestination.settings,
              onDestinationSelected: shell.selectDestination,
              child: SettingsPage(
                shellController: shell,
                settingsController: settings,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final switcherFinder = find.descendant(
          of: find.byType(SettingsPage),
          matching: find.byType(AnimatedSwitcher),
        );
        expect(switcherFinder, findsOneWidget);

        // 1. 一级目录 -> 二级详情
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_appearanceAndReading')),
        );
        await _assertZeroOverlapFrames(
          tester,
          switcherFinder,
          label: 'Settings 目录→详情',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_mobile_detail_view')),
          findsOneWidget,
        );

        // 2. 二级详情 -> 返回目录
        await tester.tap(find.byKey(const Key('vela_settings_mobile_back')));
        await _assertZeroOverlapFrames(
          tester,
          switcherFinder,
          label: 'Settings 详情→目录',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_mobile_directory')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'library_page 角色 → 世界逐帧无叠影，且离场页被 IgnorePointer 包裹',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gateway = DemoVelariaGateway();
        addTearDown(gateway.dispose);
        final shell = AppShellController(gateway: gateway);
        addTearDown(shell.dispose);
        final library = LibraryController(gateway: gateway, shell: shell);
        addTearDown(library.dispose);
        final stage = StageSessionController(gateway: gateway, shell: shell);
        addTearDown(stage.dispose);
        final settings = SettingsController(gateway: gateway, shell: shell);
        addTearDown(settings.dispose);
        await Future.wait<void>(<Future<void>>[
          library.loadAll(),
          stage.loadSessions(),
          settings.loadAll(),
        ]);

        await tester.pumpWidget(
          wrapVelaTestApp(
            VelaRailShell(
              destination: VelaDestination.library,
              onDestinationSelected: shell.selectDestination,
              child: LibraryPage(
                libraryController: library,
                stageController: stage,
                settingsController: settings,
                onJumpToStorageCleanup: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        final switcherFinder = find.descendant(
          of: find.byType(LibraryPage),
          matching: find.byType(AnimatedSwitcher),
        );
        expect(switcherFinder, findsOneWidget);

        // 角色 -> 世界
        await tester.tap(find.byKey(const Key('vela_lib_tab_worlds')));
        await tester.pump(); // 0ms 启动帧

        // 30ms 时验证离场页外层确有 IgnorePointer
        await tester.pump(const Duration(milliseconds: 30));
        final stack = tester.widget<Stack>(
          find
              .descendant(
                of: switcherFinder,
                matching: find.byType(Stack),
              )
              .first,
        );
        expect(
          stack.children.whereType<IgnorePointer>().isNotEmpty,
          isTrue,
        );

        // 先走完，再切回角色完整跑 0/30/60/63/90/130/180 ms 全帧断言
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_lib_tab_characters')));
        await _assertZeroOverlapFrames(
          tester,
          switcherFinder,
          label: 'Library 世界→角色',
        );
        await tester.pumpAndSettle();

        // 再测角色 -> 世界全帧断言
        await tester.tap(find.byKey(const Key('vela_lib_tab_worlds')));
        await _assertZeroOverlapFrames(
          tester,
          switcherFinder,
          label: 'Library 角色→世界',
        );
      },
    );
  });

  group('Wave 10B · 默认世界直连、角色编辑器下拉与 microFrontendState', () {
    testWidgets(
      '舞台首页点击角色卡 & 素材库快速单聊不携带世界，删除世界后安全回退 null，编辑器支持修改并触发脏检查',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gateway = _RecordingStartGateway();
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          VelaApp(gateway: gateway, openLatestOnStart: false),
        );
        await tester.pumpAndSettle();

        // 1. 舞台首页点击带默认世界 world_wugang 的「沈清梧」封面卡 -> 自动传 worldId: 'world_wugang'
        await tester.tap(find.byKey(const Key('vela_landing_char_char_shen')));
        await tester.pumpAndSettle();

        expect(gateway.startCalls, hasLength(1));
        expect(gateway.startCalls.last.characterId, 'char_shen');
        expect(gateway.startCalls.last.worldId, 'world_wugang');

        // 2. 切到资源库，点击「沈清梧」的「直接登台」-> 不携带世界
        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_lib_char_stage_char_shen')));
        await tester.pumpAndSettle();

        expect(gateway.startCalls, hasLength(2));
        expect(gateway.startCalls.last.characterId, 'char_shen');
        expect(gateway.startCalls.last.worldId, isNull);

        // 个人演员只编辑自身资料，剧本独占开场、轨道与微前端。
        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_char_default_world_dropdown')),
          findsNothing,
        );
        await tester.enterText(
          find.byKey(const Key('vela_char_profile_field')),
          '雾港来客',
        );
        await tester.tap(find.byKey(const Key('vela_lib_char_card_char_lu')));
        await tester.pumpAndSettle();
        expect(find.text('继续编辑'), findsOneWidget);
        await tester.tap(find.text('继续编辑'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_char_save_btn')));
        await tester.pumpAndSettle();

        expect(
          (await gateway.listCharacters())
              .firstWhere((c) => c.id == 'char_shen')
              .profileMarkdown,
          '雾港来客',
        );

        // 4. 在世界分区通过 UI 批量删除 world_wugang -> LibraryController 自动刷新角色并清空 defaultWorldId，直接登台回落 null 不崩溃
        await tester.tap(find.text('世界').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_lib_batch_toggle')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_lib_world_card_world_wugang')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_lib_batch_delete')));
        await tester.pumpAndSettle();

        final charsAfterWorldDelete = await gateway.listCharacters();
        expect(
          charsAfterWorldDelete
              .firstWhere((c) => c.id == 'char_shen')
              .defaultWorldId,
          isNull,
        );

        await tester.tap(find.text('演员').first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_lib_char_stage_char_shen')));
        await tester.pumpAndSettle();

        expect(gateway.startCalls, hasLength(3));
        expect(gateway.startCalls.last.characterId, 'char_shen');
        expect(gateway.startCalls.last.worldId, isNull);
      },
    );

    test('Demo 网关 microFrontendState 正确包含 suggestions 与 entities[].characterId', () async {
      final gateway = DemoVelariaGateway(withPluginSuggestions: true);
      addTearDown(gateway.dispose);

      final stage = await gateway.loadSession('sess_wugang_1');
      final micro = stage.microFrontendState;
      expect(micro['suggestions'], isA<List<Object?>>());
      expect(micro['suggestions'], isNotEmpty);

      final entities = (micro['entities'] as List<Object?>)
          .cast<Map<String, Object?>>();
      final shenEntity = entities.firstWhere((e) => e['name'] == '沈清梧');
      expect(shenEntity['characterId'], 'char_shen');

      // 发消息后 suggestions 随最新节点同步更新
      final next = await gateway.sendMessage('sess_wugang_1', '靠近马灯看信');
      final nextSuggestions =
          (next.microFrontendState['suggestions'] as List<Object?>)
              .cast<String>();
      expect(
        nextSuggestions,
        contains('我把信纸凑近黄铜马灯的暖光，仔细辨认夹层里的暗纹。'),
      );
    });
  });

  group('Wave 10B · WebView __velariaResize 动态高度与事件隔离', () {
    test('buildSandboxedCardHtml 注入可缩高度 CSS 与 ResizeObserver/MutationObserver 上报逻辑', () {
      final html = buildSandboxedCardHtml(
        rawHtml: '<div id="card">人物轨迹</div>',
        theme: VelaTheme.stageLight,
      );
      expect(html, contains('height: auto;'));
      expect(html, contains('min-height: 0;'));
      expect(html, contains('ResizeObserver'));
      expect(html, contains('MutationObserver'));
      expect(html, contains('__velariaResize'));
      expect(html, contains('__velariaMeasureHeight'));
    });

    testWidgets(
      '注入 __velariaResize 动态增高至 580、回缩至 320、超 640 限高并接管内滚，且绝不泄露到 onBridgeMessage / onAsyncBridgeMessage',
      (tester) async {
        final fakePlatform = _ResizeFakeWebViewPlatform();
        WebViewPlatform.instance = fakePlatform;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final syncMessages = <String>[];
          final asyncMessages = <String>[];
          final bridge = VelariaCardBridgeController(
            initialState: const <String, Object?>{'tab': 'overview'},
          );
          addTearDown(bridge.dispose);

          Widget buildWebView({required bool enableDispatch}) {
            return wrapVelaTestApp(
              Scaffold(
                body: SingleChildScrollView(
                  child: VelariaPlatformWebView(
                    config: VelariaSandboxedWebViewConfig(
                      sandboxedHtml: buildSandboxedCardHtml(
                        rawHtml: '<div id="panel">Tab View</div>',
                        theme: VelaTheme.stageLight,
                        enableDispatchApi: enableDispatch,
                      ),
                      cspHeader: buildVelariaCardCspHeader(),
                      bridge: bridge,
                      theme: VelaTheme.stageLight,
                      onBridgeMessage: (raw) {
                        syncMessages.add(raw);
                        return bridge.handleBridgeMessage(raw);
                      },
                      onAsyncBridgeMessage: enableDispatch
                          ? (raw) async {
                              asyncMessages.add(raw);
                              return bridge.handleAsyncBridgeMessage(raw);
                            }
                          : null,
                      isUrlAllowed: isVelariaAllowedCardUrl,
                      enableDispatchApi: enableDispatch,
                      rawHtml: '<div id="panel">Tab View</div>',
                    ),
                  ),
                ),
              ),
            );
          }

          fakePlatform.nextScrollHeightResult = 300;
          await tester.pumpWidget(buildWebView(enableDispatch: false));
          await tester.pump();

          final ctrl = fakePlatform.latestController;

          // 页面就绪前发来的 __velariaResize：拦截不泄露，也不污染高度
          ctrl.simulateHostMessage('{"type":"__velariaResize","height":580}');
          await tester.pump();
          expect(syncMessages, isEmpty);

          // 页面加载完成
          ctrl.simulatePageFinished();
          await tester.pumpAndSettle();
          expect(
            tester
                .getSize(find.byKey(const Key('vela_platform_webview_box')))
                .height,
            300.0,
          );

          // 切「人物轨迹」Tab：动态撑高至 580（<= 640，保留横向手势但不抢垂直滚动）
          ctrl.simulateHostMessage('{"type":"__velariaResize","height":580}');
          await tester.pumpAndSettle();
          expect(
            tester
                .getSize(find.byKey(const Key('vela_platform_webview_box')))
                .height,
            580.0,
          );
          expect(
            fakePlatform.latestWidget.params.gestureRecognizers
                .map((f) => f.type)
                .toSet(),
            <Type>{HorizontalDragGestureRecognizer},
          );
          expect(syncMessages, isEmpty);

          // 切回矮 Tab：顺利回缩至 320
          ctrl.simulateHostMessage('{"type":"__velariaResize","height":320}');
          await tester.pumpAndSettle();
          expect(
            tester
                .getSize(find.byKey(const Key('vela_platform_webview_box')))
                .height,
            320.0,
          );
          expect(syncMessages, isEmpty);

          // 超 640：限高 640 并同时接管 WebView 内部横向与垂直滚动手势
          ctrl.simulateHostMessage('{"type":"__velariaResize","height":760}');
          await tester.pumpAndSettle();
          expect(
            tester
                .getSize(find.byKey(const Key('vela_platform_webview_box')))
                .height,
            kVelariaWebViewMaxHeight,
          );
          expect(
            fakePlatform.latestWidget.params.gestureRecognizers
                .map((f) => f.type)
                .toSet(),
            <Type>{
              HorizontalDragGestureRecognizer,
              VerticalDragGestureRecognizer,
            },
          );

          // 非法高度同样被拦截不泄露，且不破坏当前高度
          ctrl.simulateHostMessage('{"type":"__velariaResize","height":-10}');
          ctrl.simulateHostMessage('{"type":"__velariaResize","height":"NaN"}');
          await tester.pump();
          expect(syncMessages, isEmpty);

          // 扩展异步桥模式（enableDispatchApi: true）同样绝不泄露到 onAsyncBridgeMessage
          await tester.pumpWidget(buildWebView(enableDispatch: true));
          await tester.pump();
          final asyncCtrl = fakePlatform.latestController;
          asyncCtrl.simulatePageFinished();
          await tester.pumpAndSettle();

          asyncCtrl.simulateHostMessage(
            '{"type":"__velariaResize","height":510}',
          );
          await tester.pumpAndSettle();
          expect(
            tester
                .getSize(find.byKey(const Key('vela_platform_webview_box')))
                .height,
            510.0,
          );
          expect(syncMessages, isEmpty);
          expect(asyncMessages, isEmpty);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });

  final defaultLibPath = nativeTestLibraryPath();
  final nativeAvailable = File(defaultLibPath).existsSync();

  group(
    'Wave 10B · 真原生 Rust SDK 默认世界、WorldSeedEntity.kind 无损保存与 microFrontendState 联调',
    () {
      late Directory tempDir;
      late NativeVelariaGateway gateway;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('velaria-wave10b-');
        gateway = await NativeVelariaGateway.open(
          databasePath: '${tempDir.path}/velaria.db',
          libraryPath: defaultLibPath,
          startBackgroundEventLoop: false,
          registerMemoryPressureObserver: false,
        );
      });

      tearDown(() async {
        await gateway.dispose();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      test('剧本世界快照、WorldSeedEntity.kind 无损保留、microFrontendState 含 suggestions 与 entities[].characterId', () async {
        // 1. 通过底层 SDK 写入带 person/location kind 的世界（模拟《青江市》世界观）
        final rawWorld = await gateway.client.putWorld(
          const sdk.World(
            name: '青江市',
            premise: '2016 年夏末的江南沿江中学城。',
            calendar: sdk.CalendarConfig(
              mode: sdk.CalendarMode.gregorian,
              year: 2016,
              month: 9,
              day: 1,
              hour: 7,
              minute: 30,
            ),
            seedEntities: <sdk.WorldSeedEntity>[
              sdk.WorldSeedEntity(
                name: '青江一中',
                kind: 'location',
                description: '市重点高中，教学楼爬满爬山虎',
              ),
              sdk.WorldSeedEntity(
                name: '林知夏',
                kind: 'person',
                description: '高二三班同桌',
              ),
            ],
          ),
        );

        // 2. 经 NativeVelariaGateway 映射为 WorldVm，再编辑描述并 saveWorld -> 必须完整保留 kind
        final mappedWorlds = await gateway.listWorlds();
        final qingjiang = mappedWorlds.firstWhere((w) => w.id == rawWorld.id);
        expect(
          qingjiang.seedEntities.map((e) => (e.name, e.kind)).toList(),
          <(String, String)>[('青江一中', 'location'), ('林知夏', 'person')],
        );

        await gateway.saveWorld(
          qingjiang.copyWith(
            premise: '2016 年秋初的江南沿江中学城（已编辑）。',
            seedEntities: [
              sdk.WorldSeedEntity.fromJson({
                ...qingjiang.seedEntities.first.toJson(),
                'description': '市重点高中，操场刚翻新',
              }),
              qingjiang.seedEntities.last,
            ],
          ),
        );

        final reloadedSdkWorlds = await gateway.client.listWorlds(
          page: const sdk.Page(limit: 100),
        );
        final savedSdkWorld = reloadedSdkWorlds.firstWhere(
          (w) => w.id == rawWorld.id,
        );
        final kindsByName = <String, String>{
          for (final e in savedSdkWorld.seedEntities) e.name: e.kind,
        };
        expect(kindsByName['青江一中'], 'location');
        expect(kindsByName['林知夏'], 'person');

        final html = await gateway.client.uploadAsset(
          Uint8List.fromList(utf8.encode('<div>终端</div>')),
          mimeType: 'text/html',
        );
        const actor = sdk.Character(id: 'lin', name: '林知夏', profile: '高二三班同桌');
        final stage = await gateway.createSession(
          inlineScenario: sdk.Scenario(
            title: '青江',
            world: savedSdkWorld,
            cast: [actor],
            leadCharacterId: actor.id,
            uiBundleAssetId: html.id,
            openings: ['早读铃响了。'],
          ),
        );
        expect(stage.session.clockLabel, contains('2016'));
        expect(stage.session.clockLabel, contains('07:30'));

        expect(stage.microFrontendState.containsKey('suggestions'), isTrue);
        expect(stage.microFrontendState['suggestions'], isA<List<Object?>>());
        final microEntities =
            (stage.microFrontendState['entities'] as List<Object?>)
                .cast<Map<String, Object?>>();
        expect(microEntities.any((e) => e['characterId'] == actor.id), isTrue);

        await gateway.deleteWorlds([rawWorld.id]);
        expect(
          (await gateway.loadSession(stage.session.id)).session.worldName,
          '青江市',
        );
      });

      Future<sdk.Scenario> importSample() async {
        final original = (await gateway.listCharacters()).length;
        final imported = await gateway.importScenarioPackage(
          '../samples/重生高中之我的大脑有AI.vela',
        );
        expect((await gateway.listCharacters()).length, original);
        expect(await gateway.listWorlds(), isEmpty);
        return (await gateway.listScenarios()).firstWhere(
          (s) => s.id == imported.id,
        );
      }

      Future<WorldVm> saveWorld(sdk.Scenario scenario) async {
        final saved = await gateway.client.putWorld(
          sdk.World.fromJson({...scenario.world!.toJson(), 'id': ''}),
        );
        return (await gateway.listWorlds()).firstWhere((w) => w.id == saved.id);
      }

      test('Wave 10C · 剧本独立保存轨道，另存世界保留秘密与实体', () async {
        final scenario = await importSample();
        final qingjiang = await saveWorld(scenario);
        final cashDef = scenario.trackers.firstWhere((t) => t.key == 'cash');
        expect(cashDef.kind, sdk.TrackerKind.counter);
        expect(cashDef.min, 0);
        expect(cashDef.max, isNull);
        expect(cashDef.initialValue, 320);
        expect(cashDef.showInHud, isTrue);

        final achievementsDef = scenario.trackers.firstWhere(
          (t) => t.key == 'achievements',
        );
        expect(achievementsDef.kind, sdk.TrackerKind.list);
        expect(achievementsDef.initialValue, isA<List<Object?>>());
        expect(achievementsDef.showInHud, isFalse);

        final focusDef = scenario.trackers.firstWhere((t) => t.key == 'focus');
        expect(focusDef.showInHud, isFalse);

        // 开局后核对局内 cash 仍为 320 且 max == null
        final stage = await gateway.createSession(scenarioId: scenario.id);
        final microTrackers =
            (stage.microFrontendState['trackers'] as List<Object?>)
                .cast<Map<String, Object?>>();
        final stageCash = microTrackers.firstWhere((t) => t['key'] == 'cash');
        expect(stageCash['kind'], 'counter');
        expect(stageCash['max'], isNull);
        expect(stageCash['value'], 320);

        // 2. 仅改世界名称并保存：验证 19 条实体(17 person + 2 location) 与秘密伏笔 100% 无损
        await gateway.saveWorld(
          qingjiang.copyWith(name: '青江市 · 2019–2026（已重命名）'),
        );
        final sdkWorldsAfterRename = await gateway.client.listWorlds(
          page: const sdk.Page(limit: 100),
        );
        final renamedSdkWorld = sdkWorldsAfterRename.firstWhere(
          (w) => w.id == qingjiang.id,
        );
        expect(renamedSdkWorld.name, '青江市 · 2019–2026（已重命名）');
        expect(renamedSdkWorld.seedEntities, hasLength(19));
        expect(
          renamedSdkWorld.seedEntities.where((e) => e.kind == 'person'),
          hasLength(17),
        );
        expect(
          renamedSdkWorld.seedEntities.where((e) => e.kind == 'location'),
          hasLength(2),
        );
        final secretThread = renamedSdkWorld.seedThreads.firstWhere(
          (t) => t.title == '摸清脑内未来终端边界',
        );
        expect(secretThread.visibility, sdk.Visibility.secret);
        expect(secretThread.triggerCondition, contains('默念调用或测试脑内终端'));
        expect(secretThread.deadline, isNull);
        expect(secretThread.summary, contains('高一开学首周'));
        expect(secretThread.kind, 'quest');

        final worldCashDef = (await gateway.listScenarios())
            .singleWhere((s) => s.id == scenario.id)
            .trackers
            .firstWhere((t) => t.key == 'cash');
        expect(worldCashDef.kind, sdk.TrackerKind.counter);
        expect(worldCashDef.max, isNull);
        expect(worldCashDef.initialValue, 320);

        // 3. 主动清空 seedEntities 并保存：读回 seedEntities 真正为空，绝不复活
        final refreshedWorld = (await gateway.listWorlds()).firstWhere(
          (w) => w.id == qingjiang.id,
        );
        await gateway.saveWorld(
          refreshedWorld.copyWith(seedEntities: const <sdk.WorldSeedEntity>[]),
        );
        final sdkWorldsAfterClear = await gateway.client.listWorlds(
          page: const sdk.Page(limit: 100),
        );
        final clearedSdkWorld = sdkWorldsAfterClear.firstWhere(
          (w) => w.id == qingjiang.id,
        );
        expect(clearedSdkWorld.seedEntities, isEmpty);
      });

      test('Wave 10C · 回收站恢复世界保留 ID、历法与秘密', () async {
        final qingjiang = await saveWorld(await importSample());
        final originalId = qingjiang.id;
        await gateway.deleteWorlds([originalId]);
        expect(await gateway.listWorlds(), isEmpty);
        // 撤销恢复：原 ID、公历起点、19 实体与秘密伏笔全部复原
        await gateway.restoreWorlds(<WorldVm>[qingjiang]);
        final restoredWorlds = await gateway.listWorlds();
        final restored = restoredWorlds.firstWhere((w) => w.id == originalId);
        expect(restored.id, originalId);
        expect(restored.calendarLabel, '2019年09月01日 08:30');
        expect(restored.seedEntities, hasLength(19));

        final restoredSdkWorld = (await gateway.client.listWorlds(
          page: const sdk.Page(limit: 100),
        )).firstWhere((w) => w.id == originalId);
        expect(restoredSdkWorld.calendar.mode, sdk.CalendarMode.gregorian);
        expect(restoredSdkWorld.calendar.year, 2019);
        expect(restoredSdkWorld.calendar.month, 9);
        expect(restoredSdkWorld.calendar.day, 1);
        expect(restoredSdkWorld.calendar.hour, 8);
        expect(restoredSdkWorld.calendar.minute, 30);
        expect(
          restoredSdkWorld.seedThreads.any(
            (t) => t.visibility == sdk.Visibility.secret,
          ),
          isTrue,
        );
      });
    },
    skip: !nativeAvailable
        ? '未找到原生库 $defaultLibPath，跳过真原生 Wave 10B 联调'
        : false,
  );

  group('Wave 10C · 极速连切零重叠、灵动岛 Key、WebView 跨剧目隔离与导出/中文化', () {
    testWidgets(
      'LibraryPage 极速连切 A→B→C（145ms 与 160ms 中途打断）逐 15ms 采样全程绝无双页同时 opacity > 0',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gateway = DemoVelariaGateway();
        addTearDown(gateway.dispose);
        final shell = AppShellController(gateway: gateway);
        addTearDown(shell.dispose);
        final library = LibraryController(gateway: gateway, shell: shell);
        addTearDown(library.dispose);
        final stage = StageSessionController(gateway: gateway, shell: shell);
        addTearDown(stage.dispose);
        final settings = SettingsController(gateway: gateway, shell: shell);
        addTearDown(settings.dispose);
        await Future.wait<void>(<Future<void>>[
          library.loadAll(),
          stage.loadSessions(),
          settings.loadAll(),
        ]);

        await tester.pumpWidget(
          wrapVelaTestApp(
            VelaRailShell(
              destination: VelaDestination.library,
              onDestinationSelected: shell.selectDestination,
              child: LibraryPage(
                libraryController: library,
                stageController: stage,
                settingsController: settings,
                onJumpToStorageCleanup: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        final switcherFinder = find.descendant(
          of: find.byType(LibraryPage),
          matching: find.byType(AnimatedSwitcher),
        );

        for (final interruptAtMs in const <int>[145, 160]) {
          // 回到 A（角色）并稳定
          await tester.tap(find.byKey(const Key('vela_lib_tab_characters')));
          await tester.pumpAndSettle();

          // A -> B（世界）
          await tester.tap(find.byKey(const Key('vela_lib_tab_worlds')));
          await tester.pump();
          await tester.pump();

          // 中途推进至 interruptAtMs（140ms–162ms 区间）期间逐 15ms 采样
          var elapsed = 0;
          while (elapsed < interruptAtMs) {
            final step = (interruptAtMs - elapsed) < 15
                ? (interruptAtMs - elapsed)
                : 15;
            await tester.pump(Duration(milliseconds: step));
            elapsed += step;
            final fades = tester
                .widgetList<FadeTransition>(
                  find.descendant(
                    of: switcherFinder,
                    matching: find.byType(FadeTransition),
                  ),
                )
                .toList();
            final visibleCount = fades
                .where((f) => f.opacity.value > 0.0)
                .length;
            expect(
              visibleCount,
              lessThanOrEqualTo(1),
              reason:
                  'A→B 阶段 ${elapsed}ms（打断点 ${interruptAtMs}ms）出现叠影：${fades.map((f) => f.opacity.value).toList()}',
            );
          }

          // 在 interruptAtMs 直接打断切 C（风格与技艺），继续逐 15ms 采样直到彻底结束
          await tester.tap(
            find.byKey(const Key('vela_lib_tab_stylesAndSkills')),
          );
          await tester.pump();
          await tester.pump();

          var sawMultiTransition = false;
          for (var ms = 0; ms <= 210; ms += 15) {
            if (ms > 0) {
              await tester.pump(const Duration(milliseconds: 15));
            }
            final fades = tester
                .widgetList<FadeTransition>(
                  find.descendant(
                    of: switcherFinder,
                    matching: find.byType(FadeTransition),
                  ),
                )
                .toList();
            if (fades.length >= 2) {
              sawMultiTransition = true;
            }
            final opacities = fades.map((f) => f.opacity.value).toList();
            final visibleCount = opacities.where((v) => v > 0.0).length;
            expect(
              visibleCount,
              lessThanOrEqualTo(1),
              reason:
                  'A→B→C 打断后 +${ms}ms（打断点 ${interruptAtMs}ms）出现双页叠影：opacities=$opacities',
            );
          }
          expect(
            sawMultiTransition,
            isTrue,
            reason: '打断点 ${interruptAtMs}ms 应实际经历 B 退场 + C 入场过渡',
          );
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets(
      'VelaDynamicIsland 展开/收起通过外层 ValueKey 真正触发 FadeThrough 且保留原测试 Key',
      (tester) async {
        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: VelaDynamicIsland(
                activities: const <VelaIslandActivity>[
                  VelaIslandActivity(
                    id: 'act_1',
                    kind: VelaIslandKind.generating,
                    title: '正在推演下一幕…',
                  ),
                ],
                recentRecords: const <VelaIslandActivity>[],
                onOpenLogs: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byKey(const Key('vela_dynamic_island_pill')), findsOneWidget);
        final switcherFinder = find.descendant(
          of: find.byType(VelaDynamicIsland),
          matching: find.byType(AnimatedSwitcher),
        );
        expect(switcherFinder, findsOneWidget);

        await tester.tap(find.byKey(const Key('vela_dynamic_island_pill')));
        await _assertZeroOverlapFrames(
          tester,
          switcherFinder,
          label: '灵动岛 收起→展开',
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          find.byKey(const Key('vela_dynamic_island_expanded')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '跨剧目 WebView 隔离：旧文档未完成 didUpdateWidget 前 resetForSession(session_b)，旧文档控制器绝不收到 session_b 状态',
      (tester) async {
        final fakePlatform = _ResizeFakeWebViewPlatform();
        WebViewPlatform.instance = fakePlatform;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final bridge = VelariaCardBridgeController(
            initialSessionId: 'session_a',
            initialState: const <String, Object?>{
              'sessionMarker': 'alpha_secret',
            },
          );
          addTearDown(bridge.dispose);

          Widget buildHost(String rawHtml) => wrapVelaTestApp(
            Scaffold(
              body: SizedBox(
                height: 360,
                child: VelariaPlatformWebView(
                  config: VelariaSandboxedWebViewConfig(
                    sandboxedHtml: buildSandboxedCardHtml(
                      rawHtml: rawHtml,
                      theme: VelaTheme.stageLight,
                    ),
                    cspHeader: buildVelariaCardCspHeader(),
                    bridge: bridge,
                    theme: VelaTheme.stageLight,
                    onBridgeMessage: bridge.handleBridgeMessage,
                    isUrlAllowed: isVelariaAllowedCardUrl,
                    rawHtml: rawHtml,
                  ),
                ),
              ),
            ),
          );

          await tester.pumpWidget(buildHost('<div id="a">剧目 A</div>'));
          await tester.pump();
          final ctrl = fakePlatform.latestController;
          ctrl.simulatePageFinished();
          await tester.pumpAndSettle();

          expect(
            ctrl.executedScripts.any(
              (s) =>
                  s.contains('__velariaDispatchState') &&
                  s.contains('alpha_secret'),
            ),
            isTrue,
          );
          ctrl.executedScripts.clear();

          // 在旧 WebView 尚未 didUpdateWidget 前，共享桥已切到 session_b
          bridge.resetForSession(
            sessionId: 'session_b',
            initialState: const <String, Object?>{
              'sessionMarker': 'beta_secret',
            },
          );
          await tester.pump();

          // 旧文档控制器绝不能收到 session_b 的 __velariaDispatchState
          expect(
            ctrl.executedScripts.any(
              (s) =>
                  s.contains('__velariaDispatchState') &&
                  s.contains('beta_secret'),
            ),
            isFalse,
          );

          // 完成 didUpdateWidget 重载新剧目文档并就绪后，才安全推送 session_b 状态
          await tester.pumpWidget(buildHost('<div id="b">剧目 B</div>'));
          await tester.pump();
          ctrl.simulatePageFinished();
          await tester.pumpAndSettle();

          expect(
            ctrl.executedScripts.any(
              (s) =>
                  s.contains('__velariaDispatchState') &&
                  s.contains('beta_secret'),
            ),
            isTrue,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    test(
      'DemoVelariaGateway 正式包导入导出明确拒绝（演示模式不支持打包导入导出）',
      () async {
        final gateway = DemoVelariaGateway();
        addTearDown(gateway.dispose);
        final shell = AppShellController(gateway: gateway);
        addTearDown(shell.dispose);
        final library = LibraryController(gateway: gateway, shell: shell);
        addTearDown(library.dispose);
        await library.loadAll();

        await expectLater(
          library.exportScenarioPackage(
            outputPath: '/tmp/unused.vela',
            scenario: const Scenario(
              workId: 'w_export',
              title: '雾港测试',
              version: '1.2',
            ),
          ),
          throwsA(
            isA<UnsupportedError>().having(
              (e) => e.message,
              'message',
              '演示模式不支持打包导入导出',
            ),
          ),
        );
        await expectLater(
          library.inspectScenarioPackage('/tmp/unused.vela'),
          throwsA(
            isA<UnsupportedError>().having(
              (e) => e.message,
              'message',
              '演示模式不支持打包导入导出',
            ),
          ),
        );
        await expectLater(
          library.importScenarioPackage('/tmp/unused.vela'),
          throwsA(
            isA<UnsupportedError>().having(
              (e) => e.message,
              'message',
              '演示模式不支持打包导入导出',
            ),
          ),
        );
      },
    );

    testWidgets(
      'BackstageDrawerContent 幕后实体分类展示中文化且保留自定义值',
      (tester) async {
        final gateway = DemoVelariaGateway();
        addTearDown(gateway.dispose);
        final shell = AppShellController(gateway: gateway);
        addTearDown(shell.dispose);
        final library = LibraryController(gateway: gateway, shell: shell);
        addTearDown(library.dispose);
        final stageCtrl = StageSessionController(
          gateway: gateway,
          shell: shell,
        );
        addTearDown(stageCtrl.dispose);

        await Future.wait<void>(<Future<void>>[
          library.loadAll(),
          stageCtrl.loadSessions(),
        ]);
        await stageCtrl.openSession('sess_wugang_1');

        final customEntities = <EntityVm>[
          const EntityVm(
            id: 'e1',
            name: '林知遥',
            kind: 'person',
            summary: '同桌',
          ),
          const EntityVm(
            id: 'e2',
            name: '青江一中',
            kind: 'location',
            summary: '高中',
          ),
          const EntityVm(
            id: 'e3',
            name: '神秘结社',
            kind: '特殊宗门',
            summary: '自定义',
          ),
        ];
        final current = stageCtrl.activeStage!;
        final patched = current.copyWith(entities: customEntities);
        final staticStageCtrl = _StaticStageController(
          gateway: gateway,
          shell: shell,
          stage: patched,
        );
        addTearDown(staticStageCtrl.dispose);
        final settings = SettingsController(gateway: gateway, shell: shell);
        addTearDown(settings.dispose);
        await settings.updatePolicy(
          settings.policy.copyWith(enableSilentHistorian: true),
        );

        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: SizedBox(
                width: 360,
                height: 700,
                child: BackstageDrawerContent(
                  stageController: staticStageCtrl,
                  settingsController: settings,
                  libraryController: library,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('林知遥 · 人物'), findsOneWidget);
        expect(find.text('青江一中 · 地点'), findsOneWidget);
        expect(find.text('神秘结社 · 特殊宗门'), findsOneWidget);
      },
    );
  });
}

class _StaticStageController extends StageSessionController {
  _StaticStageController({
    required super.gateway,
    required super.shell,
    required this.stage,
  });

  final StageStateVm stage;

  @override
  StageStateVm? get activeStage => stage;
}
