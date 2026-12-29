import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/app.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/micro_frontend_bridge.dart';

class _RecordingGateway extends DemoVelariaGateway {
  final received = <Map<String, Object?>>[];

  @override
  Future<Object?> dispatchRawRequest(Map<String, Object?> request) {
    received.add(request);
    if (request['query'] case {'type': 'get_plugin_kv' || 'list_plugin_kv'}) {
      return Future.value('own');
    }
    return super.dispatchRawRequest(request);
  }
}

void main() {
  testWidgets('编辑模型时凭据留空保留，改名须重填，清除后不再提交', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final gateway = DemoVelariaGateway();
    addTearDown(gateway.dispose);
    final llm = (await gateway.listProviders()).firstWhere(
      (p) => p.kind == ProviderKind.llm,
    );
    const headers = {'Authorization': '[redacted]'};
    await gateway.saveProvider(llm.copyWith(extraHeaders: headers));
    await tester.pumpWidget(VelaApp(gateway: gateway));
    await tester.pumpAndSettle();
    for (final key in [
      'vela_nav_settings',
      'vela_llm_edit_${llm.id}',
      'vela_llm_custom_params_toggle',
    ]) {
      final button = find.byKey(Key(key));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }
    expect(find.text('[redacted]'), findsNothing);
    expect(find.textContaining('留空保持不变'), findsOneWidget);
    final name = find.byKey(const Key('vela_llm_header_name_0'));
    final value = find.byKey(const Key('vela_llm_header_value_0'));
    expect(tester.widget<TextField>(value).controller!.text, isEmpty);
    expect(tester.widget<TextField>(value).obscureText, isTrue);
    final save = find.byKey(const Key('vela_provider_save_confirm'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(save, findsNothing);
    expect(
      (await gateway.listProviders())
          .firstWhere((p) => p.id == llm.id)
          .extraHeaders,
      headers,
    );
    Future<void> edit() async {
      for (final key in [
        'vela_llm_edit_${llm.id}',
        'vela_llm_custom_params_toggle',
      ]) {
        final button = find.byKey(Key(key));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }
    }

    Future<void> submit() async {
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
    }

    await edit();
    await tester.enterText(name, 'X-Title');
    await submit();
    expect(find.textContaining('请填写新值或清除该行'), findsOneWidget);
    expect(find.text('[redacted]'), findsNothing);
    await tester.enterText(value, 'visible');
    await submit();
    expect(
      (await gateway.listProviders())
          .firstWhere((p) => p.id == llm.id)
          .extraHeaders,
      {'X-Title': 'visible'},
    );
    await edit();
    final remove = find.byKey(const Key('vela_llm_header_remove_0'));
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await submit();
    expect(
      (await gateway.listProviders())
          .firstWhere((p) => p.id == llm.id)
          .extraHeaders,
      isEmpty,
    );
  });

  group('Wave 6B 套件 1：LlmProfile 自定义请求头与附加 JSON 参数', () {
    testWidgets('文本模型编辑页支持动态增删请求头、JSON 校验保草稿与完整保存往返', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gateway = DemoVelariaGateway();
      addTearDown(gateway.dispose);

      await tester.pumpWidget(VelaApp(gateway: gateway));
      await tester.pumpAndSettle();

      // 进入设置 → 模型与媒体，打开第一条 LLM 的编辑弹窗
      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();

      final llm = (await gateway.listProviders()).firstWhere(
        (p) => p.kind == ProviderKind.llm,
      );
      await tester.tap(find.byKey(Key('vela_llm_edit_${llm.id}')));
      await tester.pumpAndSettle();

      // 折叠胶囊默认收起
      final toggle = find.byKey(const Key('vela_llm_custom_params_toggle'));
      expect(toggle, findsOneWidget);
      expect(find.byKey(const Key('vela_llm_extra_body_field')), findsNothing);

      // 展开「自定义请求头与附加参数」
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      // 动态添加 3 行请求头并删除其中 1 行，保留 2 个请求头
      final addHeaderBtn = find.byKey(const Key('vela_llm_add_header_btn'));
      await tester.ensureVisible(addHeaderBtn);
      await tester.tap(addHeaderBtn);
      await tester.pumpAndSettle();
      await tester.tap(addHeaderBtn);
      await tester.pumpAndSettle();
      await tester.tap(addHeaderBtn);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('vela_llm_header_name_0')),
        'HTTP-Referer',
      );
      await tester.enterText(
        find.byKey(const Key('vela_llm_header_value_0')),
        'https://velaria.local',
      );
      await tester.enterText(
        find.byKey(const Key('vela_llm_header_name_1')),
        'X-Temp-Remove',
      );
      await tester.enterText(
        find.byKey(const Key('vela_llm_header_value_1')),
        'drop-me',
      );
      await tester.enterText(
        find.byKey(const Key('vela_llm_header_name_2')),
        'X-Title',
      );
      await tester.enterText(
        find.byKey(const Key('vela_llm_header_value_2')),
        'Velaria Studio',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_llm_header_remove_1')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 删除中间请求头行后继续编辑剩余行，验证控制器不会因过早 dispose 抛断言异常
      await tester.enterText(
        find.byKey(const Key('vela_llm_header_value_1')),
        'Velaria Studio v2',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 填入非法 JSON（非对象）-> 本地拦截、显示行内错误并保留用户输入
      final extraBodyField = find.byKey(const Key('vela_llm_extra_body_field'));
      await tester.ensureVisible(extraBodyField);
      await tester.enterText(extraBodyField, '[1, 2, 3]');
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('vela_llm_extra_body_error')),
        findsOneWidget,
      );

      final saveBtn = find.byKey(const Key('vela_provider_save_confirm'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      // 弹窗未关闭且用户输入完整保留
      expect(find.byKey(const Key('vela_provider_save_error')), findsOneWidget);
      expect(find.text('[1, 2, 3]'), findsOneWidget);
      expect(find.text('HTTP-Referer'), findsOneWidget);

      // 修正为合法 JSON 对象并保存
      const validJson = '{"min_p": 0.05, "repetition_penalty": 1.08}';
      await tester.ensureVisible(extraBodyField);
      await tester.enterText(extraBodyField, validJson);
      await tester.pumpAndSettle();

      // 验证折叠摘要实时更新为 2 个请求头 · 已设 JSON
      expect(find.textContaining('2 个请求头 · 已设 JSON'), findsOneWidget);

      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      // 校验网关持久化往返
      final reloaded = (await gateway.listProviders()).firstWhere(
        (p) => p.id == llm.id,
      );
      expect(reloaded.extraHeaders, <String, String>{
        'HTTP-Referer': 'https://velaria.local',
        'X-Title': 'Velaria Studio v2',
      });
      expect(reloaded.extraBodyJson, validJson);

      // 再次打开编辑弹窗验证回填与折叠摘要
      await tester.tap(find.byKey(Key('vela_llm_edit_${llm.id}')));
      await tester.pumpAndSettle();
      expect(find.text('自定义请求头与附加参数 · 2 个请求头 · 已设 JSON'), findsOneWidget);
    });
  });

  group('Wave 6B 套件 2：开放界面扩展槽与 window.Velaria.dispatch 桥', () {
    test(
      'buildSandboxedCardHtml 仅在扩展模式注入 dispatch Promise 桥，且异步桥双向回调正常',
      () async {
        final cardHtml = buildSandboxedCardHtml(
          rawHtml: '<div>B层卡</div>',
          theme: VelaTheme.stageLight,
        );
        expect(cardHtml, isNot(contains('__velariaResolveDispatch')));
        expect(cardHtml, isNot(contains('plugin_kv')));

        final extHtml = buildSandboxedCardHtml(
          rawHtml: '<div>开放扩展</div>',
          theme: VelaTheme.stageLight,
          enableDispatchApi: true,
        );
        expect(extHtml, contains('__velariaResolveDispatch'));
        for (final type in ['get', 'put', 'list', 'delete']) {
          expect(
            extHtml,
            contains("type:'${type}_plugin_kv', pluginId:_state.pluginId"),
          );
        }
        expect(extHtml, contains('dispatch: function(request)'));
        expect(extHtml, contains('Array.isArray(request)'));
        expect(extHtml, contains('Velaria host bridge unavailable'));
        expect(extHtml, contains("connect-src 'self' data: blob:"));

        final evaluatedJs = <String>[];
        final bridge = VelariaCardBridgeController(
          onDispatchRequest: (req) async => <String, Object?>{
            'echoType': req['type'],
            'count': 2,
          },
          onEvaluateJs: evaluatedJs.add,
        );
        addTearDown(bridge.dispose);

        final js = await bridge.handleAsyncBridgeMessage(
          jsonEncode(<String, Object?>{
            'type': 'dispatch',
            'id': 'req_1',
            'request': <String, Object?>{
              'type': 'query',
              'query': <String, Object?>{'type': 'list_sessions'},
            },
          }),
        );
        expect(js, isNotNull);
        expect(js, contains('__velariaResolveDispatch("req_1", true,'));
        expect(js, contains('"count":2'));
        expect(evaluatedJs, hasLength(1));
      },
    );

    test('VelariaCardBridgeController 在异步 dispatch 挂起期间 resetForSession 后，迟到响应不覆写状态且不触发 onEvaluateJs', () async {
      final directCompleter = Completer<Object?>();
      final asyncCompleter = Completer<Object?>();
      final evaluatedJs = <String>[];
      var callIndex = 0;

      final bridge = VelariaCardBridgeController(
        onDispatchRequest: (req) {
          callIndex++;
          return callIndex == 1
              ? directCompleter.future
              : asyncCompleter.future;
        },
        onEvaluateJs: evaluatedJs.add,
      );
      addTearDown(bridge.dispose);

      // 1. 挂起直接调用 dispatchRequest，随后 resetForSession，再完成旧请求
      final pendingDirect = bridge.dispatchRequest(<String, Object?>{
        'type': 'query',
        'query': <String, Object?>{'type': 'list_sessions'},
      });
      expect(bridge.lastDispatchListenable.value?.isPending, isTrue);

      bridge.resetForSession(initialState: const <String, Object?>{'ext': 'B'});
      expect(bridge.lastDispatchListenable.value, isNull);

      directCompleter.complete(<String, Object?>{'stale': true});
      await pendingDirect;
      expect(bridge.lastDispatchListenable.value, isNull);
      expect(evaluatedJs, isEmpty);

      // 2. 挂起 handleAsyncBridgeMessage，随后 resetForSession，再完成旧请求
      final pendingAsync = bridge.handleAsyncBridgeMessage(
        jsonEncode(<String, Object?>{
          'type': 'dispatch',
          'id': 'req_stale',
          'request': <String, Object?>{
            'type': 'query',
            'query': <String, Object?>{'type': 'list_sessions'},
          },
        }),
      );
      expect(bridge.lastDispatchListenable.value?.isPending, isTrue);

      bridge.resetForSession(initialState: const <String, Object?>{'ext': 'C'});
      expect(bridge.lastDispatchListenable.value, isNull);
      expect(evaluatedJs, hasLength(1));
      expect(evaluatedJs.single, contains('req_stale'));
      expect(evaluatedJs.single, contains('false'));
      evaluatedJs.clear();

      asyncCompleter.complete(<String, Object?>{'staleAsync': true});
      final staleJs = await pendingAsync;
      expect(staleJs, isNull);
      expect(bridge.lastDispatchListenable.value, isNull);
      expect(evaluatedJs, isEmpty);
    });

    testWidgets(
      '无启用扩展时舞台与导航栏零占位；载入示例扩展、开关切换、导入导出、SidebarPage/StagePanel 按需浮现与 dispatch 试跑',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gateway = _RecordingGateway();
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          VelaApp(gateway: gateway, openLatestOnStart: true),
        );
        await tester.pumpAndSettle();

        // 1. 初始无启用扩展：左栏与舞台顶栏严格零占位
        expect(find.byKey(const Key('vela_rail_extensions_btn')), findsNothing);
        expect(
          find.byKey(const Key('vela_stage_extensions_btn')),
          findsNothing,
        );

        // 2. 前往设置 → 第 5 子页「扩展与模块」
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_extensionsAndScripts')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_settings_extensions_section')),
          findsOneWidget,
        );
        await Scrollable.ensureVisible(
          tester.element(find.byKey(const Key('vela_plugins_advanced'))),
          alignment: 0.4,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_plugins_advanced')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_ext_empty_hint')), findsOneWidget);

        expect(find.text('安全模式已开启'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_safe_mode')));
        await tester.pumpAndSettle();
        expect(gateway.safeMode, isFalse);
        expect(find.text('安全模式已关闭'), findsOneWidget);

        // 3. 一键载入示例扩展（剧情统计工坊）-> 左栏立即按需浮现扩展入口
        await tester.tap(find.byKey(const Key('vela_ext_load_sample_btn')));
        await tester.pumpAndSettle();

        final exts = await gateway.listExtensions();
        expect(exts, hasLength(1));
        final sampleExt = exts.first;
        expect(sampleExt.name, '剧情统计工坊');
        expect(sampleExt.slot, ExtensionSlotVm.sidebarPage);
        expect(
          find.byKey(const Key('vela_rail_extensions_btn')),
          findsOneWidget,
        );

        // 4. 点开左栏独立扩展页并试跑 window.Velaria.dispatch 查询
        await tester.tap(find.byKey(const Key('vela_rail_extensions_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_extension_slot_sheet')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('vela_ext_run_dispatch_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_ext_dispatch_result')),
          findsOneWidget,
        );
        expect(find.textContaining('雾港书店 · 潮雾来信'), findsWidgets);

        // 关闭侧抽屉
        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();

        // 5. 导出 JSON 校验
        await tester.ensureVisible(
          find.byKey(Key('vela_ext_export_${sampleExt.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_ext_export_${sampleExt.id}')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_ext_export_json_text')),
          findsOneWidget,
        );
        expect(find.textContaining('"slot": "sidebar_page"'), findsOneWidget);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();

        // 6. 关闭示例扩展开关 -> 左栏扩展入口立即消失（零占位）
        await tester.ensureVisible(
          find.byKey(Key('vela_ext_switch_${sampleExt.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_ext_switch_${sampleExt.id}')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_rail_extensions_btn')), findsNothing);

        // 设置页可以查看已停用扩展，但任何写命令都不能到达网关。
        await tester.ensureVisible(
          find.byKey(Key('vela_ext_preview_${sampleExt.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_ext_preview_${sampleExt.id}')));
        await tester.pumpAndSettle();
        expect(find.textContaining('只读预览'), findsOneWidget);
        final preview =
            tester
                    .widget<MicroFrontendCardHost>(
                      find.byType(MicroFrontendCardHost),
                    )
                    .bridge
                as VelariaCardBridgeController;
        expect(
          await preview.dispatchRequest({
            'type': 'query',
            'query': {'type': 'list_sessions'},
          }),
          isA<List>(),
        );
        for (final type in ['get_plugin_kv', 'list_plugin_kv']) {
          expect(
            await preview.dispatchRequest({
              'type': 'query',
              'query': {'type': type, 'pluginId': sampleExt.namespace},
            }),
            'own',
          );
        }
        gateway.received.clear();
        for (final type in [
          'discover_lan_sync_peers',
          'list_web_dav_backups',
          'recall_x_ray',
          'get_plugin_kv',
          'list_plugin_kv',
          'unknown',
        ]) {
          await expectLater(
            preview.dispatchRequest({
              'type': 'query',
              'query': {'type': type, 'pluginId': 'other', 'key': 'key'},
            }),
            throwsFormatException,
          );
          expect(preview.lastDispatchRecord?.error, contains('只读预览'));
        }
        for (final type in ['put_plugin_kv', 'upload_asset', 'request_url']) {
          await expectLater(
            preview.dispatchRequest({
              'type': 'command',
              'command': {'type': type, 'pluginId': sampleExt.namespace},
            }),
            throwsFormatException,
          );
          expect(preview.lastDispatchRecord?.error, contains('只读预览'));
        }
        expect(gateway.received, isEmpty);
        preview.sendAction('离开');
        expect(preview.actionError, contains('停用'));
        expect(preview.actionHistory, isEmpty);
        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();

        // 7. 通过「导入 JSON」导入一个舞台侧面板 (`stage_panel`) 扩展
        await tester.ensureVisible(
          find.byKey(const Key('vela_ext_import_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_ext_import_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_ext_import_json_field')),
          jsonEncode(<String, Object?>{
            'name': '舞台速记板',
            'version': '0.2.0',
            'author': '测试作者',
            'slot': 'stage_panel',
            'enabled': true,
            'entryHtml': '<div>舞台侧面板</div>',
          }),
        );
        await tester.tap(find.byKey(const Key('vela_ext_import_confirm')));
        await tester.pumpAndSettle();

        // 切回舞台 -> 舞台顶部按需浮现「舞台速记板」入口，点开可读取当前舞台状态
        await tester.tap(find.byKey(const Key('vela_nav_stage')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_stage_extensions_btn')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('vela_stage_extensions_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_extension_slot_sheet')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('vela_ext_run_dispatch_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_ext_dispatch_result')),
          findsOneWidget,
        );
        expect(find.textContaining('"floorCount"'), findsWidgets);
      },
    );
  });

  group('Wave 6B 套件 3：本地脚本 Hook 管理与 390px 窄屏零溢出', () {
    testWidgets('Hook 添加、传输方式条件显隐、错误保留表单、编辑、开关与删除完整链路', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gateway = DemoVelariaGateway();
      await gateway.setSafeMode(false);
      addTearDown(gateway.dispose);

      await tester.pumpWidget(VelaApp(gateway: gateway));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('vela_settings_tab_extensionsAndScripts')),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_plugins_advanced')),
        240,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('vela_settings_extensions_section')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_plugins_advanced')));
      await tester.pumpAndSettle();
      // 1. 添加本地命令 Hook：校验条件字段与桌面端提示
      await tester.ensureVisible(find.byKey(const Key('vela_hook_add_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_hook_add_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vela_hook_command_field')), findsOneWidget);
      expect(find.byKey(const Key('vela_hook_args_field')), findsOneWidget);
      expect(find.byKey(const Key('vela_hook_command_hint')), findsOneWidget);
      expect(find.byKey(const Key('vela_hook_url_field')), findsNothing);

      await tester.enterText(
        find.byKey(const Key('vela_hook_name_field')),
        '发包前清洗',
      );
      await tester.enterText(
        find.byKey(const Key('vela_hook_command_field')),
        'python3',
      );
      await tester.enterText(
        find.byKey(const Key('vela_hook_args_field')),
        'scripts/pre.py\n--safe',
      );
      await tester.enterText(
        find.byKey(const Key('vela_hook_timeout_field')),
        '4500',
      );
      await tester.tap(find.byKey(const Key('vela_hook_save_confirm')));
      await tester.pumpAndSettle();

      var hooks = await gateway.listLifecycleHooks();
      expect(hooks, hasLength(1));
      expect(hooks.first.command, 'python3');
      expect(hooks.first.args, <String>['scripts/pre.py', '--safe']);
      expect(hooks.first.timeoutMs, 4500);

      // 2. 添加 HTTP Hook：切换方式后隐藏命令字段、显示 URL 字段，非法 URL 保留表单并报行内错
      await tester.ensureVisible(find.byKey(const Key('vela_hook_add_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_hook_add_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_hook_event_afterLlmReply')));
      await tester.tap(find.byKey(const Key('vela_hook_transport_http')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vela_hook_url_field')), findsOneWidget);
      expect(find.byKey(const Key('vela_hook_command_field')), findsNothing);

      await tester.enterText(
        find.byKey(const Key('vela_hook_name_field')),
        '回复后 Webhook',
      );
      await tester.enterText(
        find.byKey(const Key('vela_hook_url_field')),
        'ftp://invalid-url',
      );
      await tester.tap(find.byKey(const Key('vela_hook_save_confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vela_hook_save_error')), findsOneWidget);
      expect(find.text('ftp://invalid-url'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('vela_hook_url_field')),
        'http://127.0.0.1:8787/hook?mode=fast',
      );
      await tester.enterText(
        find.byKey(const Key('vela_hook_timeout_field')),
        '8000',
      );
      await tester.tap(find.byKey(const Key('vela_hook_save_confirm')));
      await tester.pumpAndSettle();

      hooks = await gateway.listLifecycleHooks();
      expect(hooks, hasLength(2));
      final httpHook = hooks.firstWhere((h) => h.name == '回复后 Webhook');
      expect(httpHook.event, HookEventVm.afterLlmReply);
      expect(httpHook.transport, HookTransportVm.http);
      expect(httpHook.url, 'http://127.0.0.1:8787/hook?mode=fast');
      expect(httpHook.timeoutMs, 8000);

      // 3. 开关切换与编辑、删除
      final switchFinder = find.byKey(Key('vela_hook_switch_${httpHook.id}'));
      await tester.ensureVisible(switchFinder);
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();
      expect(
        (await gateway.listLifecycleHooks())
            .firstWhere((h) => h.id == httpHook.id)
            .enabled,
        isFalse,
      );

      final editBtn = find.byKey(Key('vela_hook_edit_${httpHook.id}'));
      await tester.ensureVisible(editBtn);
      await tester.tap(editBtn);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('vela_hook_name_field')),
        '回复后 Webhook v2',
      );
      await tester.tap(find.byKey(const Key('vela_hook_save_confirm')));
      await tester.pumpAndSettle();
      expect(find.text('回复后 Webhook v2'), findsOneWidget);

      final deleteBtn = find.byKey(Key('vela_hook_delete_${httpHook.id}'));
      await tester.ensureVisible(deleteBtn);
      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_confirm_ok')));
      await tester.pumpAndSettle();
      expect(await gateway.listLifecycleHooks(), hasLength(1));

      // 4. 单个含空格 Hook 参数保存与二次打开回填后仍为单个参数，不被拆成多段
      await tester.ensureVisible(find.byKey(const Key('vela_hook_add_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_hook_add_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('vela_hook_name_field')),
        '含空格路径脚本',
      );
      await tester.enterText(
        find.byKey(const Key('vela_hook_command_field')),
        'python3',
      );
      await tester.enterText(
        find.byKey(const Key('vela_hook_args_field')),
        '/tmp/my scripts/polish hook.py',
      );
      await tester.tap(find.byKey(const Key('vela_hook_save_confirm')));
      await tester.pumpAndSettle();

      hooks = await gateway.listLifecycleHooks();
      final spacedHook = hooks.firstWhere((h) => h.name == '含空格路径脚本');
      expect(spacedHook.args, <String>['/tmp/my scripts/polish hook.py']);

      // 二次打开编辑后不改参数直接保存，参数仍保持单个完整路径
      final spacedEditBtn = find.byKey(Key('vela_hook_edit_${spacedHook.id}'));
      await Scrollable.ensureVisible(
        tester.element(spacedEditBtn),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(spacedEditBtn);
      await tester.pumpAndSettle();
      expect(find.text('/tmp/my scripts/polish hook.py'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_hook_save_confirm')));
      await tester.pumpAndSettle();

      final reloadedSpacedHook = (await gateway.listLifecycleHooks())
          .firstWhere((h) => h.id == spacedHook.id);
      expect(reloadedSpacedHook.args, <String>[
        '/tmp/my scripts/polish hook.py',
      ]);
    });

    testWidgets('390px 手机窄屏下扩展与模块页、Hook 弹窗及舞台/底栏扩展入口零溢出', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gateway = DemoVelariaGateway();
      await gateway.setSafeMode(false);
      addTearDown(gateway.dispose);

      await gateway.saveExtension(kSampleStoryStatsExtension);
      await gateway.saveExtension(
        const ExtensionPackVm(
          id: '',
          name: '舞台扩展侧栏',
          slot: ExtensionSlotVm.stagePanel,
          enabled: true,
          entryHtml: '<div>stage</div>',
        ),
      );
      await gateway.saveLifecycleHook(
        const LifecycleHookVm(
          id: '',
          name: '窄屏测试脚本',
          event: HookEventVm.beforeLlmRequest,
          transport: HookTransportVm.command,
          command: 'python3',
          args: <String>['hook.py'],
          timeoutMs: 5000,
        ),
      );

      await tester.pumpWidget(
        VelaApp(gateway: gateway, openLatestOnStart: true),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 窄屏具体舞台顶栏扩展按钮可见，且底栏自动隐藏
      expect(
        find.byKey(const Key('vela_stage_extensions_btn')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('vela_narrow_bottom_bar')), findsNothing);

      // 返回开场页后，底栏与开场页顶栏独立扩展入口均可见
      await tester.tap(find.byKey(const Key('vela_stage_back_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_narrow_bottom_bar')), findsOneWidget);
      expect(find.byKey(const Key('vela_rail_extensions_btn')), findsOneWidget);

      // 切换设置（一级目录）→ 扩展与模块（二级详情页）
      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();
      final extTab = find.byKey(
        const Key('vela_settings_tab_extensionsAndScripts'),
      );
      await tester.ensureVisible(extTab);
      await tester.tap(extTab);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_plugins_advanced')),
        240,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('vela_settings_extensions_section')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_plugins_advanced')));
      await tester.pumpAndSettle();
      expect(find.text('剧情统计工坊'), findsOneWidget);
      expect(find.text('窄屏测试脚本'), findsOneWidget);

      // 打开 Hook 添加弹窗于 390px 窄屏无溢出
      final addHookBtn = find.byKey(const Key('vela_hook_add_btn'));
      await Scrollable.ensureVisible(
        tester.element(addHookBtn),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(addHookBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_hook_save_confirm')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
