import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'native_library.dart';

class _SlowGateway extends DemoVelariaGateway {
  Completer<void>? saveGate;
  final recallStarted = Completer<void>();
  final recallGate = Completer<void>();

  @override
  Future<NarrativePolicyVm> saveNarrativePolicy(
    NarrativePolicyVm policy,
  ) async {
    await saveGate?.future;
    return super.saveNarrativePolicy(policy);
  }

  @override
  Future<(StarMapProjectionVm, RecallXRayVm)> queryRecallXRay(
    String sessionId, {
    required bool strict,
    String query = '',
  }) async {
    recallStarted.complete();
    await recallGate.future;
    return super.queryRecallXRay(sessionId, strict: strict, query: query);
  }
}

class _EventGateway extends DemoVelariaGateway {
  final events = StreamController<GatewayBackgroundEvent>.broadcast();
  @override
  Stream<GatewayBackgroundEvent> get backgroundEvents => events.stream;

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

class _PluginGateway extends DemoVelariaGateway {
  _PluginGateway() : super(withPluginSuggestions: true);

  @override
  Future<List<PluginGroup>> listPlugins() async => const [
    PluginGroup(
      pluginId: 'ink',
      name: '墨迹',
      enabled: true,
      extensionId: 'notes',
      hasUi: true,
      quickActions: [PluginQuickActionVm(id: 'open', label: '打开手记')],
    ),
  ];

  @override
  Future<List<ExtensionPackVm>> listExtensions() async => const [
    ExtensionPackVm(
      id: 'notes',
      pluginId: 'ink',
      name: '手记',
      slot: ExtensionSlotVm.stagePanel,
      entryHtml: '<p>notes</p>',
    ),
  ];

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    final state = await super.loadSession(sessionId);
    final last = state.passages.last.copyWith(
      cards: const [
        PassageCardVm(id: 'a', pluginId: 'ink', title: '笔记附注', body: '墨痕'),
      ],
      evolution: const EvolutionSummaryVm(
        worldChangesCount: 2,
        toolCallCount: 1,
        toolTraces: ['手记查询'],
        changeHighlights: ['旧史官记录'],
      ),
    );
    return state.copyWith(
      passages: [...state.passages.take(state.passages.length - 1), last],
    );
  }
}

Finder key(String k) => find.byKey(Key('vela_$k'));

