import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/pages/stage/backstage_drawer.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';
import 'package:velaria/widgets/extension_slot_sheet.dart';

const channel = MethodChannel('app.velaria/desktop_webview');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late VelariaCardBridgeController bridge;
  late VelariaDesktopRouteObserver observer;
  Iterable<Map> args(String method) =>
      calls.where((c) => c.method == method).map((c) => c.arguments as Map);

  Future<void> emit(
    String method,
    int id, [
    Map<String, Object> extra = const {},
  ]) async {
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall(method, {'instanceId': id, ...extra}),
      ),
      null,
    );
  }

  Widget panel({
    bool enabled = true,
    double offset = 0,
    String html = '<main/>',
    VelaTheme theme = VelaTheme.stageLight,
  }) => MaterialApp(
    navigatorObservers: [observer],
    theme: buildVelaThemeData(theme),
    home: Scaffold(
      body: TickerMode(
        enabled: enabled,
        child: Padding(
          padding: EdgeInsets.only(left: offset),
          child: MicroFrontendCardHost(
            htmlSource: html,
            bridge: bridge,
            enableDispatchApi: true,
            platformWebViewBuilder: resolveVelariaPlatformWebViewBuilder(),
          ),
        ),
      ),
    ),
  );

  void desktopTest(String name, WidgetTesterCallback run) {
    testWidgets(
      name,
      run,
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }

  setUp(() {
    bridge = VelariaCardBridgeController(initialSessionId: 'one');
    observer = VelariaDesktopRouteObserver();
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'isAvailable') {
        return {'available': true, 'backend': 'webkitgtk'};
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    bridge.dispose();
  });

  test('虚拟文档白名单与内存页兼容，禁止外源和非文档路径', () {
    for (final url in [
      'velaria-app://local/index.html',
      'https://velaria.local/index.html',
      'about:blank',
      'data:text/html,ok',
    ]) {
      expect(isVelariaAllowedCardUrl(Uri.parse(url)), isTrue);
    }
    for (final url in [
      'https://velaria.local.evil/',
      'https://velaria.local/asset/a',
      'https://velaria.local:999/index.html',
      'velaria-app://evil/index.html',
      'http://velaria.local/index.html',
    ]) {
      expect(isVelariaAllowedCardUrl(Uri.parse(url)), isFalse);
    }
    final csp = buildVelariaCardCspHeader();
    for (final directive in ['img-src', 'connect-src', 'media-src']) {
      expect(csp, contains("$directive 'self' data: blob:;"));
    }
    for (final directive in [
      'default-src',
      'frame-src',
      'object-src',
      'form-action',

      'worker-src',
    ]) {
      expect(csp, contains("$directive 'none'"));
    }
  });

  for (final missing in [true, false]) {
    desktopTest(missing ? '未注册原生通道时回退' : '运行时不可用时展示预览和原因', (tester) async {
      messenger.setMockMethodCallHandler(
        channel,
        missing
            ? null
            : (_) async => {
                'available': false,
                'backend': 'none',
                'reason': '缺少运行时',
              },
      );
      await tester.pumpWidget(panel());
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_micro_frontend_preview')),
        findsOneWidget,
      );
      expect(
        find.textContaining(missing ? '桌面 WebView' : '缺少运行时'),
        findsOneWidget,
      );
      expect(args('mount'), isEmpty);
    });
  }

  desktopTest('MissingPluginException 显示通道缺失原因', (tester) async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    expect(find.textContaining('当前环境未提供桌面 WebView'), findsOneWidget);
    expect(
      find.byKey(const Key('vela_micro_frontend_preview')),
      findsOneWidget,
    );
  });

  desktopTest('Wave C2 沉浸首帧隐藏子窗，顶条独立可达，分支与原版阅读切换不串局', (tester) async {
    tester.view.physicalSize = const Size(1320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final gateway = DemoVelariaGateway();
    await gateway.setSafeMode(false);
    addTearDown(gateway.dispose);
    final htmlId = await gateway.uploadAsset(
      Uint8List.fromList(utf8.encode('<main>沉浸页</main>')),
      'text/html',
    );
    Future<StageStateVm> create(bool ui) => gateway.createSession(
      inlineScenario: Scenario(
        title: '漫长冬夜里的第一封信',
        openings: const ['开场'],
        trackers: const [
          sdk.TrackerDef(
            key: 'hp',
            label: '生命',
            initialValue: 8,
            showInHud: true,
          ),
        ],
        stageMode: sdk.StageMode.immersive,
        uiBundleAssetId: ui ? htmlId : null,
      ),
    );
    final immersive = await create(true);
    final native = await create(false);
    await tester.pumpWidget(VelaApp(gateway: gateway));
    await tester.pumpAndSettle();
    final page = tester.widget<StagePage>(find.byType(StagePage));
    final stage = page.stageController;
    await stage.openSession(immersive.session.id);
    await tester.pump();
    final bar = find.byKey(const Key('vela_immersive_bar'));
    final stream = find.byKey(const Key('vela_stage_reading_stream'));
    expect(bar, findsOneWidget);
    expect(stream, findsNothing);
    expect(find.byKey(const Key('vela_desktop_rail')), findsNothing);
    expect(find.byType(TrackerHudStrip), findsNothing);
    expect(stage.cardBridge.getState()['presentation'], 'immersive');
    await tester.pumpAndSettle();
    final mount = args('mount').single;
    expect(mount['visible'], isFalse);
    expect(mount['backgroundArgb'], 0xff090d19);
    expect(mount['html'], contains('api.story = Object.freeze'));
    expect(mount['y'], greaterThanOrEqualTo(tester.getRect(bar).bottom));
    expect(mount['width'], 1320);
    expect(args('setBounds').where((b) => b['visible'] == true), isEmpty);
    await emit('onPageFinished', mount['instanceId'] as int);
    expect(args('setBounds').last['visible'], isTrue);
    expect(args('evalJs').last['script'], contains('velaria:story-change'));
    Future<void> tap(String id) async {
      await tester.tap(find.byKey(Key(id)));
      await tester.pumpAndSettle();
    }

    await tap('vela_immersive_branches');
    expect(stage.backstageTabIndex, kBackstageBranchesTabIndex);
    expect(find.byKey(const Key('vela_backstage_drawer')), findsOneWidget);
    expect(args('setBounds').last['visible'], isFalse);
    final before = args('evalJs').length;
    await stage.sendMessage('落雪');
    await tester.pumpAndSettle();
    expect(
      args('evalJs')
          .skip(before)
          .where((e) => (e['script'] as String).contains('velaria:story-')),
      isEmpty,
    );
    Navigator.of(tester.element(find.byKey(const Key('vela_backstage_drawer'))))
        .pop();
    await tester.pumpAndSettle();
    expect(args('setBounds').last['visible'], isTrue);
    expect(args('evalJs').last['script'], contains('落雪'));
    await tap('vela_immersive_classic');
    expect(stream, findsOneWidget);
    expect(find.byKey(const Key('vela_desktop_rail')), findsOneWidget);
    expect(find.byType(TrackerHudStrip), findsNothing);
    expect(find.byKey(const Key('vela_stage_game_card_band')), findsNothing);
    final main = stage.activeStage!.activeBranchId;
    await stage.branchFromPassage(stage.activeStage!.passages.first.id, '支线');
    expect(stage.activeStage!.activeBranchId, isNot(main));
    expect(stage.immersiveActive, isFalse);
    await stage.switchBranch(main);
    expect(stage.immersiveActive, isFalse);
    await tester.pumpAndSettle();
    await tap('vela_stage_enter_immersive');
    expect(bar, findsOneWidget);
    expect(stage.immersiveActive, isTrue);
    await page.settingsController.setSafeMode(true);
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    expect(find.byType(TrackerHudStrip), findsOneWidget);
    await page.settingsController.setSafeMode(false);
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    await tap('vela_immersive_classic');
    await stage.openSession(native.session.id);
    await tester.pumpAndSettle();
    expect(stage.immersiveActive, isFalse);
    expect(find.byType(TrackerHudStrip), findsOneWidget);
    await stage.openSession(immersive.session.id);
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    tester.view.physicalSize = const Size(340, 740);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(bar).bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(MicroFrontendCardHost)).top),
    );
    await tap('vela_immersive_classic');
    await tap('vela_stage_enter_immersive');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  desktopTest('Wave C2 原生导演预审遮挡并恢复沉浸子窗，确认后续写', (tester) async {
    tester.view.physicalSize = const Size(1160, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final gateway = DemoVelariaGateway();
    addTearDown(gateway.dispose);
    await gateway.setSafeMode(false);
    await gateway.saveNarrativePolicy(
      const NarrativePolicyVm(enableDirector: true),
    );
    await gateway.updateStageToggles(
      'sess_wugang_1',
      enableDirector: true,
      directorPreview: true,
    );
    await tester.pumpWidget(VelaApp(gateway: gateway, openLatestOnStart: true));
    await tester.pumpAndSettle();
    final stage = tester
        .widget<StagePage>(find.byType(StagePage))
        .stageController;
    stage.setImmersiveViewMode(true);
    await tester.pumpAndSettle();
    final id = args('mount').single['instanceId'] as int;
    await emit('onPageFinished', id);
    await emit('onMessage', id, {
      'message': '{"type":"scenarioCall","id":"start","method":"story.send","params":{"text":"读信"}}',
    });
    await tester.pumpAndSettle();
    expect(stage.pendingDirectorPreview?.content, '读信');
    expect(args('setBounds').last['visible'], isFalse);
    expect(find.byKey(const Key('vela_director_preview_card')), findsOneWidget);
    final confirm = find.byKey(const Key('vela_director_preview_confirm_btn'));
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(stage.pendingDirectorPreview, isNull);
    expect(stage.activeStage!.passages.any((p) => p.content == '读信'), isTrue);
    expect(args('setBounds').last['visible'], isTrue);
    expect(args('mount'), hasLength(1));
    await emit('onMessage', id, {
      'message':
          '{"type":"scenarioCall","id":"branch","method":"story.openBranches"}',
    });
    await tester.pumpAndSettle();
    expect(stage.backstageTabIndex, kBackstageBranchesTabIndex);
    expect(find.byKey(const Key('vela_backstage_drawer')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  desktopTest('挂载、合并几何变化、主题与状态推送、切域及嵌套遮挡恢复', (tester) async {
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    final mount = args('mount').single;
    final id = mount['instanceId'] as int;
    expect(mount['visible'], isTrue);
    expect(
      mount['cspHeader'],
      buildVelariaCardCspHeader(includeFrameAncestors: true),
    );
    expect(mount['html'], contains('velaria-bridge-shim'));
    await emit('onPageFinished', id);
    expect(args('evalJs').length, 2);
    bridge.updateState({});
    expect(args('evalJs').length, 2);
    await tester.pumpWidget(panel(offset: 15));
    await tester.pump();
    expect(args('setBounds').single['x'], 15);
    await tester.pumpWidget(panel(enabled: false));
    expect(args('setBounds').last['visible'], isFalse);
    bridge.updateState({'count': 9});
    expect(args('evalJs').length, 2);
    final release = VelariaDesktopWebViewCoordinator.instance.suppress();
    final second = VelariaDesktopWebViewCoordinator.instance.suppress();
    await tester.pumpWidget(panel(offset: 20));
    release();
    release();
    await tester.pump();
    expect(args('setBounds').length, 2);
    second();
    await tester.pump();
    expect(args('setBounds').last, containsPair('visible', true));
    expect(args('setBounds').last['x'], 20);
    expect(args('evalJs').last['script'], contains(r'\"count\":9'));
    await tester.pumpWidget(panel(theme: VelaTheme.workshopDark));
    await tester.pumpAndSettle();
    expect(args('setBackground').last['instanceId'], id);
    expect(args('mount').length, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(args('unmount').single['instanceId'], id);
  });

  desktopTest('隐藏时拒绝新动作与副作用请求，保留在途结果和只读查询，恢复后正常受理', (tester) async {
    final sent = <String>[];
    final pending = Completer<Object?>();
    final requests = <String>[];
    bridge.dispose();
    bridge = VelariaCardBridgeController(
      onSendAction: sent.add,
      onDispatchRequest: (request) async {
        final type = (request[request['type']] as Map)['type'] as String;
        requests.add(type);
        return type == 'first' ? pending.future : 'ok';
      },
    );
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    final id = args('mount').single['instanceId'] as int;
    Future<void> message(Map<String, Object?> data) =>
        emit('onMessage', id, {'message': jsonEncode(data)});
    Future<void> dispatch(String type, String method) => message({
      'type': 'dispatch',
      'id': method,
      'request': {
        'type': type,
        type: {'type': method},
      },
    });
    const action = {'type': 'sendAction', 'text': '继续'};
    final first = dispatch('command', 'first');
    await tester.pump();
    final release = VelariaDesktopWebViewCoordinator.instance.suppress();
    await message(action);
    expect(bridge.actionError, contains('不在前台'));
    expect(args('evalJs').last['script'], contains('velaria:action'));
    expect(args('evalJs').last['script'], contains('"ok":false'));
    for (final (kind, name) in [
      ('command', 'upload_asset'),
      ('query', 'recall_x_ray'),
    ]) {
      await dispatch(kind, name);
      expect(args('evalJs').last['script'], contains('"$name", false'));
      expect(args('evalJs').last['script'], contains('不在前台'));
    }
    await dispatch('query', 'status');
    expect(requests, ['first', 'status']);
    pending.complete(42);
    await first;
    expect(args('evalJs').last['script'], contains('"first", true, 42'));
    release();
    await tester.pumpWidget(panel(enabled: false));
    await message(action);
    expect(sent, isEmpty);
    expect(bridge.actionHistory, isEmpty);
    await tester.pumpWidget(panel());
    await message(action);
    expect(sent, ['继续']);
    expect(bridge.actionError, isNull);
    await dispatch('command', 'upload_asset');
    expect(requests.last, 'upload_asset');
    expect(args('mount'), hasLength(1));
  });

  desktopTest('提示、撤销和任务胶囊不遮挡舞台，仅展开遮罩时隐藏', (tester) async {
    tester.view.physicalSize = const Size(1320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final gateway = DemoVelariaGateway();
    await gateway.setSafeMode(false);
    addTearDown(gateway.dispose);
    await tester.pumpWidget(VelaApp(gateway: gateway, openLatestOnStart: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vela_micro_frontend_toggle')));
    await tester.pumpAndSettle();
    final shell = tester
        .widget<StagePage>(find.byType(StagePage))
        .shellController;
    shell.showNotice('提示');
    await tester.pump();
    shell.showUndo(message: '撤销', onUndo: () {});
    await tester.pump();
    shell.syncTasks(const [
      ActiveTask(kind: TaskKind.chat, label: '生成', taskId: 'task'),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(args('setBounds').where((e) => e['visible'] == false), isEmpty);
    await tester.tap(find.byKey(const Key('vela_dynamic_island_pill')));
    await tester.pump();
    expect(args('setBounds').last['visible'], isFalse);
    shell.syncTasks(const []);
    await tester.pumpAndSettle();
    expect(args('setBounds').last['visible'], isTrue);
    expect(args('mount'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  desktopTest('弹窗进出场都隐藏原生窗口，结束后复用原实例', (tester) async {
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(VelariaDesktopWebView));
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('遮挡')),
      ),
    );
    await tester.pump();
    expect(args('setBounds').single['visible'], isFalse);
    await emit('onMessage', args('mount').single['instanceId'] as int, {
      'message': '{"type":"sendAction","text":"遮挡中"}',
    });
    expect(bridge.actionError, contains('不在前台'));
    expect(bridge.actionHistory, isEmpty);
    await tester.pumpAndSettle();
    Navigator.of(context).pop();
    await tester.pump(const Duration(milliseconds: 40));
    expect(args('setBounds').last['visible'], isFalse);
    await tester.pumpAndSettle();
    expect(args('setBounds').last['visible'], isTrue);
    expect(args('mount').length, 1);
    expect(args('unmount'), isEmpty);
  });

  desktopTest('贴图请求拒绝未知 ID、过期实例与切换后迟到的字节', (tester) async {
    final texture = 'a' * 64;
    final pending = Completer<MicroImage?>();
    var reads = 0;
    bridge.dispose();
    bridge = VelariaCardBridgeController(
      assetAccess: MicroAssetAccess(
        allowedAssetIds: () => {texture},
        read: (id) {
          reads++;
          return pending.future;
        },
      ),
    );
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    final first = args('mount').single;
    final nonce = first['mountNonce'] as String;
    expect(nonce, matches(r'^[0-9a-f]{32}$'));
    expect(first['html'], contains('velaria-app://local/asset/$nonce/'));
    Future<Object?> resolve(int instance, String id) async {
      Object? value;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('resolveAsset', {'instanceId': instance, 'assetId': id}),
        ),
        (reply) {
          value = channel.codec.decodeEnvelope(reply!);
        },
      );
      return value;
    }

    final id = first['instanceId'] as int;
    expect(await resolve(id - 1, texture), isNull);
    expect(await resolve(id, 'b' * 64), isNull);
    expect(reads, 0);
    final lateReply = resolve(id, texture);
    await tester.pump();
    expect(reads, 1);
    await tester.pumpWidget(panel(html: '<main>next</main>'));
    await tester.pumpAndSettle();
    pending.complete((mimeType: 'image/png', bytes: Uint8List.fromList([42])));
    expect(await lateReply, isNull);
    final next = args('mount').last['instanceId'] as int;
    expect(await resolve(next, texture), {
      'mimeType': 'image/png',
      'bytes': [42],
    });
    await tester.pumpWidget(const SizedBox.shrink());
    expect(await resolve(next, texture), isNull);
    expect(reads, 2);
  });

  desktopTest('旧实例回调与迟到的异步 dispatch 不污染新页面，崩溃回退', (tester) async {
    final reply = Completer<Object?>();
    bridge.dispose();
    bridge = VelariaCardBridgeController(
      onDispatchRequest: (_) => reply.future,
    );
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    final old = args('mount').single['instanceId'] as int;
    final pending = emit('onMessage', old, {
      'message': '{"type":"dispatch","id":"old","request":{}}',
    });
    await tester.pump();
    await tester.pumpWidget(panel(html: '<main>new</main>'));
    await tester.pumpAndSettle();
    final id = args('mount').last['instanceId'] as int;
    expect(id, isNot(old));
    expect(args('unmount').single['instanceId'], old);
    reply.complete(42);
    await pending;
    await emit('onPageFinished', old);
    await emit('onLoadError', old, {'reason': 'old'});
    const message = {'message': '{"type":"sendAction","text":"行动"}'};
    await emit('onMessage', old, message);
    expect(bridge.lastDispatchedAction, isNull);
    expect(args('evalJs'), isEmpty);
    await emit('onMessage', id, message);
    expect(bridge.lastDispatchedAction, '行动');
    await emit('onLoadError', id, {'reason': '网页进程终止'});
    await tester.pumpAndSettle();
    expect(find.textContaining('网页进程终止'), findsOneWidget);
    expect(args('unmount').last['instanceId'], id);
  });

  desktopTest('舞台卡固定于正文上方，大屏展开接管单个宿主，窄窗口 HUD 内滚', (tester) async {
    tester.view.physicalSize = const Size(1320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final gateway = DemoVelariaGateway();
    await gateway.setSafeMode(false);
    addTearDown(gateway.dispose);
    await tester.pumpWidget(VelaApp(gateway: gateway, openLatestOnStart: true));
    await tester.pumpAndSettle();
    Future<void> tap(String key) async {
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await tap('vela_micro_frontend_toggle');
    final host = find.byType(MicroFrontendCardHost);
    final stream = find.byKey(const Key('vela_stage_reading_stream'));
    final first = tester.getRect(host);
    expect(first.height, kVelariaInlineCardDefaultHeight);
    expect(first.bottom, lessThanOrEqualTo(tester.getRect(stream).top));
    await tester.drag(stream, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(tester.getRect(host), first);
    expect(args('mount').single['height'], first.height);
    await tap('vela_stage_interactive_panel_btn');
    final full = find.descendant(
      of: find.byKey(const Key('vela_stage_full_card')),
      matching: host,
    );
    expect(tester.getSize(full).height, greaterThan(first.height * 2));
    expect(tester.getSize(full).width, greaterThan(first.width));
    expect(
      args('unmount').single['instanceId'],
      args('mount').first['instanceId'],
    );
    expect(args('mount').length, 2);
    Navigator.of(tester.element(full)).pop();
    await tester.pumpAndSettle();
    expect(tester.getRect(host), first);
    expect(args('mount').length, 3);
    tester.view.physicalSize = const Size(560, 680);
    await tester.pumpAndSettle();
    await tap('vela_stage_mobile_hud_toggle');
    expect(
      find.ancestor(of: host, matching: find.byType(Scrollable)),
      findsNothing,
    );
    expect(
      tester.widget<MicroFrontendCardHost>(host).height,
      tester.getSize(host).height,
    );
    expect(args('mount').last['height'], tester.getSize(host).height);
    expect(args('mount').length - args('unmount').length, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(args('mount').length, args('unmount').length);
  });

  desktopTest('宽屏固定矩形槽不在滚动列表中，抽屉接管后再归还单实例', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final gateway = DemoVelariaGateway();
    await gateway.setSafeMode(false);
    addTearDown(gateway.dispose);
    final shell = AppShellController(gateway: gateway);
    addTearDown(shell.dispose);
    final settings = SettingsController(gateway: gateway, shell: shell);
    addTearDown(settings.dispose);
    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(VelariaDesktopWebView));
    unawaited(
      showExtensionSlotSheet(
        context: context,
        settingsController: settings,
        extensions: const [
          ExtensionPackVm(id: 'one', name: '测试', entryHtml: '<canvas/>'),
        ],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    expect(args('mount').length, 1);
    await tester.pumpAndSettle();
    final host = find.descendant(
      of: find.byKey(const Key('vela_extension_slot_sheet')),
      matching: find.byType(MicroFrontendCardHost),
    );
    expect(tester.widget<MicroFrontendCardHost>(host).height, greaterThan(300));
    expect(
      find.ancestor(of: host, matching: find.byType(ListView)),
      findsNothing,
    );
    expect(args('mount').last['height'], tester.getSize(host).height);
    expect(args('mount').length, 2);
    expect(
      args('unmount').single['instanceId'],
      args('mount').first['instanceId'],
    );
    Navigator.of(context).pop();
    await tester.pumpAndSettle();
    expect(args('mount').length, 3);
    expect(args('unmount').length, 2);
  });

  desktopTest('桌面代理 resolveRemoteMedia 校验多级路径、安全模式、无图床与切会话轮换 nonce', (
    tester,
  ) async {
    final webp = Uint8List.fromList([
      0x52, 0x49, 0x46, 0x46, 0x04, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50,
    ]);
    final pending = Completer<MicroImage?>();
    final callsLog = <(String, String)>[];

    Future<Object?> resolveRemote(int instance, String relPath) async {
      Object? value;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('resolveRemoteMedia', {
            'instanceId': instance,
            'relPath': relPath,
          }),
        ),
        (reply) {
          value = channel.codec.decodeEnvelope(reply!);
        },
      );
      return value;
    }

    Widget scenarioPanel({
      required VelariaCardBridgeController controller,
      required bool hasOrigins,
      bool safeMode = false,
      bool enableDispatchApi = false,
    }) => MaterialApp(
      navigatorObservers: [observer],
      theme: buildVelaThemeData(VelaTheme.stageLight),
      home: Scaffold(
        body: MicroFrontendCardHost(
          htmlSource: '<main/>',
          bridge: controller,
          enableDispatchApi: enableDispatchApi,
          hasRemoteMediaOrigins: hasOrigins,
          safeMode: safeMode,
          remoteMediaReader: (sid, rel) {
            callsLog.add((sid, rel));
            if (rel == 'v1/slow.webp') return pending.future;
            if (rel == 'v1/portraits/test.webp' || rel == '立绘/星穹 岚.webp') {
              return Future.value((mimeType: 'image/webp', bytes: webp));
            }
            if (rel == 'v1/evil.svg') {
              return Future.value((
                mimeType: 'image/svg+xml',
                bytes: Uint8List.fromList([60, 62]),
              ));
            }
            if (rel == 'v1/evil.webm') {
              return Future.value((mimeType: 'audio/webm', bytes: webp));
            }
            if (rel == 'v1/evil.html') {
              return Future.value((
                mimeType: 'text/html',
                bytes: Uint8List.fromList([60, 62]),
              ));
            }
            return Future.value(null);
          },
          platformWebViewBuilder: resolveVelariaPlatformWebViewBuilder(),
        ),
      ),
    );

    final b = VelariaCardBridgeController(initialSessionId: 's1');
    addTearDown(b.dispose);
    await tester.pumpWidget(scenarioPanel(controller: b, hasOrigins: true));
    await tester.pumpAndSettle();

    final firstMount = args('mount').single;
    final firstId = firstMount['instanceId'] as int;
    final firstNonce = firstMount['mountNonce'] as String;
    expect(firstMount['html'], contains('velaria-app://local/remote/$firstNonce'));
    expect(firstMount['cspHeader'], contains("img-src 'self' data: blob:"));

    // 正常多级路径与百分号编码中文路径单次解码命中
    expect(await resolveRemote(firstId, 'v1/portraits/test.webp'), {
      'mimeType': 'image/webp',
      'bytes': webp,
    });
    expect(
      await resolveRemote(
        firstId,
        '%E7%AB%8B%E7%BB%98/%E6%98%9F%E7%A9%B9%20%E5%B2%9A.webp',
      ),
      {'mimeType': 'image/webp', 'bytes': webp},
    );
    expect(callsLog.last, ('s1', '立绘/星穹 岚.webp'));
    // 非法路径、错实例、越权 MIME（含 SVG/WebM）均返回 null
    expect(await resolveRemote(firstId - 1, 'v1/portraits/test.webp'), isNull);
    expect(await resolveRemote(firstId, 'v1/../secret.webp'), isNull);
    expect(await resolveRemote(firstId, 'v1/a%2Fb.webp'), isNull);
    expect(await resolveRemote(firstId, 'v1/evil.svg'), isNull);
    expect(await resolveRemote(firstId, 'v1/evil.webm'), isNull);
    expect(await resolveRemote(firstId, 'v1/evil.html'), isNull);

    // 在途请求期间切换会话 -> 轮换 mountNonce，旧迟到结果返回 null
    final inFlight = resolveRemote(firstId, 'v1/slow.webp');
    await tester.pump();
    b.resetForSession(sessionId: 's2');
    await tester.pumpWidget(scenarioPanel(controller: b, hasOrigins: true));
    await tester.pumpAndSettle();
    pending.complete((mimeType: 'image/webp', bytes: webp));
    expect(await inFlight, isNull);

    final secondMount = args('mount').last;
    final secondNonce = secondMount['mountNonce'] as String;
    expect(secondNonce, isNot(firstNonce));
    expect(secondMount['html'], contains('velaria-app://local/remote/$secondNonce'));

    // 安全模式 / 无 mediaOrigins / 扩展模式均拒绝 remoteMedia 且不注入 remoteBaseUrl
    await tester.pumpWidget(
      scenarioPanel(controller: b, hasOrigins: true, safeMode: true),
    );
    await tester.pumpAndSettle();
    final safeMount = args('mount').last;
    expect(safeMount['html'], contains('var _remoteBaseUrl = "";'));
    expect(
      await resolveRemote(safeMount['instanceId'] as int, 'v1/portraits/test.webp'),
      isNull,
    );

    await tester.pumpWidget(
      scenarioPanel(controller: b, hasOrigins: false),
    );
    await tester.pumpAndSettle();
    final offlineMount = args('mount').last;
    expect(offlineMount['html'], contains('var _remoteBaseUrl = "";'));
    expect(
      await resolveRemote(offlineMount['instanceId'] as int, 'v1/portraits/test.webp'),
      isNull,
    );

    await tester.pumpWidget(
      scenarioPanel(
        controller: b,
        hasOrigins: true,
        enableDispatchApi: true,
      ),
    );
    await tester.pumpAndSettle();
    final extMount = args('mount').last;
    expect(extMount['html'], isNot(contains('remoteAssetUrl')));
    expect(
      await resolveRemote(extMount['instanceId'] as int, 'v1/portraits/test.webp'),
      isNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('内联卡片自适应高度解析与上下界约束准确无溢出', () {
    expect(
      resolveVelariaAdaptiveWebViewHeight(
        measuredHeight: null,
        minHeight: kVelariaInlineCardMinHeight,
        maxHeight: kVelariaInlineCardMaxHeight,
        initialHeight: kVelariaInlineCardDefaultHeight,
      ),
      156.0,
    );
    expect(
      resolveVelariaAdaptiveWebViewHeight(
        measuredHeight: 60.0,
        minHeight: kVelariaInlineCardMinHeight,
        maxHeight: kVelariaInlineCardMaxHeight,
        initialHeight: kVelariaInlineCardDefaultHeight,
      ),
      kVelariaInlineCardMinHeight,
    );
    expect(
      resolveVelariaAdaptiveWebViewHeight(
        measuredHeight: 118.0,
        minHeight: kVelariaInlineCardMinHeight,
        maxHeight: kVelariaInlineCardMaxHeight,
        initialHeight: kVelariaInlineCardDefaultHeight,
      ),
      118.0,
    );
    expect(
      resolveVelariaAdaptiveWebViewHeight(
        measuredHeight: 280.0,
        minHeight: kVelariaInlineCardMinHeight,
        maxHeight: kVelariaInlineCardMaxHeight,
        initialHeight: kVelariaInlineCardDefaultHeight,
      ),
      280.0,
    );
    expect(
      resolveVelariaAdaptiveWebViewHeight(
        measuredHeight: 540.0,
        minHeight: kVelariaInlineCardMinHeight,
        maxHeight: kVelariaInlineCardMaxHeight,
        initialHeight: kVelariaInlineCardDefaultHeight,
      ),
      kVelariaInlineCardMaxHeight,
    );
    // 窗口极矮时安全受限于父约束且不抛异常
    expect(
      resolveVelariaAdaptiveWebViewHeight(
        measuredHeight: 280.0,
        minHeight: kVelariaInlineCardMinHeight,
        maxHeight: kVelariaInlineCardMaxHeight,
        initialHeight: kVelariaInlineCardDefaultHeight,
        maxConstraint: 120.0,
      ),
      120.0,
    );
    expect(
      resolveVelariaAdaptiveWebViewHeight(
        measuredHeight: 150.0,
        minHeight: kVelariaInlineCardMinHeight,
        maxHeight: kVelariaInlineCardMaxHeight,
        initialHeight: kVelariaInlineCardDefaultHeight,
        maxConstraint: 80.0,
      ),
      80.0,
    );

    expect(
      tryParseVelariaResizeMessage('{"type":"__velariaResize","height":124}'),
      (handled: true, height: 124.0),
    );
    expect(
      tryParseVelariaResizeMessage('{"type":"__velariaResize","height":-5}'),
      (handled: true, height: null),
    );
    expect(
      tryParseVelariaResizeMessage('{"type":"__velariaResize","height":"NaN"}'),
      (handled: true, height: null),
    );
    expect(
      tryParseVelariaResizeMessage('{"type":"sendAction","text":"hi"}'),
      (handled: false, height: null),
    );
  });

  desktopTest('舞台内联互动卡片默认紧凑高度并按 __velariaResize 平滑自适应上下界且零溢出', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final gateway = DemoVelariaGateway();
    await gateway.setSafeMode(false);
    addTearDown(gateway.dispose);

    await tester.pumpWidget(VelaApp(gateway: gateway, openLatestOnStart: true));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('vela_micro_frontend_toggle')));
    await tester.pumpAndSettle();

    final host = find.byType(MicroFrontendCardHost);
    final stream = find.byKey(const Key('vela_stage_reading_stream'));
    final mount = args('mount').single;
    final id = mount['instanceId'] as int;

    // 1. 首次默认紧凑高度 156px（绝不再预留 ~320px 空白），并已注入 ResizeObserver 上报脚本
    expect(tester.getSize(host).height, kVelariaInlineCardDefaultHeight);
    expect(mount['height'], kVelariaInlineCardDefaultHeight);
    expect(mount['html'], contains('__velariaResize'));
    expect(mount['html'], contains('ResizeObserver'));
    expect(mount['html'], contains('_scheduleReportHeight(true)'));

    // 2. 页面就绪前的 __velariaResize 被静默吞掉，不影响高度也不泄露到桥动作
    await emit('onMessage', id, {
      'message': '{"type":"__velariaResize","height":340}',
    });
    await tester.pumpAndSettle();
    expect(tester.getSize(host).height, kVelariaInlineCardDefaultHeight);

    // 3. 页面就绪后，紧凑内联栏上报 118px -> 容器平滑贴合至 118px，正文区紧随其下无大块留白
    await emit('onPageFinished', id);
    await emit('onMessage', id, {
      'message': '{"type":"__velariaResize","height":118}',
    });
    await tester.pumpAndSettle();
    expect(tester.getSize(host).height, 118.0);
    expect(args('setBounds').last['height'], 118.0);
    expect(
      tester.getRect(host).bottom,
      lessThanOrEqualTo(tester.getRect(stream).top),
    );

    // 4. 极矮内容上报 52px -> 守住下界 100px
    await emit('onMessage', id, {
      'message': '{"type":"__velariaResize","height":52}',
    });
    await tester.pumpAndSettle();
    expect(tester.getSize(host).height, kVelariaInlineCardMinHeight);
    expect(args('setBounds').last['height'], kVelariaInlineCardMinHeight);

    // 5. 真正高卡片上报 290px -> 平滑展开至 290px，不裁切
    await emit('onMessage', id, {
      'message': '{"type":"__velariaResize","height":290}',
    });
    await tester.pumpAndSettle();
    expect(tester.getSize(host).height, 290.0);
    expect(args('setBounds').last['height'], 290.0);

    // 6. 超高卡片上报 560px -> 限高上界 380px 并交由内部滚动
    await emit('onMessage', id, {
      'message': '{"type":"__velariaResize","height":560}',
    });
    await tester.pumpAndSettle();
    expect(tester.getSize(host).height, kVelariaInlineCardMaxHeight);
    expect(args('setBounds').last['height'], kVelariaInlineCardMaxHeight);

    // 7. 非法高度不破坏当前高度
    await emit('onMessage', id, {
      'message': '{"type":"__velariaResize","height":"NaN"}',
    });
    await emit('onMessage', id, {
      'message': '{"type":"__velariaResize","height":-20}',
    });
    await tester.pumpAndSettle();
    expect(tester.getSize(host).height, kVelariaInlineCardMaxHeight);

    // 8. 窗口压矮至 600px -> 自动收敛至窗口可用上限 120px 且零溢出
    tester.view.physicalSize = const Size(1320, 600);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(host).height, 120.0);
    expect(args('setBounds').last['height'], 120.0);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
