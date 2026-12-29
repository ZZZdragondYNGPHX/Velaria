import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/design/vela_controls.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/state/velaria_backend.dart';

import 'native_library.dart';

class _EmptyLlmGateway extends DemoVelariaGateway {
  _EmptyLlmGateway();

  @override
  Future<List<ProviderVm>> listProviders() async {
    final all = await super.listProviders();
    return all.where((p) => p.kind != ProviderKind.llm).toList(growable: false);
  }
}

class _Wave13EventGateway extends DemoVelariaGateway {
  final StreamController<GatewayBackgroundEvent> _extraEvents =
      StreamController<GatewayBackgroundEvent>.broadcast();

  @override
  Stream<GatewayBackgroundEvent> get backgroundEvents => _extraEvents.stream;

  void emitEvent(GatewayBackgroundEvent event) {
    _extraEvents.add(event);
  }

  @override
  Future<void> dispose() async {
    await _extraEvents.close();
    await super.dispose();
  }
}

class _InterleavedWriteGateway extends DemoVelariaGateway {
  _InterleavedWriteGateway({
    this.failFirstBinding = true,
    this.failFirstPolicy = false,
  });

  final bool failFirstBinding;
  final bool failFirstPolicy;
  final Completer<void> firstWriteGate = Completer<void>();
  int loadPolicyCount = 0;
  int loadPolicyCountBeforeSecondWrite = 0;
  int _bindingCallCount = 0;
  int _policyCallCount = 0;

  @override
  Future<NarrativePolicyVm> loadNarrativePolicy() async {
    loadPolicyCount += 1;
    return super.loadNarrativePolicy();
  }

  @override
  Future<NarrativePolicyVm> saveNarrativePolicy(
    NarrativePolicyVm policy,
  ) async {
    final callIndex = ++_policyCallCount;
    if (failFirstPolicy && callIndex == 1) {
      await firstWriteGate.future;
      throw StateError('模拟策略写入失败');
    }
    if (failFirstBinding) {
      loadPolicyCountBeforeSecondWrite = loadPolicyCount;
    }
    return super.saveNarrativePolicy(policy);
  }

  @override
  Future<Map<String, String>> setModelBinding(
    String slotKey,
    String? profileId,
  ) async {
    final callIndex = ++_bindingCallCount;
    if (failFirstBinding && callIndex == 1) {
      await firstWriteGate.future;
      throw StateError('模拟写入 A 失败');
    }
    loadPolicyCountBeforeSecondWrite = loadPolicyCount;
    return super.setModelBinding(slotKey, profileId);
  }
}

