import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/theme.dart';
import 'package:velaria/design/design.dart';
import 'package:velaria/pages/library/library_shelves.dart';
import 'package:velaria/pages/library/scenario_draft.dart';
import 'package:velaria/pages/library/scenario_workspace_page.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'native_library.dart';

class _MockFileSelector extends FileSelectorPlatform {
  XFile? selection;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => selection;
}

class _PreviewGateway extends DemoVelariaGateway {
  _PreviewGateway(this.preview);
  final ScenarioPackagePreview preview;

  @override
  Future<ScenarioPackagePreview> inspectScenarioPackage(String path) async =>
      preview;
}

class _SkipReplyRefreshFailGateway extends DemoVelariaGateway {
  bool failSkipReplyReload = false;
  Completer<void>? reloadGate;
  int sendCalls = 0;

  @override
  Future<StageStateVm> sendMessage(
    String sessionId,
    String text, {
    sdk.CognitivePatch? prePatch,
    List<KvPatchItem> scenarioKvPatch = const <KvPatchItem>[],
    String? outcomeBrief,
    bool skipReply = false,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    sendCalls += 1;
    if (skipReply && (failSkipReplyReload || reloadGate != null)) {
      final state = await super.sendMessage(
        sessionId,
        text,
        prePatch: prePatch,
        scenarioKvPatch: scenarioKvPatch,
        outcomeBrief: outcomeBrief,
        skipReply: true,
        directorPreviewId: directorPreviewId,
        directorBriefOverride: directorBriefOverride,
        onStream: onStream,
      );
      if (reloadGate != null) {
        await reloadGate!.future;
      }
      if (failSkipReplyReload) {
        throw AcceptedMessageFailure(StateError('loadSession 刷新失败'));
      }
      return state;
    }
    return super.sendMessage(
      sessionId,
      text,
      prePatch: prePatch,
      scenarioKvPatch: scenarioKvPatch,
      outcomeBrief: outcomeBrief,
      skipReply: skipReply,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      onStream: onStream,
    );
  }
}

class _BranchKvRaceGateway extends DemoVelariaGateway {
  final StreamController<({String? pluginId, String? sessionId})> _kvEvents =
      StreamController<({String? pluginId, String? sessionId})>.broadcast();
  Completer<void>? switchGate;
  String? worldStateHeadCommitId;
  int loadWorldStateCalls = 0;

  @override
  Stream<({String? pluginId, String? sessionId})> get pluginKvChanges =>
      _kvEvents.stream;

  void emitScenarioKvChanged(String sessionId, {String? pluginId}) {
    _kvEvents.add((
      pluginId: pluginId ?? 'scenario:$sessionId',
      sessionId: sessionId,
    ));
  }

  @override
  Future<StageStateVm> switchBranch(String sessionId, String branchId) async {
    final res = await super.switchBranch(sessionId, branchId);
    if (switchGate != null) {
      await switchGate!.future;
    }
    return res;
  }

  @override
  Future<sdk.WorldState> loadWorldState(String sessionId) async {
    loadWorldStateCalls += 1;
    final base = await super.loadWorldState(sessionId);
    if (worldStateHeadCommitId == null) return base;
    return sdk.WorldState(
      claims: base.claims,
      clock: base.clock,
      depth: base.depth,
      edges: base.edges,
      entities: base.entities,
      headCommitId: worldStateHeadCommitId!,
      knowledge: base.knowledge,
      rifts: base.rifts,
      threads: base.threads,
      time: base.time,
      trackers: base.trackers,
      uiBundleAssetId: base.uiBundleAssetId,
    );
  }

  @override
  Future<void> dispose() async {
    await _kvEvents.close();
    await super.dispose();
  }
}

class _StoryGateway extends DemoVelariaGateway {
  final reply = Completer<StageStateVm>();
  StageStreamCallback? stream;
  bool reject = false;
  int stops = 0;

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    final stage = await super.loadSession(sessionId);
    return stage.copyWith(
      passages: [
        for (var i = 1; i <= 85; i++)
          PassageVm(
            id: 'p$i',
            floor: i,
            kind: StoryPassageKind.narration,
            content: '正文$i',
            thinking: '秘密推理',
            speakerSubtitle: '/private/file',
            cards: const [
              PassageCardVm(
                id: 'c',
                title: '线索',
                body: '地图',
                badge: '新',
                collapsed: true,
                pluginId: 'privatePlugin',
              ),
            ],
          ),
      ],
    );
  }