Future<void> tap(WidgetTester t, String name) async {
  final target = key(name);
  await Scrollable.ensureVisible(t.element(target), alignment: 0.5);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<StagePage> start(
  WidgetTester t, {
  double width = 1280,
  DemoVelariaGateway? gateway,
}) async {
  t.view.physicalSize = Size(width, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final gw = gateway ?? DemoVelariaGateway();
  addTearDown(gw.dispose);
  await t.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
  await t.pumpAndSettle();
  return t.widget<StagePage>(find.byType(StagePage));
}

const all = NarrativePolicyVm(
  enableSilentHistorian: true,
  enableDirector: true,
  enableAgentTools: true,
  enableIllustrations: true,
  enableVoice: true,
  enableEmbeddingRecall: true,
  enableRerank: true,
);

void main() {
  testWidgets('纯正文保留段落核心动作、身份风格、世界与书签', (t) async {
    final page = await start(t);
    expect(page.settingsController.policy.enabledModuleCount, 0);
    expect(page.settingsController.policy.defaultEpistemicStrict, isTrue);
    await tap(t, 'passage_dialogue_p_4');
    for (final id in ['copy', 'reroll', 'branch', 'edit']) {
      expect(key('action_${id}_p_4'), findsOneWidget);
    }
    for (final id in [
      'action_speak_p_4',
      'action_illustrate_p_4',
      'action_suggestion_chips',
      'evolution_review_glow',
    ]) {
      expect(key(id), findsNothing);
    }
    expect(find.byType(MiniAudioBar), findsNothing);
    expect(find.byType(InlineIllustrationCard), findsNothing);
    await tap(t, 'stage_config_pill');
    expect(find.byType(SwitchListTile), findsNothing);
    Navigator.pop(t.element(key('stage_quick_config')));
    await t.pumpAndSettle();
    await tap(t, 'stage_backstage_toggle');
    expect(find.text('身份与叙事风格'), findsOneWidget);
    expect(key('backstage_tab_1'), findsNothing);
    expect(key('backstage_tab_2'), findsNothing);
    expect(find.text('在场与局内实体'), findsNothing);
    expect(find.text('分支与书签'), findsOneWidget);
    await tap(t, 'backstage_tab_3');
    expect(find.text('世界线分支与书签'), findsOneWidget);
    expect(find.text('本局插画精选'), findsNothing);
    expect(key('create_bookmark_btn'), findsOneWidget);
  });

  for (final width in [1280.0, 390.0]) {
    testWidgets('扩展与模块 ${width.toInt()}px 逐项开关与本局继承', (t) async {
      final page = await start(t, width: width);
      final settings = page.settingsController;
      final stage = page.stageController;
      if (width == 390) {
        await tap(t, 'stage_backstage_toggle');
        final link = find.text('前往「扩展与模块」开启史官与导演');
        await t.ensureVisible(link);
        await t.pumpAndSettle();
        await t.tap(link);
        await t.pumpAndSettle();
      } else {
        await tap(t, 'nav_settings');
        await tap(t, 'settings_tab_extensionsAndScripts');
      }
      expect(find.text('官方内置模块'), findsOneWidget);
      expect(key('policy_recall_group'), findsOneWidget);
      const ids = [
        'historian',
        'director',
        'embedding',
        'rerank',
        'agent_tools',
        'illustrations',
        'voice',
      ];
      for (final id in ids) {
        await tap(t, 'policy_$id');
        expect(t.widget<SwitchListTile>(key('policy_$id')).value, isTrue);
        expect(t.takeException(), isNull);
      }
      expect(settings.policy.enabledModuleCount, 6);
      final current = stage.activeStage!;
      expect(current.autoExtractMemory, isTrue);
      expect(current.enableAgentTools, isTrue);
      expect(current.enableDirector, isTrue);
      if (width == 1280) {
        await tap(t, 'nav_stage');
        await tap(t, 'stage_config_pill');
        expect(find.text('本局启用内置工具'), findsOneWidget);
        expect(find.text('本局片场导演'), findsOneWidget);
        await t.tap(find.text('本局自动史官'));
        await t.pumpAndSettle();
        expect(stage.activeStage!.autoExtractMemory, isFalse);
        Navigator.pop(t.element(key('stage_quick_config')));
        await t.pumpAndSettle();
        await tap(t, 'nav_settings');
      }
      for (final id in ids.reversed) {
        await tap(t, 'policy_$id');
        expect(t.widget<SwitchListTile>(key('policy_$id')).value, isFalse);
      }
      expect(settings.policy.enabledModuleCount, 0);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('慢速透视查询不阻塞关闭写入，迟到结果不恢复模块', (t) async {
    final gateway = _SlowGateway();
    final page = await start(t, gateway: gateway);
    final settings = page.settingsController;
    final stage = page.stageController;
    final sid = stage.activeStage!.session.id;
    final opening = settings.updatePolicy(
      const NarrativePolicyVm(enableSilentHistorian: true),
    );
    await t.pump();
    expect(gateway.recallStarted.isCompleted, isTrue);
    final closing = settings.updatePolicy(const NarrativePolicyVm());
    await t.pump();
    expect(
      (await gateway.loadNarrativePolicy()).enableSilentHistorian,
      isFalse,
    );
    expect((await gateway.loadSession(sid)).autoExtractMemory, isFalse);
    expect(stage.activeStage!.autoExtractMemory, isFalse);
    gateway.recallGate.complete();
    await Future.wait([opening, closing]);
    await t.pumpAndSettle();
    expect(settings.policy.enableSilentHistorian, isFalse);
    expect(stage.activeStage!.autoExtractMemory, isFalse);
  });

  testWidgets('等待持久化时切局仍更新原会话，不改动新舞台', (t) async {
    final gateway = _SlowGateway();
    final page = await start(t, gateway: gateway);
    final stage = page.stageController;
    final target = stage.activeStage!.session.id;
    final other = stage.sessions.firstWhere((s) => s.id != target).id;
    gateway.saveGate = Completer<void>();
    final write = page.settingsController.updatePolicy(
      const NarrativePolicyVm(enableDirector: true),
    );
    await stage.openSession(other);
    gateway.saveGate!.complete();
    await write;
    await t.pumpAndSettle();
    expect((await gateway.loadSession(target)).enableDirector, isTrue);
    expect(stage.activeStage!.session.id, other);
    expect(stage.activeStage!.enableDirector, isFalse);
    expect((await gateway.loadSession(other)).enableDirector, isFalse);
  });

  testWidgets('原会话已删除时保留全局选择并提示单局同步失败', (t) async {
    final gateway = _SlowGateway();
    final page = await start(t, gateway: gateway);
    gateway.saveGate = Completer<void>();
    final write = page.settingsController.updatePolicy(
      const NarrativePolicyVm(enableAgentTools: true),
    );
    await gateway.deleteSession(page.stageController.activeStage!.session.id);
    gateway.saveGate!.complete();
    await write;
    expect(page.shellController.statusToast, contains('单局开关同步失败'));
    expect((await gateway.loadNarrativePolicy()).enableAgentTools, isTrue);
    expect(page.settingsController.policy.enableAgentTools, isTrue);
    await t.pumpAndSettle();
  });

  testWidgets('史官归档与关插图后的迟到回执反映实际结果', (t) async {
    final gateway = _EventGateway();
    final page = await start(t, gateway: gateway);
    final stage = page.stageController;
    final settings = page.settingsController;
    await settings.updatePolicy(
      const NarrativePolicyVm(enableSilentHistorian: true, enableIllustrations: true),
    );
    gateway.events.add(
      GatewayBackgroundEvent(
        kind: 'node_evolved',
        sessionId: stage.activeStage!.session.id,
      ),
    );
    await t.pump();
    expect(page.shellController.islandFlash?.message, '已归档变化');
    final images = stage.activeStage!.allIllustrations.length;
    stage.enterAnnotationMode('p_4');
    final pending = stage.confirmIllustration(autoPick: true);
    await settings.updatePolicy(
      settings.policy.copyWith(enableIllustrations: false),
    );
    await pending;
    expect(page.shellController.statusToast, '插画已保存至媒体库');
    expect(stage.activeStage!.allIllustrations.length, greaterThan(images));
    await t.pumpAndSettle();
  });

  test('LAN 合并回调读取已更新的模块策略', () async {
    final gateway = _EventGateway();
    addTearDown(gateway.dispose);
    final shell = AppShellController(gateway: gateway);
    addTearDown(shell.dispose);
    final seen = Completer<NarrativePolicyVm>();
    late final SettingsController settings;
    settings = SettingsController(
      gateway: gateway,
      shell: shell,
      onDataMerged: () async => seen.complete(settings.policy),
    );
    addTearDown(settings.dispose);
    await gateway.saveNarrativePolicy(
      const NarrativePolicyVm(enableRerank: true),
    );
    gateway.events.add(const GatewayBackgroundEvent(kind: 'synced'));
    final merged = await seen.future.timeout(const Duration(seconds: 5));
    expect(merged.enableRerank, isTrue);
  });

  testWidgets('连续切换不覆盖相邻开关，关闭时隐藏迟到的史官回执', (t) async {
    final page = await start(t, width: 390);
    final settings = page.settingsController;
    final first = settings.updatePolicy(
      settings.policy.copyWith(enableSilentHistorian: true),
    );
    final second = settings.updatePolicy(
      settings.policy.copyWith(enableVoice: true),
    );
    await Future.wait([first, second]);
    expect(
      (await settings.gateway.loadNarrativePolicy()).enabledModuleCount,
      2,
    );
    await settings.updatePolicy(
      settings.policy.copyWith(enableSilentHistorian: false),
    );
    page.shellController.syncTasks(const [
      ActiveTask(kind: TaskKind.chronicle, label: '史官归档中…', taskId: 'late'),
    ]);
    await t.pump();
    expect(key('dynamic_island_pill'), findsNothing);
    expect(settings.policy.enableVoice, isTrue);
  });

  testWidgets('幕后动态切页，独立召回不引导进入隐藏星图', (t) async {
    final page = await start(t);
    final settings = page.settingsController;
    await tap(t, 'stage_backstage_toggle');
    await settings.updatePolicy(all);
    await t.pumpAndSettle();
    expect(find.text('分支与插画'), findsOneWidget);
    await tap(t, 'backstage_tab_3');
    expect(find.text('本局插画精选'), findsOneWidget);
    await tap(t, 'backstage_tab_1');
    await settings.updatePolicy(const NarrativePolicyVm(enableRerank: true));
    await t.pumpAndSettle();
    expect(key('backstage_world_tab'), findsOneWidget);
    expect(key('backstage_tab_1'), findsNothing);
    await tap(t, 'backstage_tab_2');
    expect(key('backstage_xray_tab'), findsOneWidget);
    expect(find.textContaining('星光召回'), findsNothing);
    await settings.updatePolicy(const NarrativePolicyVm());
    await t.pumpAndSettle();
    expect(page.stageController.backstageTabIndex, 0);
    expect(key('backstage_world_tab'), findsOneWidget);
    expect(find.text('分支与书签'), findsOneWidget);
  });

  testWidgets('关模块即停播和退出划线，重新开启恢复历史媒体', (t) async {
    final page = await start(t);
    final settings = page.settingsController;
    final stage = page.stageController;
    const media = NarrativePolicyVm(
      enableVoice: true,
      enableIllustrations: true,
    );
    await settings.updatePolicy(media);
    await t.pumpAndSettle();
    final before = stage.activeStage!;
    final imageIds = before.allIllustrations.map((i) => i.assetId).toList();
    expect(imageIds, isNotEmpty);
    expect(find.byType(InlineIllustrationCard), findsWidgets);
    stage.toggleSpeakPassage('p_4');
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(find.byType(MiniAudioBar), findsOneWidget);
    final line = stage.activeAudioLine!;
    stage.enterAnnotationMode('p_4');
    await t.pump();
    expect(find.byType(AnnotationConfirmBar), findsOneWidget);
    await settings.updatePolicy(const NarrativePolicyVm());
    await t.pumpAndSettle();
    expect(stage.isAnnotating, isFalse);
    expect(stage.speakingPassageId, isNull);
    expect(find.byType(MiniAudioBar), findsNothing);
    expect(find.byType(AnnotationConfirmBar), findsNothing);
    expect(find.byType(InlineIllustrationCard), findsNothing);
    await stage.refreshActiveStageIfOpen();
    await settings.updatePolicy(media);
    await t.pumpAndSettle();
    expect(find.byType(InlineIllustrationCard), findsWidgets);
    expect(stage.activeStage!.allIllustrations.map((i) => i.assetId), imageIds);
    stage.toggleSpeakPassage('p_4');
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(stage.activeAudioLine!.annotationId, line.annotationId);
    expect(stage.activeAudioLine!.spokenText, line.spokenText);
    stage.stopAudio();
    await t.pumpAndSettle();
  });

  testWidgets('官方全关时插件面板、附注、行动建议、工具和折叠快捷动作独立可用', (t) async {
    final gw = _PluginGateway();
    await gw.setSafeMode(false);
    final page = await start(t, gateway: gw);
    expect(page.settingsController.policy.enabledModuleCount, 0);
    expect(key('stage_extensions_btn'), findsOneWidget);
    expect(find.text('笔记附注'), findsOneWidget);
    expect(key('suggestion_chip_sug_1'), findsOneWidget);
    expect(find.text('打开手记'), findsNothing);
    await tap(t, 'evolution_glyph_p_4');
    expect(find.text('手记查询'), findsOneWidget);
    expect(find.textContaining('已静默更新世界状态'), findsNothing);
    expect(find.text('旧告警'), findsNothing);
    expect(find.text('旧史官记录'), findsNothing);
    Navigator.pop(t.element(key('evolution_detail_sheet')));
    await t.pumpAndSettle();
    await tap(t, 'stage_quick_actions_toggle');
    expect(find.text('打开手记'), findsOneWidget);
  });

  final libraryPath = nativeTestLibraryPath();
  final skipNative = File(libraryPath).existsSync()
      ? false
      : '未找到原生库 $libraryPath，请设置 VELARIA_NATIVE_LIBRARY';

  Future<NativeVelariaGateway> open(String path) => NativeVelariaGateway.open(
    databasePath: path,
    libraryPath: libraryPath,
    registerMemoryPressureObserver: false,
    startBackgroundEventLoop: false,
  );

  Future<String> databasePath() async {
    final dir = await Directory.systemTemp.createTemp('velaria-wave9b-');
    addTearDown(() => dir.delete(recursive: true));
    return '${dir.path}/test.db';
  }

  test('插件写入两类设置会更新策略，关语音和插图即时停播并退出划线', () async {
    final gateway = await open(await databasePath());
    addTearDown(gateway.dispose);
    await gateway.setSafeMode(false);
    final demo = DemoVelariaGateway();
    addTearDown(demo.dispose);
    final shell = AppShellController(gateway: demo);
    addTearDown(shell.dispose);
    final stage = StageSessionController(gateway: demo, shell: shell);
    addTearDown(stage.dispose);
    final settings = SettingsController(
      gateway: gateway,
      shell: shell,
      stageController: stage,
    );
    addTearDown(settings.dispose);
    await stage.openSession('sess_wugang_1');

    Future<void> dispatch(String type, Map<String, bool> value) async {
      final changed = Completer<void>();
      void listener() => changed.complete();
      settings.addListener(listener);
      try {
        await settings.dispatchRawRequest({
          'type': 'command',
          'command': {'type': type, 'value': value},
        });
        await changed.future.timeout(const Duration(seconds: 5));
      } finally {
        settings.removeListener(listener);
      }
    }

    await dispatch('put_app_settings', {
      'enableVoice': true,
      'enableIllustrations': true,
    });
    expect(settings.policy.enableVoice, isTrue);
    expect(settings.policy.enableIllustrations, isTrue);
    stage.toggleSpeakPassage('p_4');
    await Future<void>.delayed(Duration.zero);
    stage.enterAnnotationMode('p_4');
    expect(stage.speakingPassageId, 'p_4');
    expect(stage.isAnnotating, isTrue);
    await dispatch('put_app_settings', {
      'enableVoice': false,
      'enableIllustrations': false,
    });
    expect(settings.policy.enableVoice, isFalse);
    expect(settings.policy.enableIllustrations, isFalse);
    expect(stage.speakingPassageId, isNull);
    expect(stage.isAnnotating, isFalse);
    await dispatch('put_recall_settings', {
      'enableEmbedding': true,
      'enableRerank': true,
    });
    expect(settings.policy.enableEmbeddingRecall, isTrue);
    expect(settings.policy.enableRerank, isTrue);
    await dispatch('put_recall_settings', {'enableRerank': false});
    expect(settings.policy.enableEmbeddingRecall, isFalse);
    expect(settings.policy.enableRerank, isFalse);
  }, skip: skipNative);

  test('仅切换语音不向召回设置写入缓存中的旧值', () async {
    final gateway = await open(await databasePath());
    addTearDown(gateway.dispose);
    final before = await gateway.loadNarrativePolicy();
    // 独立写入不同值作为探针，重复 PUT 即使在存储层去重也能被发现。
    await gateway.client.putRecallSettings(
      const sdk.RecallSettings(enableRerank: true),
    );
    await gateway.saveNarrativePolicy(before.copyWith(enableVoice: true));
    expect((await gateway.client.recallSettings()).enableRerank, isTrue);
    expect((await gateway.client.appSettings()).enableVoice, isTrue);
  }, skip: skipNative);

  test('真实 Rust 重开数据库还原七项开关，保留安全模式、快捷短语和外观，按全局值开局', () async {
    final path = await databasePath();
    final first = await open(path);
    const phrase = QuickPhraseVm(id: 'p', label: '灯', text: '点灯');
    try {
      expect((await first.loadNarrativePolicy()).enabledModuleCount, 0);
      await first.client.putAppSettings(
        const sdk.AppSettings(
          theme: 'dark',
          fontSize: 1.1,
          language: 'zh',
          reduceMotion: true,
          safeMode: false,
          quickPhrases: [phrase],
        ),
      );
      await first.saveNarrativePolicy(all);
    } finally {
      await first.dispose();
    }
    final second = await open(path);
    addTearDown(second.dispose);
    final policy = await second.loadNarrativePolicy();
    expect(policy.enabledModuleCount, 6);
    expect(policy.enableEmbeddingRecall, isTrue);
    expect(policy.enableRerank, isTrue);
    final saved = await second.client.appSettings();
    expect(saved.safeMode, isFalse);
    expect(saved.quickPhrases.single.toJson(), phrase.toJson());
    expect(saved.language, 'zh');
    expect(saved.theme, 'dark');
    expect(saved.fontSize, closeTo(1.1, 1e-6));
    expect(saved.reduceMotion, isTrue);
    const scenario = Scenario(title: '测试', openings: ['启程']);
    final active = await second.createSession(inlineScenario: scenario);
    expect(active.autoExtractMemory, isTrue);
    expect(active.enableDirector, isTrue);
    expect(active.enableAgentTools, isTrue);
    await second.saveNarrativePolicy(const NarrativePolicyVm());
    final next = await second.createSession(inlineScenario: scenario);
    expect(next.autoExtractMemory, isFalse);
    expect(next.enableDirector, isFalse);
    expect(next.enableAgentTools, isFalse);
    expect((await second.loadNarrativePolicy()).enabledModuleCount, 0);
    expect((await second.client.appSettings()).quickPhrases.single.id, 'p');
    expect((await second.client.appSettings()).safeMode, isFalse);
  }, skip: skipNative);
}