Future<void> _tapByKey(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _selectDropdownOption(
  WidgetTester tester,
  String dropdownKey,
  String optionText,
) async {
  final dropdown = find.byKey(Key(dropdownKey));
  await tester.ensureVisible(dropdown);
  await tester.pumpAndSettle();
  await tester.tap(dropdown);
  await tester.pumpAndSettle();
  await tester.tap(find.text(optionText).last);
  await tester.pumpAndSettle();
}

Future<void> _openSettingsTab(
  WidgetTester tester,
  String tabKey,
) async {
  await _tapByKey(tester, 'vela_nav_settings');
  final tab = find.byKey(Key('vela_settings_tab_$tabKey'));
  await tester.ensureVisible(tab);
  await tester.pumpAndSettle();
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

void main() {
  final nativeLib = nativeTestLibraryPath();

  group('Wave 13B · 模型预设池与扩展就近选模（方案 A）', () {
    testWidgets('1. 模型服务页无 5 角色胶囊、仅留默认正文互斥切换、复制不抢默认、弹窗默认开关按首建决定', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = DemoVelariaGateway();
      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();

      await _openSettingsTab(tester, 'modelsAndMedia');

      // 无旧版 5 角色胶囊
      for (final role in const ['对话', '副模型', '写词', '向量', '精排']) {
        expect(find.byKey(Key('vela_role_llm_deepseek_$role')), findsNothing);
        expect(find.byKey(Key('vela_role_llm_claude_$role')), findsNothing);
      }

      // 初始 DeepSeek 为默认正文，Claude 为非默认
      final deepseekBtn = tester.widget<VelaPillButton>(
        find.byKey(const Key('vela_llm_default_llm_deepseek')),
      );
      final claudeBtn = tester.widget<VelaPillButton>(
        find.byKey(const Key('vela_llm_default_llm_claude')),
      );
      expect(deepseekBtn.label, '默认正文');
      expect(deepseekBtn.variant, VelaButtonVariant.gold);
      expect(claudeBtn.label, '设为默认正文');
      expect(claudeBtn.variant, VelaButtonVariant.ghost);

      // 点击 Claude 设为默认正文 -> 单选互斥
      await _tapByKey(tester, 'vela_llm_default_llm_claude');
      final llmsAfterSwitch = (await gw.listProviders())
          .where((p) => p.kind == ProviderKind.llm)
          .toList();
      expect(
        llmsAfterSwitch.singleWhere((p) => p.id == 'llm_claude').isDefault,
        isTrue,
      );
      expect(
        llmsAfterSwitch.singleWhere((p) => p.id == 'llm_deepseek').isDefault,
        isFalse,
      );
      expect(
        tester
            .widget<VelaPillButton>(
              find.byKey(const Key('vela_llm_default_llm_claude')),
            )
            .label,
        '默认正文',
      );
      expect(
        tester
            .widget<VelaPillButton>(
              find.byKey(const Key('vela_llm_default_llm_deepseek')),
            )
            .label,
        '设为默认正文',
      );

      // 复制默认正文模型 -> 副本绝不抢占默认正文
      await _tapByKey(tester, 'vela_llm_profile_duplicate_llm_claude');
      expect(find.byKey(const Key('vela_llm_default_switch')), findsOneWidget);
      expect(
        tester
            .widget<Switch>(find.byKey(const Key('vela_llm_default_switch')))
            .value,
        isFalse,
      );
      // 编辑器内无 5 角色胶囊
      for (final role in const ['对话', '副模型', '写词', '向量', '精排']) {
        expect(find.byKey(Key('vela_llm_role_$role')), findsNothing);
      }
      await _tapByKey(tester, 'vela_provider_save_confirm');

      final afterDup = (await gw.listProviders())
          .where((p) => p.kind == ProviderKind.llm)
          .toList();
      expect(afterDup.where((p) => p.isDefault).map((p) => p.id), [
        'llm_claude',
      ]);

      // 已有 LLM 时点击预设新建：默认不勾选「设为默认正文 AI」
      await _tapByKey(tester, 'vela_llm_preset_openai');
      expect(
        tester
            .widget<Switch>(find.byKey(const Key('vela_llm_default_switch')))
            .value,
        isFalse,
      );
      await tester.ensureVisible(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('1b. 空模型池新建首个 LLM 预设时自动勾选「设为默认正文 AI」，且空槽位显示暂无模型预设', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _EmptyLlmGateway();
      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();

      await _openSettingsTab(tester, 'modelsAndMedia');
      await _tapByKey(tester, 'vela_llm_preset_openai');
      expect(
        tester
            .widget<Switch>(find.byKey(const Key('vela_llm_default_switch')))
            .value,
        isTrue,
      );
      await tester.ensureVisible(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // 切到扩展与模块：无模型预设时仍展示空选项并提示「暂无模型预设」
      await _openSettingsTab(tester, 'extensionsAndScripts');
      expect(
        find.byKey(const Key('vela_slot_empty_providers_assistant')),
        findsOneWidget,
      );
      expect(find.text('暂无模型预设'), findsWidgets);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
      '2. 扩展与模块（方案 A）：关闭隐藏选模、开启展开并解耦史官与导演、区分严格跳过、规则预装与跟随默认正文',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        // 预设一个指向不存在 ID 的脏绑定，验证下拉优雅回落空选项不崩溃
        await gw.setModelBinding(VelariaModelSlots.assistant, 'deleted_ghost');

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        await _openSettingsTab(tester, 'extensionsAndScripts');
        expect(tester.takeException(), isNull);

        // 全部官方模块默认关闭：6 个按需槽位均隐藏，仅底部「创作辅助模型」常驻
        for (final hiddenSlot in const [
          VelariaModelSlots.historian,
          VelariaModelSlots.director,
          VelariaModelSlots.embedding,
          VelariaModelSlots.rerank,
          VelariaModelSlots.promptWriter,
          VelariaModelSlots.voiceDirector,
        ]) {
          expect(find.byKey(Key('vela_slot_row_$hiddenSlot')), findsNothing);
        }
        expect(
          find.byKey(const Key('vela_slot_row_assistant')),
          findsOneWidget,
        );
        expect(find.text('跟随默认正文'), findsWidgets);

        // 开启史官与片场导演 -> 各自展示独立下拉，史官未指定为「未指定（自动跳过）」，导演未指定为「未指定（规则预装）」
        await _tapByKey(tester, 'vela_policy_historian');
        await _tapByKey(tester, 'vela_policy_director');
        expect(
          find.byKey(const Key('vela_slot_row_historian')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_slot_row_director')),
          findsOneWidget,
        );
        expect(find.text('未指定（自动跳过）'), findsOneWidget);
        expect(find.text('未指定（规则预装）'), findsOneWidget);

        // 史官绑定 Claude，导演绑定 Ollama -> 落盘且完全解耦
        await _selectDropdownOption(
          tester,
          'vela_slot_select_historian',
          'Anthropic Claude · claude-sonnet-4-5',
        );
        await _selectDropdownOption(
          tester,
          'vela_slot_select_director',
          'Ollama 本地模型 · qwen2.5:14b',
        );

        var loaded = await gw.loadNarrativePolicy();
        expect(loaded.bindingFor(VelariaModelSlots.historian), 'llm_claude');
        expect(loaded.bindingFor(VelariaModelSlots.director), 'llm_ollama');

        // 开启向量、精排、行内插图、朗读与语音导演 -> 按需展开并区分严格跳过与跟随默认正文
        await _tapByKey(tester, 'vela_policy_embedding');
        await _tapByKey(tester, 'vela_policy_rerank');
        await _tapByKey(tester, 'vela_policy_illustrations');
        await _tapByKey(tester, 'vela_policy_voice');

        expect(
          find.byKey(const Key('vela_slot_row_embedding')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('vela_slot_row_rerank')), findsOneWidget);
        expect(
          find.byKey(const Key('vela_slot_row_prompt_writer')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_slot_row_voice_director')),
          findsOneWidget,
        );

        // 向量与精排未选为「未指定（自动跳过）」，插图写词、语音导演、创作辅助为「跟随默认正文」
        expect(find.text('未指定（自动跳过）'), findsNWidgets(2));
        expect(find.text('跟随默认正文'), findsNWidgets(3));

        // 为写词模型选择 Claude，再切回「跟随默认正文」移除绑定
        await _selectDropdownOption(
          tester,
          'vela_slot_select_prompt_writer',
          'Anthropic Claude · claude-sonnet-4-5',
        );
        loaded = await gw.loadNarrativePolicy();
        expect(loaded.bindingFor(VelariaModelSlots.promptWriter), 'llm_claude');

        await _selectDropdownOption(
          tester,
          'vela_slot_select_prompt_writer',
          '跟随默认正文',
        );
        loaded = await gw.loadNarrativePolicy();
        expect(loaded.bindingFor(VelariaModelSlots.promptWriter), isNull);

        // 关闭史官开关 -> 隐藏史官选择器，但导演选择器继续保留
        await _tapByKey(tester, 'vela_policy_historian');
        expect(find.byKey(const Key('vela_slot_row_historian')), findsNothing);
        expect(
          find.byKey(const Key('vela_slot_row_director')),
          findsOneWidget,
        );

        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets(
      '3. 第三方插件声明 modelSlots 在插件卡内渲染读写，无 modelSlots 零额外控件',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const slottedPlugin = PluginGroup(
          pluginId: 'chronicle.ai',
          name: '编年史插件',
          version: '1.2.0',
          author: 'Velaria',
          enabled: true,
          modelSlots: <PluginModelSlot>[
            PluginModelSlot(
              id: 'summarizer',
              name: '摘要模型',
              description: '用于生成章节提要',
            ),
            PluginModelSlot(
              id: 'translator',
              name: '翻译模型',
              description: '',
            ),
          ],
        );
        const plainPlugin = PluginGroup(
          pluginId: 'dice.roller',
          name: '纯掷骰插件',
          version: '1.0.0',
          enabled: true,
        );

        final gw = DemoVelariaGateway(
          initialPlugins: const <PluginGroup>[slottedPlugin, plainPlugin],
        );
        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        await _openSettingsTab(tester, 'extensionsAndScripts');

        const sumKey = 'plugin:chronicle.ai:summarizer';
        const transKey = 'plugin:chronicle.ai:translator';
        final slottedCard = find.byKey(const ValueKey('vela_plugin_chronicle.ai'));
        final plainCard = find.byKey(const ValueKey('vela_plugin_dice.roller'));

        expect(slottedCard, findsOneWidget);
        expect(plainCard, findsOneWidget);

        // 声明槽位的插件卡内渲染对应槽位和简短描述
        expect(
          find.descendant(
            of: slottedCard,
            matching: find.byKey(const Key('vela_slot_row_$sumKey')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: slottedCard,
            matching: find.byKey(const Key('vela_slot_row_$transKey')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: slottedCard,
            matching: find.text('用于生成章节提要'),
          ),
          findsOneWidget,
        );

        // 未声明 modelSlots 的插件零额外下拉控件
        expect(
          find.descendant(
            of: plainCard,
            matching: find.byType(DropdownButton<String>),
          ),
          findsNothing,
        );

        // 选择插件槽位模型并验证落盘
        await _selectDropdownOption(
          tester,
          'vela_slot_select_$sumKey',
          'Ollama 本地模型 · qwen2.5:14b',
        );
        final afterBind = await gw.loadNarrativePolicy();
        expect(afterBind.bindingFor(sumKey), 'llm_ollama');

        // 卸载插件后对应 plugin:* 绑定自动清除
        await gw.uninstallPlugin('chronicle.ai');
        final afterUninstall = await gw.loadNarrativePolicy();
        expect(afterUninstall.bindingFor(sumKey), isNull);

        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets('4. 390px 移动端窄屏下「模型服务」与「扩展与模块」零布局溢出', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const slottedPlugin = PluginGroup(
        pluginId: 'mobile.story.helper',
        name: '超长第三方剧情整理与翻译助手插件',
        version: '2.0.0',
        enabled: true,
        modelSlots: <PluginModelSlot>[
          PluginModelSlot(
            id: 'outline',
            name: '大纲推演专用模型',
            description: '用于移动端窄屏下测试长说明折行零溢出',
          ),
        ],
      );

      final gw = DemoVelariaGateway(
        initialPlugins: const <PluginGroup>[slottedPlugin],
      );
      await gw.saveProvider(
        const ProviderVm(
          id: 'llm_long_mobile',
          kind: ProviderKind.llm,
          name: 'Ultra-Long-Provider-Name-For-390px-Mobile-Zero-Overflow-Check',
          presetKey: 'openai',
          endpoint: 'https://api.very-long-gateway-domain.example.com/v1',
          modelId: 'gpt-4.1-super-long-model-identifier-2026',
        ),
      );
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(
          enableSilentHistorian: true,
          enableDirector: true,
          enableEmbeddingRecall: true,
          enableRerank: true,
          enableIllustrations: true,
          enableVoice: true,
        ),
      );
      await gw.setModelBinding(VelariaModelSlots.historian, 'llm_long_mobile');
      await gw.setModelBinding(
        'plugin:mobile.story.helper:outline',
        'llm_long_mobile',
      );

      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();

      // 移动端进入「模型服务」
      await _openSettingsTab(tester, 'modelsAndMedia');
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('vela_llm_default_llm_long_mobile')),
        findsOneWidget,
      );

      // 返回设置目录并进入「扩展与模块」
      await _tapByKey(tester, 'vela_settings_mobile_back');
      await _tapByKey(tester, 'vela_settings_tab_extensionsAndScripts');
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('vela_slot_row_historian')), findsOneWidget);

      // 向下滚动浏览所有官方槽位与第三方插件槽位，零溢出
      await tester.drag(
        find.byKey(const Key('vela_settings_extensions_section')),
        const Offset(0, -900),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('vela_slot_row_plugin:mobile.story.helper:outline')),
        findsOneWidget,
      );

      await tester.pump(const Duration(seconds: 4));
    });

    test(
      '5a. 主生成完成 → NodeEvolved 更新 meta → 紧跟 EvolutionFailed 连续流：不预塞数据，保留 facts/warnings 并提示错误',
      () async {
        final gw = _Wave13EventGateway();
        final shell = AppShellController(gateway: gw);
        final stage = StageSessionController(gateway: gw, shell: shell);
        addTearDown(() async {
          stage.dispose();
          shell.dispose();
          await gw.dispose();
        });

        await stage.loadSessions(openLatest: true);
        final beforeStage = stage.activeStage!;
        final beforeStarCount = beforeStage.starMap.nodes.length;
        final beforeCount = beforeStage.passages.length;
        final beforeLastId = beforeStage.passages.last.id;

        // 1. 真实推进一次主生成，得到全新段落（初始无任何预塞演化数据）
        final outcome = await stage.sendMessage('推开塔楼木门，观察室内陈设');
        expect(outcome, SendMessageOutcome.sent);
        final current = stage.activeStage!;
        expect(current.passages.length, greaterThan(beforeCount));
        final targetNode = current.passages.last;
        expect(targetNode.id, isNot(beforeLastId));
        expect(targetNode.evolution, isNull);

        // 2. 收到 NodeEvolved 更新 meta（包含事实变化）
        const evolvedMeta = EvolutionSummaryVm(
          worldChangesCount: 5,
          toolCallCount: 0,
          changeHighlights: <String>['新增人物关系'],
        );
        gw.emitEvent(
          GatewayBackgroundEvent(
            kind: 'node_evolved',
            sessionId: current.session.id,
            nodeId: targetNode.id,
            evolution: evolvedMeta,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));

        final evolvedNode = stage.activeStage!.passages.firstWhere(
          (p) => p.id == targetNode.id,
        );
        expect(evolvedNode.evolution?.worldChangesCount, 5);
        expect(evolvedNode.evolution?.changeHighlights, ['新增人物关系']);

        // 3. 紧跟收到另一侧失败的 EvolutionFailed -> 保留已写入的 facts 且提示错误
        gw.emitEvent(
          GatewayBackgroundEvent(
            kind: 'evolution_failed',
            sessionId: current.session.id,
            nodeId: targetNode.id,
            errorMessage: '史官模型超时',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));

        final afterFailNode = stage.activeStage!.passages.firstWhere(
          (p) => p.id == targetNode.id,
        );
        expect(afterFailNode.evolution?.worldChangesCount, 5);
        expect(afterFailNode.evolution?.changeHighlights, ['新增人物关系']);
        expect(stage.activeStage!.starMap.nodes.length, beforeStarCount);
        expect(shell.statusToast, contains('史官模型超时'));
      },
    );

    testWidgets('6. H1 回归：高级扩展编辑与开关切换完整保留 modelSlots，插件卡槽位选择器不消失', (
      tester,
    ) async {
      // 6a. 验证 NativeVelariaGateway 重建 sdk.ExtensionPack 的保留/覆盖规则
      const existingSlots = <sdk.PluginModelSlot>[
        sdk.PluginModelSlot(
          id: 'outline',
          name: '大纲推演模型',
          description: '用于生成支线提纲',
        ),
      ];
      const existingPack = sdk.ExtensionPack(
        id: 'ext_keep_slots',
        pluginId: 'keep.slots.plugin',
        name: '保留槽位扩展',
        entryHtml: '<div>v1</div>',
        modelSlots: existingSlots,
      );
      final afterToggle = NativeVelariaGateway.buildSdkExtensionPack(
        const ExtensionPackVm(
          id: 'ext_keep_slots',
          pluginId: 'keep.slots.plugin',
          name: '保留槽位扩展',
          enabled: false,
          entryHtml: '<div>v2</div>',
        ),
        existing: existingPack,
      );
      expect(afterToggle.modelSlots.length, 1);
      expect(afterToggle.modelSlots.first.id, 'outline');
      expect(afterToggle.enabled, isFalse);

      const newSlots = <sdk.PluginModelSlot>[
        sdk.PluginModelSlot(id: 'polish', name: '润色模型'),
      ];
      final afterOverride = NativeVelariaGateway.buildSdkExtensionPack(
        const ExtensionPackVm(
          id: 'ext_keep_slots',
          pluginId: 'keep.slots.plugin',
          name: '保留槽位扩展',
          entryHtml: '<div>v3</div>',
          modelSlots: newSlots,
        ),
        existing: existingPack,
      );
      expect(afterOverride.modelSlots.length, 1);
      expect(afterOverride.modelSlots.first.id, 'polish');

      // 6b. 验证 UI 中编辑/切换扩展开关后，插件卡槽位选择器依然存在
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = DemoVelariaGateway(
        initialPlugins: const <PluginGroup>[
          PluginGroup(
            pluginId: 'keep.slots.plugin',
            name: '保留槽位插件',
            version: '1.0.0',
            author: 'tester',
            description: '带自定义槽位的扩展插件',
            enabled: true,
            extensionId: 'ext_keep_slots',
            hasUi: true,
            slot: sdk.ExtensionSlot.sidebarPage,
            modelSlots: existingSlots,
          ),
        ],
      );
      await gw.saveExtension(
        const ExtensionPackVm(
          id: 'ext_keep_slots',
          pluginId: 'keep.slots.plugin',
          name: '保留槽位插件',
          entryHtml: '<div>v1</div>',
          modelSlots: existingSlots,
        ),
      );

      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();

      await _openSettingsTab(tester, 'extensionsAndScripts');
      expect(
        find.byKey(const Key('vela_slot_row_plugin:keep.slots.plugin:outline')),
        findsOneWidget,
      );

      // 模拟通过网关保存编辑后的扩展（不显式携带 modelSlots）
      final savedExt = await gw.saveExtension(
        const ExtensionPackVm(
          id: 'ext_keep_slots',
          pluginId: 'keep.slots.plugin',
          name: '保留槽位插件（已改名）',
          enabled: true,
          entryHtml: '<div>v2</div>',
        ),
      );
      expect(savedExt.modelSlots.length, 1);
      expect(savedExt.modelSlots.first.id, 'outline');

      // 重新加载扩展页，插件卡槽位选择器仍在
      await _openSettingsTab(tester, 'modelsAndMedia');
      await _openSettingsTab(tester, 'extensionsAndScripts');
      expect(
        find.byKey(const Key('vela_slot_row_plugin:keep.slots.plugin:outline')),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 4));
    });

    test('7. H2 回归：切换默认正文 AI 时，未单局覆盖的舞台同步切换，已单局覆盖的舞台保持原选', () async {
      final gw = DemoVelariaGateway();
      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      final settings = SettingsController(
        gateway: gw,
        shell: shell,
        stageController: stage,
        onProvidersChanged: stage.syncProviders,
      );
      addTearDown(() async {
        settings.dispose();
        stage.dispose();
        shell.dispose();
        await gw.dispose();
      });

      await settings.loadAll(remote: false);
      final llms = settings.providers
          .where((p) => p.kind == ProviderKind.llm)
          .toList();
      expect(llms.length, greaterThanOrEqualTo(2));
      final modelA = llms.firstWhere((p) => p.isDefault);
      final modelB = llms.firstWhere((p) => p.id != modelA.id);

      // 路径 1：未设置单局覆盖 -> 切换默认正文 AI 到 B，舞台立即跟随 B，且随后发言仍保持 B
      await stage.loadSessions(openLatest: true);
      expect(stage.activeStage!.activeModelId, modelA.id);
      expect(stage.activeStage!.hasModelOverride, isFalse);

      await settings.setDefaultLlm(modelB.id);
      expect(stage.activeStage!.activeModelId, modelB.id);
      expect(stage.activeStage!.hasModelOverride, isFalse);

      final sendOutcome = await stage.sendMessage('沿着石阶走向塔顶');
      expect(sendOutcome, SendMessageOutcome.sent);
      expect(stage.activeStage!.activeModelId, modelB.id);
      expect(stage.activeStage!.hasModelOverride, isFalse);

      // 路径 2：用户显式单局覆盖为 A -> 再切默认回 B（先切回 A 再覆盖或直接覆盖 A 后切 B），保持显式覆盖 A
      await stage.updateToggles(activeModelId: modelA.id);
      expect(stage.activeStage!.activeModelId, modelA.id);
      expect(stage.activeStage!.hasModelOverride, isTrue);

      // 将默认正文切到另一个模型（如果当前默认不是 modelB 则切 B，这里再新建一个 C 作为新默认）
      final errC = await settings.saveProvider(
        const ProviderVm(
          id: '',
          kind: ProviderKind.llm,
          name: '新默认模型 C',
          presetKey: 'open_ai_compat',
          endpoint: 'https://c.example.com/v1',
          modelId: 'model-c',
          isDefault: true,
        ),
      );
      expect(errC, isNull);
      final modelC = settings.providers
          .where((p) => p.kind == ProviderKind.llm && p.isDefault)
          .first;
      expect(modelC.name, '新默认模型 C');
      expect(modelC.id, isNot(modelA.id));

      // 舞台已显式覆盖为 A，且 A 仍在库中 -> 绝不被默认切换冲掉
      expect(stage.activeStage!.activeModelId, modelA.id);
      expect(stage.activeStage!.hasModelOverride, isTrue);
    });

    test('8. L1 回归：先写 A（最终失败）+ 紧跟排队写 B（成功），A 的失败不触发回读覆盖 B', () async {
      final gw = _InterleavedWriteGateway();
      final shell = AppShellController(gateway: gw);
      final settings = SettingsController(gateway: gw, shell: shell);
      addTearDown(() async {
        settings.dispose();
        shell.dispose();
        await gw.dispose();
      });

      await settings.loadAll(remote: false);
      final llms = settings.providers
          .where((p) => p.kind == ProviderKind.llm)
          .toList();
      final modelA = llms[0];
      final modelB = llms[1];
      final reloadCountBefore = gw.loadPolicyCount;

      // 连续排队：写 A（挂起后将失败）+ 紧跟写 B（将成功）
      final writeA = settings.setModelBinding(
        VelariaModelSlots.historian,
        modelA.id,
      );
      final writeB = settings.setModelBinding(
        VelariaModelSlots.director,
        modelB.id,
      );

      // 放行 A 使其失败，等待 A 和 B 全部结算
      gw.firstWriteGate.complete();
      await Future.wait<void>([writeA, writeB]);

      // A 不是队尾，绝不中途触发 _reloadPolicy()；队尾完成后回读对账，保留成功的 B、丢弃失败的 A
      expect(gw.loadPolicyCountBeforeSecondWrite, reloadCountBefore);
      expect(settings.modelBindings[VelariaModelSlots.director], modelB.id);
      expect(settings.modelBindings[VelariaModelSlots.historian], isNull);
      final persisted = await gw.loadNarrativePolicy();
      expect(settings.modelBindings, persisted.modelBindings);
    });

    test('8b. 混合写队列回归：setModelBinding 失败 → 紧跟 updatePolicy 成功，最终状态与持久化一致', () async {
      final gw = _InterleavedWriteGateway(
        failFirstBinding: true,
        failFirstPolicy: false,
      );
      final shell = AppShellController(gateway: gw);
      final settings = SettingsController(gateway: gw, shell: shell);
      addTearDown(() async {
        settings.dispose();
        shell.dispose();
        await gw.dispose();
      });

      await settings.loadAll(remote: false);
      final modelA = settings.providers
          .firstWhere((p) => p.kind == ProviderKind.llm);
      final reloadCountBefore = gw.loadPolicyCount;
      final nextPolicy = settings.policy.copyWith(
        enableSilentHistorian: !settings.policy.enableSilentHistorian,
      );

      final writeBinding = settings.setModelBinding(
        VelariaModelSlots.historian,
        modelA.id,
      );
      final writePolicy = settings.updatePolicy(nextPolicy);

      gw.firstWriteGate.complete();
      await Future.wait<void>([writeBinding, writePolicy]);

      expect(gw.loadPolicyCountBeforeSecondWrite, reloadCountBefore);
      expect(
        settings.policy.enableSilentHistorian,
        nextPolicy.enableSilentHistorian,
      );
      expect(settings.modelBindings[VelariaModelSlots.historian], isNull);
      final persisted = await gw.loadNarrativePolicy();
      expect(
        settings.policy.enableSilentHistorian,
        persisted.enableSilentHistorian,
      );
      expect(settings.modelBindings, persisted.modelBindings);
    });

    test('8c. 混合写队列回归：updatePolicy 失败 → 紧跟 setModelBinding 成功，恢复失败开关并保留成功绑定', () async {
      final gw = _InterleavedWriteGateway(
        failFirstBinding: false,
        failFirstPolicy: true,
      );
      final shell = AppShellController(gateway: gw);
      final settings = SettingsController(gateway: gw, shell: shell);
      addTearDown(() async {
        settings.dispose();
        shell.dispose();
        await gw.dispose();
      });

      await settings.loadAll(remote: false);
      final modelB = settings.providers
          .where((p) => p.kind == ProviderKind.llm)
          .last;
      final reloadCountBefore = gw.loadPolicyCount;
      final originalHistorian = settings.policy.enableSilentHistorian;

      final writePolicy = settings.updatePolicy(
        settings.policy.copyWith(enableSilentHistorian: !originalHistorian),
      );
      final writeBinding = settings.setModelBinding(
        VelariaModelSlots.director,
        modelB.id,
      );

      gw.firstWriteGate.complete();
      await Future.wait<void>([writePolicy, writeBinding]);

      expect(gw.loadPolicyCountBeforeSecondWrite, reloadCountBefore);
      expect(settings.policy.enableSilentHistorian, originalHistorian);
      expect(settings.modelBindings[VelariaModelSlots.director], modelB.id);
      final persisted = await gw.loadNarrativePolicy();
      expect(
        settings.policy.enableSilentHistorian,
        persisted.enableSilentHistorian,
      );
      expect(settings.modelBindings, persisted.modelBindings);
    });

    test(
      '5b. 真实原生 Rust 端到端：双模型独立绑定 historian/director、落盘回读与删模自动清理',
      () async {
        final tmp = await Directory.systemTemp.createTemp('velaria-wave13-e2e-');
        addTearDown(() => tmp.delete(recursive: true));
        final gw = await NativeVelariaGateway.open(
          libraryPath: nativeLib,
          databasePath: '${tmp.path}/wave13.db',
          startBackgroundEventLoop: false,
          registerMemoryPressureObserver: false,
        );
        final shell = AppShellController(gateway: gw);
        final settings = SettingsController(gateway: gw, shell: shell);
        addTearDown(() async {
          settings.dispose();
          shell.dispose();
          await gw.dispose();
        });

        await settings.loadAll(remote: false);
        expect((await gw.diagnosticsSnapshot()).schemaVersion, 9);

        // 保存两个独立 LLM 预设
        final hist = await gw.saveProvider(
          const ProviderVm(
            id: '',
            kind: ProviderKind.llm,
            name: '史官专用模型',
            presetKey: 'open_ai_compat',
            endpoint: 'https://historian.example.com/v1',
            modelId: 'hist-model-1',
            isDefault: true,
          ),
        );
        final director = await gw.saveProvider(
          const ProviderVm(
            id: '',
            kind: ProviderKind.llm,
            name: '导演专用模型',
            presetKey: 'open_ai_compat',
            endpoint: 'https://director.example.com/v1',
            modelId: 'director-model-2',
            isDefault: false,
          ),
        );
        await settings.loadAll(remote: false);

        // 分别绑定 historian 与 director（并发提交验证串行队列与读改写不互覆盖）
        await Future.wait<void>([
          settings.setModelBinding(VelariaModelSlots.historian, hist.id),
          settings.setModelBinding(VelariaModelSlots.director, director.id),
        ]);

        // 回读数据库校验落盘
        final appRaw = await gw.client.appSettings();
        expect(appRaw.modelBindings[VelariaModelSlots.historian], hist.id);
        expect(appRaw.modelBindings[VelariaModelSlots.director], director.id);
        final reloadedPolicy = await gw.loadNarrativePolicy();
        expect(reloadedPolicy.bindingFor(VelariaModelSlots.historian), hist.id);
        expect(
          reloadedPolicy.bindingFor(VelariaModelSlots.director),
          director.id,
        );

        // 通过 SettingsController 删除史官预设 -> 史官绑定自动清除，导演绑定完整保留
        final deleted = await settings.deleteProvider(hist.id);
        expect(deleted, isTrue);

        expect(settings.modelBindings[VelariaModelSlots.historian], isNull);
        expect(settings.modelBindings[VelariaModelSlots.director], director.id);

        final afterDeleteRaw = await gw.client.appSettings();
        expect(
          afterDeleteRaw.modelBindings.containsKey(VelariaModelSlots.historian),
          isFalse,
        );
        expect(
          afterDeleteRaw.modelBindings[VelariaModelSlots.director],
          director.id,
        );
      },
      skip: nativeLib.isNotEmpty && File(nativeLib).existsSync()
          ? false
          : '未找到原生库 $nativeLib，请设置 VELARIA_NATIVE_LIBRARY',
    );
  });
}