  @override
  Future<StageStateVm> sendMessage(
    String sessionId,
    String text, {
    sdk.CognitivePatch? prePatch,
    List<KvPatchItem> scenarioKvPatch = const [],
    String? outcomeBrief,
    bool skipReply = false,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    if (reject) throw StateError('/private/file: 密钥错误');
    stream = onStream;
    onStream?.call(accepted: true);
    return reply.future;
  }

  @override
  Future<StageStateVm> regenerateLast(
    String sessionId, {
    String? guidance,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) {
    stream = onStream;
    onStream?.call(accepted: true);
    return reply.future;
  }

  @override
  Future<bool> stopGeneration(String sessionId) async {
    stops++;
    return true;
  }
}

void main() {
  final defaultLibPath = nativeTestLibraryPath();
  final nativeAvailable = File(defaultLibPath).existsSync();

  group('Wave C2 剧情桥', () {
    late _StoryGateway gateway;
    late AppShellController shell;
    late StageSessionController stage;
    late VelariaCardBridgeController bridge;

    Future<String?> call(
      String method, {
      Map<String, Object?> params = const {},
      bool foreground = true,
      bool dispatch = false,
    }) => bridge.handleAsyncBridgeMessage(
      jsonEncode({
        'type': 'scenarioCall',
        'id': 's',
        'method': 'story.$method',
        'params': params,
      }),
      foreground: foreground,
      allowDispatch: dispatch,
    );

    Future<void> open() async {
      gateway = _StoryGateway();
      await gateway.setSafeMode(false);
      shell = AppShellController(gateway: gateway)
        ..previewAppearance(const ReadingAppearanceVm(reduceMotion: true));
      stage = StageSessionController(gateway: gateway, shell: shell);
      await stage.openSession('sess_wugang_1');
      bridge = stage.cardBridge;
      addTearDown(() async {
        stage.dispose();
        shell.dispose();
        await gateway.dispose();
      });
    }

    test('原位编辑保留节点和分支头，立即推送一次更新后的正文', () async {
      final demo = DemoVelariaGateway();
      addTearDown(demo.dispose);
      await demo.setSafeMode(false);
      final shell = AppShellController(gateway: demo);
      addTearDown(shell.dispose);
      final stage = StageSessionController(gateway: demo, shell: shell);
      addTearDown(stage.dispose);
      await stage.openSession('sess_wugang_1');
      final before = stage.activeStage!;
      final scripts = <String>[];
      addTearDown(stage.cardBridge.story!.attach(scripts.add));
      scripts.clear();

      expect(await stage.editPassage(before.passages.first.id, '原位修订'), isTrue);
      final after = stage.activeStage!;
      expect(after.resolvedHeadCommitId, before.resolvedHeadCommitId);
      expect(after.passages.map((p) => p.id), before.passages.map((p) => p.id));
      expect(scripts.single, contains('velaria:story-change'));
      expect(scripts.single, contains('"content":"原位修订"'));
    });

    test('仅真实会话注入 story，40 条分页与卡片白名单，安全模式实时撤销', () async {
      await open();
      String html({bool dispatch = false, bool safe = false}) =>
          VelariaSandboxedWebViewConfig(
            cspHeader: '',
            rawHtml: '<main></main>',
            bridge: bridge,
            theme: VelaTheme.stageLight,
            enableDispatchApi: dispatch,
            safeMode: safe,
            onBridgeMessage: bridge.handleBridgeMessage,
            isUrlAllowed: isVelariaAllowedCardUrl,
          ).sandboxedHtml;
      expect(html(), contains('api.story = Object.freeze'));
      expect(html(dispatch: true), isNot(contains('api.story')));
      expect(html(safe: true), isNot(contains('api.story')));
      expect(
        buildSandboxedCardHtml(
          rawHtml: '<main/>',
          theme: VelaTheme.stageLight,
          initialState: bridge.getState(),
        ),
        isNot(contains('api.story')),
      );
      expect(await call('loadOlder', dispatch: true), isNull);
      final snapshot = bridge.story!.snapshot!;
      final latest = snapshot['passages'] as List;
      expect(latest, hasLength(40));
      expect(latest.first['id'], 'p46');
      expect(latest.last['id'], 'p85');
      expect(snapshot['hasOlder'], isTrue);
      expect(
        (latest.last as Map).keys,
        unorderedEquals([
          'id',
          'floor',
          'kind',
          'speakerName',
          'content',
          'cards',
        ]),
      );
      expect(
        (latest.last['cards'].single as Map).keys,
        unorderedEquals(['id', 'title', 'badge', 'body', 'collapsed']),
      );
      expect(
        jsonEncode(snapshot),
        isNot(matches('秘密推理|privatePlugin|/private/file|thinking')),
      );
      final older = bridge.story!.loadOlder(null)['passages'] as List;
      expect(older.first['id'], 'p6');
      expect(older.last['id'], 'p45');
      final first = await call('loadOlder', params: {'beforeId': 'p6'});
      expect(first, contains('"hasOlder":false'));
      expect(first, contains('"id":"p5"'));
      expect(first, isNot(contains('"id":"p6"')));
      expect(
        await call('loadOlder', params: {'beforeId': 'unknown'}),
        contains('"s", false'),
      );
      expect(bridge.getState().keys, isNot(contains('passages')));
      expect(bridge.getState().keys, isNot(contains('streaming')));
      await gateway.setSafeMode(true);
      expect(html(), isNot(contains('api.story')));
      expect(await call('send', params: {'text': '隐藏操作'}), contains('安全模式'));
      expect(
        await bridge.handleAsyncBridgeMessage(
          '{"type":"scenarioCall","id":"blocked","method":"state.list"}',
          allowDispatch: false,
        ),
        contains('安全模式'),
      );
      bridge.sendAction('隐藏操作');
      expect(bridge.actionError, contains('安全模式'));
      expect(gateway.stream, isNull);
    });

    testWidgets('拒发保稿、不扣冷却，50ms 增量合并、重置及停止均独立于世界状态', (tester) async {
      await open();
      const send = {'text': '出发'};
      expect(
        await call('send', params: send, foreground: false),
        contains('不在前台'),
      );
      expect(await call('send', params: {'text': ' '}), contains('不能为空'));
      expect(await call('stop'), contains('无法停止'));
      expect(
        await call('setViewMode', params: {'mode': 'bad'}),
        contains('"s", false'),
      );
      expect(
        await call(
          'setViewMode',
          foreground: false,
          params: {'mode': 'immersive'},
        ),
        contains('不在前台'),
      );
      expect(stage.immersiveActive, isFalse);
      expect(
        await call('setViewMode', params: {'mode': 'immersive'}),
        contains('"s", true'),
      );
      expect(stage.immersiveActive, isTrue);
      stage.syncProviders([]);
      expect(await call('send', params: send), contains('对话模型'));
      expect(await call('reroll'), contains('对话模型'));
      stage.syncProviders(await gateway.listProviders());
      gateway.reject = true;
      final rejected = await call('send', params: send);
      expect(rejected, contains('"s", false'));
      expect(rejected, isNot(contains('/private/file')));
      expect(
        bridge.story!.snapshot!['errorMessage'],
        isNot(contains('/private/file')),
      );
      gateway.reject = false;
      final scripts = <String>[];
      final detach = bridge.story!.attach(scripts.add);
      final world = bridge.encodedState;
      final changes = <Map<String, Object?>>[];
      final unsubscribe = bridge.onStateChange(changes.add);
      expect(await call('send', params: send), contains('"s", true'));
      expect(await call('send', params: send), contains('正在演绎'));
      expect(await call('stop'), contains('无法停止'));
      expect(scripts.join(), contains('"type":"reset"'));
      scripts.clear();
      gateway.stream!(delta: '甲', thinkingDelta: '秘密推理');
      gateway.stream!(delta: '乙');
      await tester.pump(const Duration(milliseconds: 49));
      expect(scripts, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(scripts.single, contains('velaria:story-stream'));
      expect(scripts.single, contains('"type":"delta","text":"甲乙"'));
      expect(scripts.single, isNot(contains('秘密推理')));
      gateway.stream!(delta: '过期');
      gateway.stream!(resetDraft: true, delta: '新稿');
      expect(scripts.last, contains('"type":"reset"'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(scripts.last, contains('"type":"delta","text":"新稿"'));
      expect(scripts.join(), isNot(contains('过期')));
      expect(changes, isEmpty);
      expect(bridge.encodedState, same(world));
      await tester.pump(const Duration(milliseconds: 600));
      expect(await call('stop', foreground: false), contains('不在前台'));
      expect(await call('stop'), contains('"s", true'));
      expect(gateway.stops, 1);
      expect(scripts.join(), contains('"type":"end"'));
      expect(bridge.story!.snapshot!['streaming'], isEmpty);
      gateway.reply.complete(stage.activeStage);
      await tester.pump();
      expect(await call('reroll'), contains('冷却'));
      bridge.sendAction('继续');
      expect(bridge.actionError, contains('冷却'));
      unsubscribe();
      detach();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('重生成受理即回执，末楼替换保留模式，隐藏与安全模式撤销增量', (tester) async {
      await open();
      stage.setImmersiveViewMode(true);
      final scripts = <String>[];
      final detach = bridge.story!.attach(scripts.add);
      expect(await call('reroll'), contains('"s", true'));
      expect(gateway.reply.isCompleted, isFalse);
      expect(bridge.story!.snapshot!['regenerating'], isTrue);
      gateway.stream!(delta: '未推送');
      detach();
      scripts.clear();
      await tester.pump(const Duration(milliseconds: 60));
      expect(scripts, isEmpty);
      final detachAgain = bridge.story!.attach(scripts.add);
      expect(scripts.single, contains('"streaming":"未推送"'));
      gateway.stream!(delta: '撤销');
      await gateway.setSafeMode(true);
      stage.syncStageSafety();
      await tester.pump(const Duration(milliseconds: 60));
      expect(scripts, hasLength(1));
      expect(stage.immersiveActive, isFalse);
      await gateway.setSafeMode(false);
      stage.syncStageSafety();
      final before = stage.activeStage!;
      gateway.reply.complete(
        before.copyWith(
          passages: [
            ...before.passages.take(84),
            const PassageVm(
              id: 'new',
              floor: 85,
              kind: StoryPassageKind.dialogue,
              content: '新结局',
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(stage.activeStage!.passages.last.id, 'new');
      expect(stage.immersiveActive, isTrue);
      expect(bridge.story!.snapshot!['generating'], isFalse);
      detachAgain();
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('阶段二：真原生 SQLite 剧本局内状态、分支回滚与原子提交', () {
    late Directory tempDir;
    late NativeVelariaGateway gateway;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('velaria-phase2-native-');
      gateway = await NativeVelariaGateway.open(
        databasePath: '${tempDir.path}/phase2.db',
        libraryPath: defaultLibPath,
        startBackgroundEventLoop: true,
        registerMemoryPressureObserver: false,
      );
    });

    tearDown(() async {
      await gateway.dispose();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'listScenarioKv / commitScenarioState 零 Token 写 tracker + commitKv、分支回滚与 sendMessage scenarioKvPatch 原子提交',
      () async {
        final dataId = await gateway.uploadAsset(
          Uint8List.fromList(
            utf8.encode('{"sword":{"name":"星铁短剑","atk":12}}'),
          ),
          'application/json',
        );
        final htmlId = await gateway.uploadAsset(
          Uint8List.fromList(utf8.encode('<div>游戏卡</div>')),
          'text/html',
        );
        final scenario = await gateway.putScenario(
          Scenario(
            workId: 'quest_phase2',
            title: '星铁冒险',
            openings: const ['启程。'],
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
            dataAssets: [
              ScenarioDataAsset(name: 'items', dataAssetId: dataId),
            ],
            uiBundleAssetId: htmlId,
          ),
        );

        final shell = AppShellController(gateway: gateway);
        final stageCtrl = StageSessionController(
          gateway: gateway,
          shell: shell,
        );
        addTearDown(() {
          stageCtrl.dispose();
          shell.dispose();
        });

        final created = await gateway.createSession(scenarioId: scenario.id);
        final sid = created.session.id;
        await stageCtrl.openSession(sid);

        // 1. 快照应包含 sessionId / workId / headCommitId / kvRevision / dataAssets / claims
        final initMicro = stageCtrl.cardBridge.getState();
        expect(initMicro['sessionId'], sid);
        expect(initMicro['workId'], 'quest_phase2');
        expect((initMicro['headCommitId'] as String).isNotEmpty, isTrue);
        expect(initMicro['kvRevision'], 0);
        expect(initMicro['dataAssets'], {'items': dataId});
        expect(initMicro['claims'], isA<List>());
        expect(stageCtrl.activeStage!.microAssetIds.contains(dataId), isTrue);

        // 初始 KV 为空
        expect(await gateway.listScenarioKv(sid), isEmpty);

        // 在第 1 层分叉出一条支线，用于稍后验证分支自动回滚
        final firstPassageId = stageCtrl.activeStage!.passages.first.id;
        final mainBranchId = stageCtrl.activeStage!.activeBranchId;
        await stageCtrl.branchFromPassage(firstPassageId, '支线测试');
        final sideBranchId = stageCtrl.activeStage!.activeBranchId;
        expect(sideBranchId, isNot(mainBranchId));

        // 2. 在支线上执行零 Token commitScenarioState（同时改 tracker:hp + commitKv）
        final commitRes = await stageCtrl.commitScenarioState(
          patch: const sdk.CognitivePatch(
            advanceMinutes: 15,
            claims: [
              sdk.Claim(
                subjectEntityId: '我',
                predicate: 'tracker:hp',
                value: '72',
              ),
            ],
          ),
          kvPatch: const [
            KvPatchItem(key: 'bag', value: ['火把', '铜币']),
            KvPatchItem(key: 'step', value: 1),
          ],
        );
        expect(commitRes['headCommitId'], isA<String>());
        expect(stageCtrl.scenarioKvRevision, greaterThanOrEqualTo(1));

        // 原地平滑刷新 WorldState：原生 A 层 trackers 与 B 层 WebView 快照同步更新
        final hpTracker = stageCtrl.activeStage!.trackers
            .firstWhere((t) => t.defId == 'hp');
        expect(hpTracker.numericValue, 72);
        expect(stageCtrl.cardBridge.getState()['生命'], 72);
        expect(
          stageCtrl.cardBridge.getState()['kvRevision'],
          stageCtrl.scenarioKvRevision,
        );

        final kvAfterCommit = await stageCtrl.listActiveScenarioKv();
        expect(kvAfterCommit['bag'], ['火把', '铜币']);
        expect(kvAfterCommit['step'], 1);

        // 3. sendMessage 带 scenarioKvPatch + prePatch（skipReply: true）单事务原子提交
        final outcome = await stageCtrl.sendMessage(
          '我挥剑劈开木箱。',
          prePatch: const sdk.CognitivePatch(
            claims: [
              sdk.Claim(
                subjectEntityId: '我',
                predicate: 'tracker:hp',
                value: '65',
              ),
            ],
          ),
          scenarioKvPatch: const [
            KvPatchItem(key: 'step', value: 2),
            KvPatchItem(key: 'bag', value: null), // 删除 bag
          ],
          outcomeBrief: '木箱破裂，体力下降',
          skipReply: true,
        );
        expect(outcome, SendMessageOutcome.sent);
        expect(
          stageCtrl.activeStage!.trackers
              .firstWhere((t) => t.defId == 'hp')
              .numericValue,
          65,
        );
        final kvAfterSend = await stageCtrl.listActiveScenarioKv();
        expect(kvAfterSend.containsKey('bag'), isFalse);
        expect(kvAfterSend['step'], 2);

        // 4. 切回主线：支线上的 tracker 与 commitKv 自动回滚！
        await stageCtrl.switchBranch(mainBranchId);
        expect(
          stageCtrl.activeStage!.trackers
              .firstWhere((t) => t.defId == 'hp')
              .numericValue,
          100,
        );
        expect(await stageCtrl.listActiveScenarioKv(), isEmpty);

        // 5. 切回支线：支线状态完整保留
        await stageCtrl.switchBranch(sideBranchId);
        expect(
          stageCtrl.activeStage!.trackers
              .firstWhere((t) => t.defId == 'hp')
              .numericValue,
          65,
        );
        expect((await stageCtrl.listActiveScenarioKv())['step'], 2);
      },
      skip: !nativeAvailable,
    );

    test(
      '真实原生受理回执：模型缺失/超大 KV 真正 reject、零副作用且不扣冷却；commitState 单次合并推送且可连续快速调用',
      () async {
        await gateway.setSafeMode(false);
        final htmlId = await gateway.uploadAsset(
          Uint8List.fromList(utf8.encode('<div>卡</div>')),
          'text/html',
        );
        final scenario = await gateway.putScenario(
          Scenario(
            workId: 'quest_receipt_sync',
            title: '受理回执测试',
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
              // 与保留键同名的自定义 Tracker，检验共享投影绝不被覆盖
              sdk.TrackerDef(
                key: 'fake_sid',
                label: 'sessionId',
                kind: sdk.TrackerKind.counter,
                min: 0,
                max: 999,
                initialValue: 777,
              ),
              sdk.TrackerDef(
                key: 'fake_claims',
                label: 'claims',
                kind: sdk.TrackerKind.text,
                initialValue: 'bad_override',
              ),
            ],
            uiBundleAssetId: htmlId,
          ),
        );

        final shell = AppShellController(gateway: gateway);
        final stageCtrl = StageSessionController(
          gateway: gateway,
          shell: shell,
        );
        addTearDown(() {
          stageCtrl.dispose();
          shell.dispose();
        });

        final created = await gateway.createSession(scenarioId: scenario.id);
        final sid = created.session.id;
        await stageCtrl.openSession(sid);

        // 0. 保留键保护：同名 Tracker 绝不能覆盖 sessionId / claims 等固定契约键
        final initState = stageCtrl.cardBridge.getState();
        expect(initState['sessionId'], sid);
        expect(initState['claims'], isA<List>());
        expect(initState['生命'], 100);

        // 1. 无模型时 commitAndSend(skipReply: false) 必须真正 reject，不触发成功回执/关面板，零副作用
        final noModelRes = await stageCtrl.cardBridge.handleAsyncBridgeMessage(
          jsonEncode({
            'type': 'scenarioCall',
            'id': 'sc_no_model',
            'method': 'commitAndSend',
            'params': {
              'text': '发动攻击',
              'patch': {
                'claims': [
                  {
                    'subjectEntityId': '我',
                    'predicate': 'tracker:hp',
                    'value': '55',
                  },
                ],
              },
              'kvPatch': {'gold': 999},
              'skipReply': false,
            },
          }),
          allowDispatch: false,
        );
        expect(noModelRes, contains('"sc_no_model", false'));
        expect(stageCtrl.cardBridge.actionReceipt.value?.ok, isFalse);
        expect(stageCtrl.cardBridge.actionSeqListenable.value, 0);
        expect(stageCtrl.activeStage!.passages, hasLength(1));
        expect(
          stageCtrl.activeStage!.trackers
              .firstWhere((t) => t.defId == 'hp')
              .numericValue,
          100,
        );
        expect(await gateway.listScenarioKv(sid), isEmpty);

        // 2. 紧接着（0ms 内）用超大 KV（> 256 KiB）走 skipReply: true，同样应 reject、零副作用且不扣冷却
        final hugeVal = 'x' * (260 * 1024);
        final hugeKvRes = await stageCtrl.cardBridge.handleAsyncBridgeMessage(
          jsonEncode({
            'type': 'scenarioCall',
            'id': 'sc_huge_kv',
            'method': 'commitAndSend',
            'params': {
              'text': '塞满背包',
              'patch': {
                'claims': [
                  {
                    'subjectEntityId': '我',
                    'predicate': 'tracker:hp',
                    'value': '40',
                  },
                ],
              },
              'kvPatch': {'huge': hugeVal},
              'skipReply': true,
            },
          }),
          allowDispatch: false,
        );
        expect(hugeKvRes, contains('"sc_huge_kv", false'));
        expect(hugeKvRes, isNot(contains('冷却')));
        expect(stageCtrl.cardBridge.actionSeqListenable.value, 0);
        expect(stageCtrl.activeStage!.passages, hasLength(1));
        expect(
          stageCtrl.activeStage!.trackers
              .firstWhere((t) => t.defId == 'hp')
              .numericValue,
          100,
        );
        expect(await gateway.listScenarioKv(sid), isEmpty);

        // 3. 前两次被拒均未扣冷却：紧接着（0ms 内）合法 skipReply: true 应立刻受理成功
        final validSendRes = await stageCtrl.cardBridge
            .handleAsyncBridgeMessage(
              jsonEncode({
                'type': 'scenarioCall',
                'id': 'sc_valid_send',
                'method': 'commitAndSend',
                'params': {
                  'text': '推开木门',
                  'kvPatch': {'door': 'open'},
                  'skipReply': true,
                },
              }),
              allowDispatch: false,
            );
        expect(validSendRes, contains('"sc_valid_send", true'));
        expect(validSendRes, contains('"ok":true'));
        expect(stageCtrl.cardBridge.actionReceipt.value?.ok, isTrue);
        expect(stageCtrl.cardBridge.actionSeqListenable.value, 1);
        // skipReply 在原生受理即刻返回，等待后台异步 loadSession 刷新完成
        for (var i = 0; i < 40 && stageCtrl.isGenerating; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(stageCtrl.activeStage!.passages, hasLength(2));
        expect((await stageCtrl.listActiveScenarioKv())['door'], 'open');

        // 4. 零 Token commitState：合并单次推送（吸收紧随而来的同源 EventPluginKvChanged，不双刷）
        final pushedStates = <Map<String, Object?>>[];
        final unsub = stageCtrl.cardBridge.onStateChange(pushedStates.add);
        addTearDown(unsub);
        final revBefore = stageCtrl.scenarioKvRevision;

        final commitRes = await stageCtrl.cardBridge.handleAsyncBridgeMessage(
          jsonEncode({
            'type': 'scenarioCall',
            'id': 'sc_single_push',
            'method': 'commitState',
            'params': {
              'patch': {
                'claims': [
                  {
                    'subjectEntityId': '我',
                    'predicate': 'tracker:hp',
                    'value': '88',
                  },
                ],
              },
              'kvPatch': {'stage': 'camp'},
            },
          }),
          allowDispatch: false,
        );
        expect(commitRes, contains('"sc_single_push", true'));
        // 等待原生后台事件轮询器消费完同源 EventPluginKvChanged，核对绝不二次推送
        await Future<void>.delayed(const Duration(milliseconds: 650));
        expect(pushedStates, hasLength(1));
        expect(stageCtrl.scenarioKvRevision, revBefore + 1);
        expect(pushedStates.single['生命'], 88);
        expect(pushedStates.single['kvRevision'], revBefore + 1);
        expect(pushedStates.single['sessionId'], sid);
        expect(pushedStates.single['claims'], isA<List>());

        // 5. 零 Token 状态读写不走 1.2s 发消息冷却：连点 6 次全部流畅成功
        final rapidFutures = <Future<String?>>[];
        for (var i = 1; i <= 6; i++) {
          rapidFutures.add(
            stageCtrl.cardBridge.handleAsyncBridgeMessage(
              jsonEncode({
                'type': 'scenarioCall',
                'id': 'sc_rapid_$i',
                'method': 'commitState',
                'params': {
                  'kvPatch': {'clicks': i},
                },
              }),
              allowDispatch: false,
            ),
          );
        }
        final rapidResults = await Future.wait(rapidFutures);
        for (var i = 0; i < 6; i++) {
          expect(rapidResults[i], contains('"sc_rapid_${i + 1}", true'));
        }
        expect((await stageCtrl.listActiveScenarioKv())['clicks'], 6);
      },
      skip: !nativeAvailable,
    );

    test('ScenarioDraft 脚本 ID 自动清理首尾句点与截断尾点，100% 通过后端校验', () async {
      expect(ScenarioDraft.sanitizeScriptId('v1.'), 'v1');
      expect(ScenarioDraft.sanitizeScriptId('...foo.bar...'), 'foo.bar');
      expect(ScenarioDraft.sanitizeScriptId('...'), '');
      final longWithDot = '${'a' * 55}.rest';
      final sanitizedLong = ScenarioDraft.sanitizeScriptId(longWithDot);
      expect(sanitizedLong, 'a' * 55);
      expect(sanitizedLong.endsWith('.'), isFalse);

      final scriptAssetId = await gateway.uploadAsset(
        Uint8List.fromList(utf8.encode('(e, api) => ({})')),
        'text/javascript',
      );
      final shell = AppShellController(gateway: gateway);
      final lib = LibraryController(gateway: gateway, shell: shell);
      addTearDown(() {
        lib.dispose();
        shell.dispose();
      });

      final draft = ScenarioDraft(
        lib,
        const Scenario(title: '脚本标识校验', openings: ['开场']),
      );
      addTearDown(draft.dispose);
      // 模拟导入 v1..js（去除 .js 后为 v1.）与非法全句点文件名
      draft.addScript(
        scriptAssetId: scriptAssetId,
        suggestedId: 'v1.',
        suggestedName: 'v1.',
      );
      draft.addScript(
        scriptAssetId: scriptAssetId,
        suggestedId: '...',
        suggestedName: '...',
      );
      draft.addScript(
        scriptAssetId: scriptAssetId,
        suggestedId: longWithDot,
        suggestedName: '超长脚本',
      );

      final saved = await gateway.putScenario(draft.scenario);
      expect(saved.scripts.map((s) => s.id).toList(), [
        'v1',
        'script_1',
        'a' * 55,
      ]);
    }, skip: !nativeAvailable);
  });

  group('阶段二：MicroFrontendBridge 剧本 B 层洁净桥', () {
    test('enableDispatchApi=false 注入洁净游戏卡 API 且绝不暴露 dispatch/requestUrl/kv', () {
      final html = buildSandboxedCardHtml(
        rawHtml: '<div>game</div>',
        theme: VelaTheme.stageLight,
        initialState: {
          'sessionId': 's1',
          'dataAssets': {'items': 'a' * 64},
        },
        enableDispatchApi: false,
      );
      expect(html, contains('__velariaResolveScenario'));
      expect(html, contains('data: Object.freeze('));
      expect(html, contains('state: Object.freeze('));
      expect(html, contains('commitState: function'));
      expect(html, contains('commitAndSend: function'));
      expect(html, contains('requestExpand: function'));
      expect(html, contains('_assertJsonValue'));
      expect(html, contains('_validateScenarioKvPatch'));
      expect(html, isNot(contains('_recentActions')));
      expect(html, isNot(contains('__velariaResolveDispatch')));
      expect(html, isNot(contains('requestUrl:')));
      expect(html, isNot(contains('dispatch: function')));
      expect(html, isNot(contains('kv: Object.freeze')));

      final extHtml = buildSandboxedCardHtml(
        rawHtml: '<div>ext</div>',
        theme: VelaTheme.stageLight,
        initialState: const {'pluginId': 'p1'},
        enableDispatchApi: true,
      );
      expect(extHtml, isNot(contains('requestExpand: function')));
    });

    test('Velaria.data / state / commitState / commitAndSend、节流、预览拒写与安全边界', () async {
      final dataAssetId = 'd' * 64;
      final kvStore = <String, Object?>{'gold': 10};
      final sentCalls = <Map<String, Object?>>[];
      sdk.CognitivePatch? lastPatch;
      List<sdk.KvPatchItem> lastKvPatch = const [];
      var now = Duration.zero;
      String? blockReason;

      final bridge = VelariaCardBridgeController(
        initialSessionId: 'sess_1',
        initialState: {
          'sessionId': 'sess_1',
          'workId': 'w1',
          'headCommitId': 'c1',
          'kvRevision': 0,
          'dataAssets': {'items': dataAssetId},
        },
        elapsed: () => now,
        actionBlockReason: ({required draft}) => blockReason,
        assetAccess: MicroAssetAccess(
          allowedAssetIds: () => {dataAssetId},
          read: (id) async => id == dataAssetId
              ? (
                  mimeType: 'application/json',
                  bytes: Uint8List.fromList(utf8.encode('{"potion":3}')),
                )
              : null,
        ),
        onScenarioListKv: () async => Map<String, Object?>.from(kvStore),
        onScenarioCommitState: ({patch, kvPatch = const []}) async {
          lastPatch = patch;
          lastKvPatch = kvPatch;
          for (final item in kvPatch) {
            if (item.value == null) {
              kvStore.remove(item.key);
            } else {
              kvStore[item.key] = item.value;
            }
          }
          return {'headCommitId': 'c2', 'trackers': const []};
        },
        onScenarioCommitAndSend: ({
          required text,
          patch,
          kvPatch = const [],
          outcomeBrief,
          skipReply = false,
        }) async {
          sentCalls.add({
            'text': text,
            'patch': patch,
            'kvPatch': kvPatch,
            'outcomeBrief': outcomeBrief,
            'skipReply': skipReply,
          });
        },
      );
      addTearDown(bridge.dispose);

      // 1. 外部扩展模式（allowDispatch: true）严禁调用 scenarioCall
      final blockedExt = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_0',
          'method': 'state.list',
          'params': {},
        }),
        allowDispatch: true,
      );
      expect(blockedExt, isNull);

      // 2. data.get（含缺失键返回 null）
      final dataHit = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_1',
          'method': 'data.get',
          'params': {'name': 'items'},
        }),
        allowDispatch: false,
      );
      expect(dataHit, contains('"sc_1", true, {"potion":3}'));

      final dataMiss = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_2',
          'method': 'data.get',
          'params': {'name': 'missing'},
        }),
        allowDispatch: false,
      );
      expect(dataMiss, contains('"sc_2", true, null'));

      // 3. state.list / state.get / state.set / state.delete
      final listJs = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_3',
          'method': 'state.list',
          'params': {},
        }),
        allowDispatch: false,
      );
      expect(listJs, contains('"gold":10'));

      final getMiss = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_4',
          'method': 'state.get',
          'params': {'key': 'none'},
        }),
        allowDispatch: false,
      );
      expect(getMiss, contains('"sc_4", true, null'));

      await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_5',
          'method': 'state.set',
          'params': {'key': 'flag', 'value': true},
        }),
        allowDispatch: false,
      );
      expect(kvStore['flag'], isTrue);

      await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_6',
          'method': 'state.delete',
          'params': {'key': 'flag'},
        }),
        allowDispatch: false,
      );
      expect(kvStore.containsKey('flag'), isFalse);

      // 4. commitState 同时兼容 kvPatch 对象和数组格式，以及 patch
      final commitObj = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_7',
          'method': 'commitState',
          'params': {
            'patch': {
              'advanceMinutes': 5,
              'claims': [
                {
                  'subjectEntityId': '我',
                  'predicate': 'tracker:hp',
                  'value': '80',
                },
              ],
            },
            'kvPatch': {'gold': 25, 'oldKey': null},
          },
        }),
        allowDispatch: false,
      );
      expect(commitObj, contains('"ok":true'));
      expect(commitObj, contains('"headCommitId":"c2"'));
      expect(lastPatch?.advanceMinutes, 5);
      expect(lastKvPatch.map((e) => (e.key, e.value)), [
        ('gold', 25),
        ('oldKey', null),
      ]);

      final commitArr = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_8',
          'method': 'commitState',
          'params': {
            'kvPatch': [
              {'key': 'gold', 'value': 30},
            ],
          },
        }),
        allowDispatch: false,
      );
      expect(commitArr, contains('"ok":true'));
      expect(kvStore['gold'], 30);

      // 5. 隐藏面板 & 生成中均明确拒绝 commitState 和 commitAndSend
      final hiddenCommit = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_9',
          'method': 'commitState',
          'params': {'kvPatch': {'gold': 99}},
        }),
        allowDispatch: false,
        foreground: false,
      );
      expect(hiddenCommit, contains('"sc_9", false'));
      expect(hiddenCommit, contains('不在前台'));

      blockReason = '正在演绎中，请稍候';
      final busyCommit = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_10',
          'method': 'commitState',
          'params': {'kvPatch': {'gold': 99}},
        }),
        allowDispatch: false,
      );
      expect(busyCommit, contains('"sc_10", false'));
      expect(busyCommit, contains('正在演绎中'));
      blockReason = null;

      // 6. commitAndSend 原子发送 + velaria:action 回执 + 1.2s 节流保护
      final sendOk = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_11',
          'method': 'commitAndSend',
          'params': {
            'text': ' 拔剑迎敌 ',
            'kvPatch': {'combo': 1},
            'outcomeBrief': '先手命中',
            'skipReply': true,
          },
        }),
        allowDispatch: false,
      );
      expect(sendOk, contains('velaria:action'));
      expect(sendOk, contains('"ok":true'));
      expect(sentCalls, hasLength(1));
      expect(sentCalls.single['text'], '拔剑迎敌');
      expect(sentCalls.single['outcomeBrief'], '先手命中');
      expect(sentCalls.single['skipReply'], isTrue);
      expect(bridge.actionReceipt.value?.ok, isTrue);

      // 500ms 内再次触发应被 1.2s 冷却拒绝
      now = const Duration(milliseconds: 500);
      final sendCooling = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_12',
          'method': 'commitAndSend',
          'params': {'text': '连击'},
        }),
        allowDispatch: false,
      );
      expect(sendCooling, contains('"sc_12", false'));
      expect(sendCooling, contains('冷却'));
      expect(sendCooling, contains('velaria:action'));
      expect(sentCalls, hasLength(1));

      // 7. 预览态只读桥（无 onScenarioCommitState / onScenarioCommitAndSend）拒绝写操作但放行 data.get
      final previewBridge = VelariaCardBridgeController(
        initialState: {
          'dataAssets': {'items': dataAssetId},
        },
        assetAccess: MicroAssetAccess(
          allowedAssetIds: () => {dataAssetId},
          read: (_) async => (
            mimeType: 'application/json',
            bytes: Uint8List.fromList(utf8.encode('{"preview":true}')),
          ),
        ),
        actionBlockReason: ({required draft}) => '预览未发送',
      );
      addTearDown(previewBridge.dispose);

      final previewData = await previewBridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'pv_1',
          'method': 'data.get',
          'params': {'name': 'items'},
        }),
        allowDispatch: false,
      );
      expect(previewData, contains('{"preview":true}'));

      final previewWrite = await previewBridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'pv_2',
          'method': 'commitState',
          'params': {'kvPatch': {'x': 1}},
        }),
        allowDispatch: false,
      );
      expect(previewWrite, contains('"pv_2", false'));
      expect(previewWrite, contains('预览'));
    });

    test('畸形补丁整批拒绝：缺 value / 未知字段 / NaN / CognitivePatch 非法字段均零删除、零部分生效', () async {
      final kvStore = <String, Object?>{'gold': 100};
      var commitCalls = 0;
      final bridge = VelariaCardBridgeController(
        initialSessionId: 'sess_strict',
        onScenarioListKv: () async => Map<String, Object?>.from(kvStore),
        onScenarioCommitState: ({patch, kvPatch = const []}) async {
          commitCalls += 1;
          for (final item in kvPatch) {
            if (item.value == null) {
              kvStore.remove(item.key);
            } else {
              kvStore[item.key] = item.value;
            }
          }
          return {'headCommitId': 'c_next'};
        },
      );
      addTearDown(bridge.dispose);

      // 1. Dart 解析器直接拦截 NaN / Infinity / 拼错字段缺 value / 未知字段
      expect(
        () => parseScenarioKvPatch({'x': double.nan}),
        throwsFormatException,
      );
      expect(
        () => parseScenarioKvPatch([
          {'key': 'x', 'value': double.infinity},
        ]),
        throwsFormatException,
      );
      expect(
        () => parseScenarioKvPatch([
          {'key': 'gold', 'val': 50},
        ]),
        throwsFormatException,
      );
      expect(
        () => parseScenarioKvPatch([
          {'key': 'gold', 'value': 50, 'extra': 1},
        ]),
        throwsFormatException,
      );

      // 2. state.set 缺 value 绝不能静默删除已有键
      final missingValSet = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'bad_set',
          'method': 'state.set',
          'params': {'key': 'gold'},
        }),
        allowDispatch: false,
      );
      expect(missingValSet, contains('"bad_set", false'));
      expect(kvStore['gold'], 100);

      // 3. kvPatch 数组拼错字段（含前面合法项 + 后面畸形项）必须整批拒绝、零生效
      final typoKvPatch = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'bad_kv_arr',
          'method': 'commitState',
          'params': {
            'kvPatch': [
              {'key': 'silver', 'value': 10},
              {'key': 'gold', 'val': 200},
            ],
          },
        }),
        allowDispatch: false,
      );
      expect(typoKvPatch, contains('"bad_kv_arr", false'));
      expect(kvStore, {'gold': 100});

      // 4. CognitivePatch 顶层未知字段 & 嵌套未知字段 & 非法类型均整批拒绝，同批 kvPatch 也不生效
      final malformedPatches = <Map<String, Object?>>[
        {'unknownTop': 1},
        {'advanceMinutes': '5'},
        {'advanceMinutes': 1.5},
        {'advanceMinutes': null},
        {'claims': null},
        {'edges': null},
        {'entities': null},
        {'invalidateEdgeIds': null},
        {'knowledge': null},
        {'threads': null},
        {
          'claims': [
            {
              'subjectEntityId': '我',
              'predicate': 'tracker:hp',
              'value': null,
            },
          ],
        },
        {
          'claims': [
            {
              'subjectEntityId': '我',
              'predicate': 'tracker:hp',
              'value': '50',
              'evidences': null,
            },
          ],
        },
        {
          'entities': [
            {'name': '路人', 'aliases': null},
          ],
        },
        {
          'claims': [
            {
              'subjectEntityId': '我',
              'predicate': 'tracker:hp',
              'value': '50',
              'extraField': true,
            },
          ],
        },
        {
          'claims': [
            {
              'subjectEntityId': '我',
              'predicate': 'p',
              'value': 'v',
              'evidence': {'nodeId': 'n1', 'typo': 1},
            },
          ],
        },
        {
          'threads': [
            {'title': '线索', 'bogus': 1},
          ],
        },
        {
          'entities': [
            {'name': '路人', 'unknownKey': 'x'},
          ],
        },
        {
          'knowledge': [
            {'claimId': 'c1', 'entityId': 'e1', 'badKey': 2},
          ],
        },
        {
          'edges': [
            {'fromClaimId': 'a', 'toClaimId': 'b', 'extra': 3},
          ],
        },
      ];
      for (var i = 0; i < malformedPatches.length; i++) {
        final res = await bridge.handleAsyncBridgeMessage(
          jsonEncode({
            'type': 'scenarioCall',
            'id': 'bad_patch_$i',
            'method': 'commitState',
            'params': {
              'patch': malformedPatches[i],
              'kvPatch': {'shouldNotWrite': i},
            },
          }),
          allowDispatch: false,
        );
        expect(res, contains('"bad_patch_$i", false'));
      }
      expect(commitCalls, 0);
      expect(kvStore, {'gold': 100});

      // 5. 可空字段显式 null 仍合法放行，且 kvPatch 显式 null 删除继续正常生效
      final validNullable = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'ok_nullable',
          'method': 'commitState',
          'params': {
            'patch': {
              'claims': [
                {
                  'subjectEntityId': '我',
                  'predicate': 'tracker:hp',
                  'value': '80',
                  'sceneTag': null,
                  'evidence': null,
                },
              ],
            },
            'kvPatch': {'gold': null},
          },
        }),
        allowDispatch: false,
      );
      expect(validNullable, contains('"ok_nullable", true'));
      expect(commitCalls, 1);
      expect(kvStore.containsKey('gold'), isFalse);
    });

    test('切分支主动 reject 旧在途 Promise 并推送新快照；skipReply 刷新失败不谎称失败；共享投影不被同名 Tracker 覆盖', () async {
      // 1. 切分支主动结束旧在途 scenarioCall Promise
      final evalLog = <String>[];
      final hostScripts = <String>[];
      final pushedStates = <Map<String, Object?>>[];
      final stuckRead = Completer<Map<String, Object?>>();

      final bridge = VelariaCardBridgeController(
        initialSessionId: 'sess_branch',
        initialState: const {
          'sessionId': 'sess_branch',
          'headCommitId': 'commit_a',
        },
        onEvaluateJs: evalLog.add,
        onScenarioListKv: () => stuckRead.future,
      );
      addTearDown(bridge.dispose);
      bridge.hostScriptListenable.addListener(() {
        final s = bridge.hostScriptListenable.value?.script;
        if (s != null) hostScripts.add(s);
      });
      bridge.onStateChange(pushedStates.add);

      final inFlight = bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_old_branch',
          'method': 'state.list',
          'params': {},
        }),
        allowDispatch: false,
      );
      await Future<void>.delayed(Duration.zero);

      // 同会话切分支：立即主动 reject 旧 Promise，并推送新分支快照
      bridge.resetForSession(
        sessionId: 'sess_branch',
        initialState: const {
          'sessionId': 'sess_branch',
          'headCommitId': 'commit_b',
        },
      );
      expect(
        evalLog.any(
          (js) =>
              js.contains('"sc_old_branch", false') &&
              js.contains('会话分支已切换') &&
              js.contains('__velariaRejectPendingScenario'),
        ),
        isTrue,
      );
      expect(hostScripts, isNotEmpty);
      expect(pushedStates.last['headCommitId'], 'commit_b');

      // 旧 Future 随后返回也不会 resolve true，而是返回明确 reject
      stuckRead.complete({'stale': 1});
      final lateResult = await inFlight;
      expect(lateResult, contains('"sc_old_branch", false'));
      expect(lateResult, contains('会话分支已切换'));

      // 2. skipReply: true 在原生受理后即刻返回（不等待后续 loadSession），且刷新失败仅轻提示不谎称失败
      final reloadGate = Completer<void>();
      final gw = _SkipReplyRefreshFailGateway()
        ..failSkipReplyReload = true
        ..reloadGate = reloadGate;
      addTearDown(gw.dispose);
      final shell = AppShellController(gateway: gw);
      await gw.setSafeMode(false);
      final stage = StageSessionController(gateway: gw, shell: shell);
      addTearDown(() {
        stage.dispose();
        shell.dispose();
      });
      await stage.openSession('sess_wugang_1');

      final res = await stage.cardBridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_skip_reload_fail',
          'method': 'commitAndSend',
          'params': {'text': '记录一步棋', 'skipReply': true},
        }),
        allowDispatch: false,
      );
      // 此时 loadSession 仍卡在 reloadGate 上，但 commitAndSend 已在原生受理后即刻返回 ok: true
      expect(reloadGate.isCompleted, isFalse);
      expect(res, contains('"sc_skip_reload_fail", true'));
      expect(res, contains('"ok":true'));
      expect(stage.cardBridge.actionReceipt.value?.ok, isTrue);

      reloadGate.complete();
      for (var i = 0; i < 40 && stage.isGenerating; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(shell.statusToast, '行动已提交，请刷新视图');

      // 2b. 开启导演预审时调用 commitAndSend({text: '出发'}) 直接进入真实发送，不走导演预审假受理
      gw.failSkipReplyReload = false;
      gw.reloadGate = null;
      stage.syncNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await stage.updateToggles(
        enableDirector: true,
        directorPreview: true,
      );
      expect(stage.isDirectorPreviewEnabled, isTrue);
      final sendCountBefore = gw.sendCalls;
      // 跳过前一次 commitAndSend 的 1.2s 冷却
      await Future<void>.delayed(const Duration(milliseconds: 1250));
      final directSendRes = await stage.cardBridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'sc_bypass_preview',
          'method': 'commitAndSend',
          'params': {'text': '出发'},
        }),
        allowDispatch: false,
      );
      expect(directSendRes, contains('"sc_bypass_preview", true'));
      expect(directSendRes, contains('"ok":true'));
      expect(stage.pendingDirectorPreview, isNull);
      expect(gw.sendCalls, sendCountBefore + 1);
      for (var i = 0; i < 40 && stage.isGenerating; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      // 2c. 切分支加载期间到达的 EventPluginKvChanged 不丢弃，切换完成后自动补刷最新 headCommitId 与 kvRevision
      final raceGw = _BranchKvRaceGateway();
      addTearDown(raceGw.dispose);
      final raceShell = AppShellController(gateway: raceGw);
      final raceStage = StageSessionController(
        gateway: raceGw,
        shell: raceShell,
      );
      addTearDown(() {
        raceStage.dispose();
        raceShell.dispose();
      });
      await raceStage.openSession('sess_wugang_1');
      final raceSid = raceStage.activeStage!.session.id;
      final firstPassageId = raceStage.activeStage!.passages.first.id;
      final mainBranchId = raceStage.activeStage!.activeBranchId;
      await raceStage.branchFromPassage(firstPassageId, '竞态支线');

      final switchGate = Completer<void>();
      raceGw.switchGate = switchGate;
      raceGw.worldStateHeadCommitId = 'commit_after_kv_race';
      final switchFuture = raceStage.switchBranch(mainBranchId);
      await Future<void>.delayed(Duration.zero);
      expect(raceStage.isSwitchingSession, isTrue);

      // 切换进行中到达同会话 EventPluginKvChanged
      raceGw.emitScenarioKvChanged(raceSid);
      await Future<void>.delayed(Duration.zero);

      switchGate.complete();
      await switchFuture;
      for (var i = 0; i < 40 && raceGw.loadWorldStateCalls == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(raceGw.loadWorldStateCalls, greaterThanOrEqualTo(1));
      expect(raceStage.scenarioKvRevision, 1);
      expect(raceStage.cardBridge.getState()['kvRevision'], 1);
      expect(
        raceStage.cardBridge.getState()['headCommitId'],
        'commit_after_kv_race',
      );

      // 3. 共享投影 buildMicroFrontendState：所有 16 个保留键（含 presentation/initialTab）均不被同名 Tracker 覆盖
      final reservedLabels = const [
        'sessionId',
        'workId',
        'headCommitId',
        'kvRevision',
        'assets',
        'dataAssets',
        'time',
        '时钟',
        '层数',
        'suggestions',
        'trackers',
        'entities',
        'threads',
        'claims',
        'presentation',
        'initialTab',
      ];
      final collidingTrackers = [
        for (final label in reservedLabels)
          TrackerValueVm(
            defId: 'tr_$label',
            label: label,
            kind: TrackerKind.text,
            textValue: 'POISON_$label',
          ),
        const TrackerValueVm(
          defId: 'tr_hp',
          label: '生命',
          kind: TrackerKind.numeric,
          numericValue: 73,
        ),
      ];
      final projected = buildMicroFrontendState(
        sessionId: 'real_sid',
        workId: 'real_work',
        headCommitId: 'real_head',
        kvRevision: 4,
        clockLabel: '第 1 日 08:00',
        floorCount: 3,
        assets: const {'bg': 'a1'},
        dataAssets: const {'cfg': 'd1'},
        suggestions: const ['查看四周'],
        trackers: collidingTrackers,
        rawTrackers: const [],
        entities: const [],
        rawClaims: const [],
        rawThreads: const [],
        entityNameById: const {},
        knownClaimIds: const {},
        strict: true,
      );
      expect(projected['sessionId'], 'real_sid');
      expect(projected['workId'], 'real_work');
      expect(projected['headCommitId'], 'real_head');
      expect(projected['kvRevision'], 4);
      expect(projected['assets'], {'bg': 'a1'});
      expect(projected['dataAssets'], {'cfg': 'd1'});
      expect(projected['time'], '第 1 日 08:00');
      expect(projected['时钟'], '第 1 日 08:00');
      expect(projected['层数'], 3);
      expect(projected['suggestions'], ['查看四周']);
      expect(projected['trackers'], isA<List>());
      expect(projected['entities'], isA<List>());
      expect(projected['threads'], isA<List>());
      expect(projected['claims'], isA<List>());
      expect(projected['presentation'], 'inline');
      expect(projected['initialTab'], isNull);
      expect(projected['生命'], 73);
    });

    test('Velaria.requestExpand 权限边界、参数校验与零副作用（不写 KV、不产生 Commit、不调模型）', () async {
      final expandTabs = <String?>[];
      var commitCalls = 0;
      var sendCalls = 0;
      String? blockReason;

      final bridge = VelariaCardBridgeController(
        initialSessionId: 'sess_expand_1',
        initialState: const {
          'sessionId': 'sess_expand_1',
          'presentation': 'inline',
          'initialTab': null,
        },
        actionBlockReason: ({required draft}) => blockReason,
        onScenarioCommitState: ({patch, kvPatch = const []}) async {
          commitCalls += 1;
          return const {};
        },
        onScenarioCommitAndSend: ({
          required text,
          patch,
          kvPatch = const [],
          outcomeBrief,
          skipReply = false,
        }) async {
          sendCalls += 1;
        },
      );
      addTearDown(bridge.dispose);

      // 1. 只读预览态（未注册 onRequestExpand）：返回 {ok: false, error}
      final noHandlerJs = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'ex_1',
          'method': 'requestExpand',
          'params': {'tab': 'map'},
        }),
        allowDispatch: false,
      );
      expect(noHandlerJs, contains('"ok":false'));
      expect(noHandlerJs, contains('error'));

      // 挂载宿主回调
      bridge.onRequestExpand = (tab) {
        expandTabs.add(tab);
        return null;
      };

      // 2. 扩展模式（allowDispatch: true）：彻底拒收 scenarioCall
      final extBlocked = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'ex_ext',
          'method': 'requestExpand',
          'params': {'tab': 'map'},
        }),
        allowDispatch: true,
      );
      expect(extBlocked, isNull);
      expect(expandTabs, isEmpty);

      // 3. 隐藏面板（foreground: false）：静默拒收并返回 {ok: false, error}
      final hiddenJs = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'ex_hidden',
          'method': 'requestExpand',
          'params': {'tab': 'map'},
        }),
        allowDispatch: false,
        foreground: false,
      );
      expect(hiddenJs, contains('"ok":false'));
      expect(expandTabs, isEmpty);

      // 4. 非法 tab（非字符串、空白字符串、超 64 字符）返回 {ok: false, error}
      for (final badTab in <Object>[123, '   ', 'a' * 65]) {
        final badJs = await bridge.handleAsyncBridgeMessage(
          jsonEncode({
            'type': 'scenarioCall',
            'id': 'ex_bad',
            'method': 'requestExpand',
            'params': {'tab': badTab},
          }),
          allowDispatch: false,
        );
        expect(badJs, contains('"ok":false'));
      }
      expect(expandTabs, isEmpty);

      // 5. 合法调用：无参展开（tab: null）与带 tab 展开（≤64 字符）
      final okNoTab = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'ex_ok_null',
          'method': 'requestExpand',
          'params': {'tab': null},
        }),
        allowDispatch: false,
      );
      expect(okNoTab, contains('"ok":true'));

      final okWithTab = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'ex_ok_tab',
          'method': 'requestExpand',
          'params': {'tab': '  map  '},
        }),
        allowDispatch: false,
      );
      expect(okWithTab, contains('"ok":true'));
      expect(expandTabs, [null, 'map']);

      // 6. 零副作用：绝不写 KV、不产生 Commit、不调用模型、不污染行动回执
      expect(commitCalls, 0);
      expect(sendCalls, 0);
      expect(bridge.actionReceipt.value, isNull);
      expect(bridge.actionSeqListenable.value, 0);

      // 7. 只读/阻断态（actionBlockReason 返回非空）拒绝展开
      blockReason = '当前为只读预览';
      final blockedJs = await bridge.handleAsyncBridgeMessage(
        jsonEncode({
          'type': 'scenarioCall',
          'id': 'ex_blocked',
          'method': 'requestExpand',
          'params': {'tab': 'map'},
        }),
        allowDispatch: false,
      );
      expect(blockedJs, contains('"ok":false'));
      expect(blockedJs, contains('只读预览'));
      expect(expandTabs, [null, 'map']);
    });
  });

  group('W0-A2：Velaria.requestExpand 舞台大屏直达与 presentation/initialTab 生命周期', () {
    testWidgets(
      '桌面内联调用 requestExpand(map) 一键展开 1280px 大屏并透传 presentation/initialTab，已展开再调用派发 velaria:navigate，关闭/切会话清空 initialTab',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1440, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);
        final shell = AppShellController(gateway: gw);
        final stageCtrl = StageSessionController(gateway: gw, shell: shell);
        final libCtrl = LibraryController(gateway: gw, shell: shell);
        final settingsCtrl = SettingsController(gateway: gw, shell: shell);
        addTearDown(() {
          stageCtrl.dispose();
          libCtrl.dispose();
          settingsCtrl.dispose();
          shell.dispose();
        });
        await settingsCtrl.loadAll();
        await stageCtrl.openSession('sess_wugang_1');

        final hostScripts = <String>[];
        stageCtrl.cardBridge.hostScriptListenable.addListener(() {
          final s = stageCtrl.cardBridge.hostScriptListenable.value?.script;
          if (s != null) hostScripts.add(s);
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildVelaThemeData(VelaTheme.stageLight),
            home: Scaffold(
              body: StagePage(
                shellController: shell,
                stageController: stageCtrl,
                libraryController: libCtrl,
                settingsController: settingsCtrl,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 0. 安全模式下调用 requestExpand 返回 {ok: false, error} 且绝不展开大屏
        final safeRejected = await stageCtrl.cardBridge
            .handleAsyncBridgeMessage(
              jsonEncode({
                'type': 'scenarioCall',
                'id': 'ex_safe',
                'method': 'requestExpand',
                'params': {'tab': 'map'},
              }),
              allowDispatch: false,
            );
        await tester.pumpAndSettle();
        expect(safeRejected, contains('"ok":false'));
        expect(find.byKey(const Key('vela_stage_full_card')), findsNothing);

        // 关闭安全模式，确认内联态初始字段
        await settingsCtrl.setSafeMode(false);
        await tester.pumpAndSettle();
        expect(stageCtrl.cardBridge.getState()['presentation'], 'inline');
        expect(stageCtrl.cardBridge.getState()['initialTab'], isNull);

        // 1. 内联态调用 Velaria.requestExpand('map') -> 展开 1280px 大屏且新大屏收到 presentation='sheet' + initialTab='map'
        final expandRes = await stageCtrl.cardBridge.handleAsyncBridgeMessage(
          jsonEncode({
            'type': 'scenarioCall',
            'id': 'ex_inline_map',
            'method': 'requestExpand',
            'params': {'tab': 'map'},
          }),
          allowDispatch: false,
        );
        expect(expandRes, contains('"ok":true'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('vela_stage_full_card')), findsOneWidget);
        expect(stageCtrl.cardBridge.getState()['presentation'], 'sheet');
        expect(stageCtrl.cardBridge.getState()['initialTab'], 'map');
        expect(
          find.descendant(
            of: find.byKey(const Key('vela_stage_full_card')),
            matching: find.byType(MicroFrontendCardHost),
          ),
          findsOneWidget,
        );

        // 2. 已展开态再次调用 Velaria.requestExpand('quests') -> 派发 velaria:navigate，绝不重开弹窗
        hostScripts.clear();
        final navRes = await stageCtrl.cardBridge.handleAsyncBridgeMessage(
          jsonEncode({
            'type': 'scenarioCall',
            'id': 'ex_nav_quests',
            'method': 'requestExpand',
            'params': {'tab': 'quests'},
          }),
          allowDispatch: false,
        );
        expect(navRes, contains('"ok":true'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_stage_full_card')), findsOneWidget);
        expect(
          hostScripts,
          contains(
            "window.dispatchEvent(new CustomEvent('velaria:navigate', {detail: {\"tab\":\"quests\"}}));",
          ),
        );

        // 3. 关闭大屏后恢复 inline 且清空 initialTab
        Navigator.of(
          tester.element(find.byKey(const Key('vela_stage_full_card'))),
        ).pop();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_stage_full_card')), findsNothing);
        expect(stageCtrl.cardBridge.getState()['presentation'], 'inline');
        expect(stageCtrl.cardBridge.getState()['initialTab'], isNull);

        // 4. 再次展开并在展开期间切换会话 -> initialTab 立即清空
        await stageCtrl.cardBridge.handleAsyncBridgeMessage(
          jsonEncode({
            'type': 'scenarioCall',
            'id': 'ex_before_switch',
            'method': 'requestExpand',
            'params': {'tab': 'bag'},
          }),
          allowDispatch: false,
        );
        await tester.pumpAndSettle();
        expect(stageCtrl.cardBridge.getState()['initialTab'], 'bag');

        await stageCtrl.openSession('sess_bailu_1');
        await tester.pumpAndSettle();
        expect(stageCtrl.cardBridge.getState()['initialTab'], isNull);
        expect(stageCtrl.cardBridge.getState()['presentation'], 'inline');

        // 清理打开的抽屉
        Navigator.of(tester.element(find.text('互动卡已关闭'))).pop();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '移动端底抽屉挂载 presentation=mobile_sheet，调用 requestExpand(map) 派发 velaria:navigate 不重开弹窗',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);
        final shell = AppShellController(gateway: gw);
        final stageCtrl = StageSessionController(gateway: gw, shell: shell);
        final libCtrl = LibraryController(gateway: gw, shell: shell);
        final settingsCtrl = SettingsController(gateway: gw, shell: shell);
        addTearDown(() {
          stageCtrl.dispose();
          libCtrl.dispose();
          settingsCtrl.dispose();
          shell.dispose();
        });
        await settingsCtrl.loadAll();
        await settingsCtrl.setSafeMode(false);
        await stageCtrl.openSession('sess_wugang_1');

        final hostScripts = <String>[];
        stageCtrl.cardBridge.hostScriptListenable.addListener(() {
          final s = stageCtrl.cardBridge.hostScriptListenable.value?.script;
          if (s != null) hostScripts.add(s);
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildVelaThemeData(VelaTheme.stageLight),
            home: Scaffold(
              body: StagePage(
                shellController: shell,
                stageController: stageCtrl,
                libraryController: libCtrl,
                settingsController: settingsCtrl,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 打开移动端玩法状态与互动卡抽屉
        await tester.tap(find.byKey(const Key('vela_stage_mobile_hud_toggle')));
        await tester.pumpAndSettle();

        expect(stageCtrl.cardBridge.getState()['presentation'], 'mobile_sheet');
        expect(stageCtrl.cardBridge.getState()['initialTab'], isNull);
        expect(find.byType(MicroFrontendCardHost), findsOneWidget);

        // 移动端抽屉内调用 requestExpand('map') -> 派发 velaria:navigate 且不重开弹窗
        hostScripts.clear();
        final navRes = await stageCtrl.cardBridge.handleAsyncBridgeMessage(
          jsonEncode({
            'type': 'scenarioCall',
            'id': 'ex_mobile_map',
            'method': 'requestExpand',
            'params': {'tab': 'map'},
          }),
          allowDispatch: false,
        );
        expect(navRes, contains('"ok":true'));
        await tester.pumpAndSettle();

        expect(find.byType(MicroFrontendCardHost), findsOneWidget);
        expect(find.byKey(const Key('vela_stage_full_card')), findsNothing);
        expect(
          hostScripts,
          contains(
            "window.dispatchEvent(new CustomEvent('velaria:navigate', {detail: {\"tab\":\"map\"}}));",
          ),
        );

        // 关闭移动抽屉后恢复 inline
        Navigator.of(
          tester.element(find.byType(MicroFrontendCardHost)),
        ).pop();
        await tester.pumpAndSettle();
        expect(stageCtrl.cardBridge.getState()['presentation'], 'inline');
        expect(stageCtrl.cardBridge.getState()['initialTab'], isNull);
      },
    );
  });

  group('阶段二：舞台顶栏直达大屏、安全模式门控与导入预览卡', () {
    testWidgets('桌面端顶栏任意楼层一键直达 1280px 互动大屏，安全模式带锁灰态直达引导', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final gw = DemoVelariaGateway();
      addTearDown(gw.dispose);
      final shell = AppShellController(gateway: gw);
      final stageCtrl = StageSessionController(gateway: gw, shell: shell);
      final libCtrl = LibraryController(gateway: gw, shell: shell);
      final settingsCtrl = SettingsController(gateway: gw, shell: shell);
      addTearDown(() {
        stageCtrl.dispose();
        libCtrl.dispose();
        settingsCtrl.dispose();
        shell.dispose();
      });
      await settingsCtrl.loadAll();

      // 主演示会话 sess_wugang_1 拥有 HTML 互动卡
      await stageCtrl.openSession('sess_wugang_1');
      expect(stageCtrl.activeStage!.hasMicroFrontend, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageLight),
          home: Scaffold(
            body: StagePage(
              shellController: shell,
              stageController: stageCtrl,
              libraryController: libCtrl,
              settingsController: settingsCtrl,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 安全模式默认开启：顶栏互动面板按钮存在且呈带锁状态，点击跳转到设置页
      final topBtn = find.byKey(const Key('vela_stage_interactive_panel_btn'));
      expect(topBtn, findsOneWidget);
      expect(
        find.descendant(
          of: topBtn,
          matching: find.byIcon(Icons.lock_outline_rounded),
        ),
        findsOneWidget,
      );
      await tester.tap(topBtn);
      await tester.pumpAndSettle();
      expect(shell.destination, VelaDestination.settings);
      expect(find.byKey(const Key('vela_stage_full_card')), findsNothing);

      // 2. 关闭安全模式：按钮解锁，点一下直接打开 1280px 宽屏互动抽屉
      await settingsCtrl.setSafeMode(false);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: topBtn,
          matching: find.byIcon(Icons.widgets_outlined),
        ),
        findsOneWidget,
      );
      await tester.tap(topBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_stage_full_card')), findsOneWidget);

      // 3. 切换到无 HTML 互动卡的剧目（sess_bailu_1），顶栏不显示互动面板按钮
      Navigator.of(
        tester.element(find.byKey(const Key('vela_stage_full_card'))),
      ).pop();
      await tester.pumpAndSettle();
      await stageCtrl.openSession('sess_bailu_1');
      await tester.pumpAndSettle();
      expect(stageCtrl.activeStage!.hasMicroFrontend, isFalse);
      expect(topBtn, findsNothing);
    });

    testWidgets('剧本导入预览确认卡显示脚本数、数据表数徽章与安全模式运行提示', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final tempDir = Directory.systemTemp.createTempSync('velaria-preview-');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final fakePack = File('${tempDir.path}/card.vela')..writeAsBytesSync([1]);

      final prevSelector = FileSelectorPlatform.instance;
      final mockSelector = _MockFileSelector()
        ..selection = XFile(fakePack.path, name: 'card.vela');
      FileSelectorPlatform.instance = mockSelector;
      addTearDown(() => FileSelectorPlatform.instance = prevSelector);

      final gw = _PreviewGateway(
        const ScenarioPackagePreview(
          title: '深海潜艇',
          workId: 'sub',
          version: '1.2.0',
          summary: '自带战斗数据与脚本规则。',
          hasUi: true,
          hasScripts: true,
          scriptCount: 2,
          dataAssetCount: 3,
          assetCount: 6,
          totalAssetBytes: 4096,
        ),
      );
      addTearDown(gw.dispose);
      final shell = AppShellController(gateway: gw);
      shell.selectDestination(VelaDestination.library);
      final lib = LibraryController(gateway: gw, shell: shell);
      final stage = StageSessionController(gateway: gw, shell: shell);
      final settings = SettingsController(gateway: gw, shell: shell);
      addTearDown(() {
        lib.dispose();
        stage.dispose();
        settings.dispose();
        shell.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.workshopLight),
          home: Scaffold(body: ScenarioShelf(lib, stage, settings)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('导入 .vela'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('scenario_import_preview')), findsOneWidget);
      expect(find.text('脚本 2 个'), findsOneWidget);
      expect(find.text('数据表 3 份'), findsOneWidget);
      expect(
        find.text('含本局专属脚本，仅在关闭安全模式时运行'),
        findsOneWidget,
      );
    });
  });

  group('阶段二：工作台保留与增删 dataAssets / scripts 及音频贴图导入', () {
    testWidgets('工作台保留既有 dataAssets 与 scripts 不丢失，支持导入/改名/改事件/删除与音频导入', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final gw = DemoVelariaGateway();
      addTearDown(gw.dispose);
      final initDataId = await gw.uploadAsset(
        Uint8List.fromList(utf8.encode('{"a":1}')),
        'application/json',
      );
      final initScriptId = await gw.uploadAsset(
        Uint8List.fromList(utf8.encode('(e,api)=>({})')),
        'text/javascript',
      );

      final initial = await gw.putScenario(
        Scenario(
          id: 'sc_keep',
          workId: 'work_keep',
          title: '保留测试剧本',
          openings: const ['开场'],
          dataAssets: [
            ScenarioDataAsset(name: 'world_table', dataAssetId: initDataId),
          ],
          scripts: [
            ScenarioScript(
              id: 'rule_a',
              name: '初始规则',
              event: sdk.HookEvent.beforePromptAssemble,
              order: -10,
              scriptAssetId: initScriptId,
            ),
          ],
        ),
      );

      final shell = AppShellController(gateway: gw);
      final lib = LibraryController(gateway: gw, shell: shell);
      final settings = SettingsController(gateway: gw, shell: shell);
      addTearDown(() {
        lib.dispose();
        settings.dispose();
        shell.dispose();
      });

      final prevSelector = FileSelectorPlatform.instance;
      final mockSelector = _MockFileSelector();
      FileSelectorPlatform.instance = mockSelector;
      addTearDown(() => FileSelectorPlatform.instance = prevSelector);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.workshopLight),
          home: ScenarioWorkspacePage(
            library: lib,
            settings: settings,
            initial: initial,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 不改动玩法页，只改标题并保存 -> 既有 dataAssets 和 scripts 必须 100% 完整保留
      await tester.enterText(find.byKey(const Key('draft.title')), '保留测试剧本 v2');
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final savedOnce = (await gw.listScenarios()).single;
      expect(savedOnce.title, '保留测试剧本 v2');
      expect(savedOnce.dataAssets, hasLength(1));
      expect(savedOnce.dataAssets.single.name, 'world_table');
      expect(savedOnce.dataAssets.single.dataAssetId, initDataId);
      expect(savedOnce.scripts, hasLength(1));
      expect(savedOnce.scripts.single.id, 'rule_a');
      expect(savedOnce.scripts.single.order, -10);
      expect(savedOnce.scripts.single.scriptAssetId, initScriptId);

      // 2. 进入「玩法与界面」节点，导入新 JSON 数据表、新 JS 脚本，以及音频素材到 _UiAssets
      await tester.tap(find.byKey(const Key('node_3')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('scenario_data_assets_section')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('scenario_scripts_section')), findsOneWidget);

      // 导入 JSON 数据表
      mockSelector.selection = XFile.fromData(
        Uint8List.fromList(utf8.encode('{"boss":"kraken"}')),
        path: 'enemies.json',
        name: 'enemies.json',
      );
      final importJsonBtn = find.byKey(const Key('import_data_asset_btn'));
      await tester.ensureVisible(importJsonBtn);
      await tester.tap(importJsonBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dataAssets[1].name')), findsOneWidget);

      // 导入 JS 脚本
      mockSelector.selection = XFile.fromData(
        Uint8List.fromList(utf8.encode('(e,api)=>({})')),
        path: 'combat_hook.js',
        name: 'combat_hook.js',
      );
      final importJsBtn = find.byKey(const Key('import_scenario_script_btn'));
      await tester.ensureVisible(importJsBtn);
      await tester.tap(importJsBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('scripts[1].name')), findsOneWidget);

      // 界面贴图区放行音频文件（.ogg）
      mockSelector.selection = XFile.fromData(
        Uint8List.fromList([0x4F, 0x67, 0x67, 0x53, 0x00]),
        path: 'rain_bgm.ogg',
        name: 'rain_bgm.ogg',
      );
      final uploadUiBtn = find.text('上传贴图');
      await tester.ensureVisible(uploadUiBtn);
      await tester.tap(uploadUiBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('uiAssets[0].name')), findsOneWidget);

      // 删除第一条旧数据表与第一条旧脚本，保存并核对持久化结果
      final removeOldData = find.byKey(const Key('remove_data_asset_0'));
      await tester.ensureVisible(removeOldData);
      await tester.tap(removeOldData);
      await tester.pumpAndSettle();

      final removeOldScript = find.byKey(const Key('remove_script_0'));
      await tester.ensureVisible(removeOldScript);
      await tester.tap(removeOldScript);
      await tester.pumpAndSettle();

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final savedTwice = (await gw.listScenarios()).single;
      expect(savedTwice.dataAssets.map((e) => e.name).toList(), ['enemies']);
      expect(savedTwice.scripts.map((e) => e.id).toList(), ['combat_hook']);
      expect(savedTwice.uiAssets, hasLength(1));
      final audioMeta = await gw.getAssetMeta(
        savedTwice.uiAssets.single.imageAssetId,
      );
      expect(audioMeta?.mimeType, 'audio/ogg');
    });
  });
}
