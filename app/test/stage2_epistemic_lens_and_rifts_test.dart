import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/l10n.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/pages/stage/backstage_drawer.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

class _Stage2TestGateway extends DemoVelariaGateway {
  _Stage2TestGateway({
    this.initialStrict = false,
    this.customEntities,
    this.starMapBuilder,
  });

  bool initialStrict;
  final List<EntityVm>? customEntities;
  StarMapProjectionVm Function({
    required String sessionId,
    required bool strict,
    int? maxDepth,
    String? viewerEntityId,
  })?
  starMapBuilder;

  final List<
    ({String sessionId, bool strict, int? maxDepth, String? viewerEntityId})
  >
  starMapQueries =
      <
        ({String sessionId, bool strict, int? maxDepth, String? viewerEntityId})
      >[];

  final Map<String, Completer<StarMapProjectionVm>> starMapGates =
      <String, Completer<StarMapProjectionVm>>{};

  final Set<String> failStarMapKeys = <String>{};

  final List<({String sessionId, String entityId, String claimId})>
  forgetCalls = <({String sessionId, String entityId, String claimId})>[];

  final List<
    ({
      String sessionId,
      String entityId,
      String claimId,
      sdk.Attitude attitude,
      String? believedValue,
    })
  >
  reviseCalls =
      <
        ({
          String sessionId,
          String entityId,
          String claimId,
          sdk.Attitude attitude,
          String? believedValue,
        })
      >[];

  Completer<void>? beliefGate;
  bool failBelief = false;
  bool failNextLoadSession = false;
  Completer<void>? toggleWriteGate;
  Completer<StageStateVm>? editPassageGate;

  String _gateKey(
    String sessionId,
    bool strict,
    int? maxDepth,
    String? viewerEntityId,
  ) => '$sessionId|$strict|${maxDepth ?? 'head'}|${viewerEntityId ?? 'all'}';

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    if (failNextLoadSession) {
      failNextLoadSession = false;
      throw StateError('模拟重载会话超时');
    }
    final base = await super.loadSession(sessionId);
    final entities = customEntities ?? base.entities;
    final strict = initialStrict;
    final map = starMapBuilder != null
        ? starMapBuilder!(
            sessionId: sessionId,
            strict: strict,
            maxDepth: null,
            viewerEntityId: null,
          )
        : base.starMap;
    return base.copyWith(
      epistemicStrict: strict,
      entities: entities,
      starMap: map,
    );
  }

  @override
  Future<StageStateVm> editPassage(
    String sessionId,
    String passageId,
    String content,
  ) async {
    final base = await super.editPassage(sessionId, passageId, content);
    if (editPassageGate != null) {
      return editPassageGate!.future;
    }
    return base.copyWith(epistemicStrict: initialStrict);
  }

  @override
  Future<StageStateVm> createBookmark(String sessionId, String name) async {
    final base = await super.createBookmark(sessionId, name);
    return base.copyWith(
      epistemicStrict: initialStrict,
      entities: customEntities ?? base.entities,
    );
  }

  @override
  Future<StageStateVm> switchBranch(String sessionId, String branchId) async {
    final base = await super.switchBranch(sessionId, branchId);
    return base.copyWith(
      epistemicStrict: initialStrict,
      entities: customEntities ?? base.entities,
    );
  }

  @override
  Future<sdk.Session?> updateStageToggles(
    String sessionId, {
    String? activeModelId,
    bool? epistemicStrict,
    bool? autoExtractMemory,
    bool? enableAgentTools,
    bool? enableDirector,
    sdk.DirectorMode? directorMode,
    bool? directorPreview,
    List<sdk.DirectorNote>? directorNotes,
  }) async {
    if (toggleWriteGate != null) {
      await toggleWriteGate!.future;
    }
    if (epistemicStrict != null) {
      initialStrict = epistemicStrict;
    }
    return super.updateStageToggles(
      sessionId,
      activeModelId: activeModelId,
      epistemicStrict: epistemicStrict,
      autoExtractMemory: autoExtractMemory,
      enableAgentTools: enableAgentTools,
      enableDirector: enableDirector,
      directorMode: directorMode,
      directorPreview: directorPreview,
      directorNotes: directorNotes,
    );
  }

  @override
  Future<StarMapProjectionVm> queryStarMap(
    String sessionId, {
    required bool strict,
    int? maxDepth,
    String? viewerEntityId,
  }) async {
    starMapQueries.add((
      sessionId: sessionId,
      strict: strict,
      maxDepth: maxDepth,
      viewerEntityId: viewerEntityId,
    ));
    final key = _gateKey(sessionId, strict, maxDepth, viewerEntityId);
    if (failStarMapKeys.contains(key)) {
      throw StateError('模拟星图透镜查询失败');
    }
    final gate = starMapGates[key];
    if (gate != null) {
      return gate.future;
    }
    if (starMapBuilder != null) {
      return starMapBuilder!(
        sessionId: sessionId,
        strict: strict,
        maxDepth: maxDepth,
        viewerEntityId: viewerEntityId,
      );
    }
    return super.queryStarMap(
      sessionId,
      strict: strict,
      maxDepth: maxDepth,
      viewerEntityId: viewerEntityId,
    );
  }

  @override
  Future<void> forgetClaimForEntity(
    String sessionId,
    String entityId,
    String claimId,
  ) async {
    forgetCalls.add((
      sessionId: sessionId,
      entityId: entityId,
      claimId: claimId,
    ));
    if (beliefGate != null) {
      await beliefGate!.future;
    }
    if (failBelief) {
      throw StateError('信念纠偏失败');
    }
    await super.forgetClaimForEntity(sessionId, entityId, claimId);
  }

  @override
  Future<void> reviseEntityBelief(
    String sessionId,
    String entityId,
    String claimId, {
    required sdk.Attitude attitude,
    String? believedValue,
  }) async {
    reviseCalls.add((
      sessionId: sessionId,
      entityId: entityId,
      claimId: claimId,
      attitude: attitude,
      believedValue: believedValue,
    ));
    if (beliefGate != null) {
      await beliefGate!.future;
    }
    if (failBelief) {
      throw StateError('信念纠偏失败');
    }
    await super.reviseEntityBelief(
      sessionId,
      entityId,
      claimId,
      attitude: attitude,
      believedValue: believedValue,
    );
  }
}

Widget _wrapDrawerTest({
  required Widget child,
  double width = 360,
  double height = 740,
}) {
  return MaterialApp(
    theme: buildVelaThemeData(VelaTheme.stageLight),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: width, height: height, child: child),
      ),
    ),
  );
}

({
  AppShellController shell,
  StageSessionController stage,
  LibraryController library,
  SettingsController settings,
})
_createStageControllers(_Stage2TestGateway gateway) {
  final shell = AppShellController(gateway: gateway);
  final stage = StageSessionController(gateway: gateway, shell: shell);
  final library = LibraryController(gateway: gateway, shell: shell);
  final settings = SettingsController(
    gateway: gateway,
    shell: shell,
    stageController: stage,
  );
  stage.syncNarrativePolicy(
    const NarrativePolicyVm(enableSilentHistorian: true),
  );
  return (
    shell: shell,
    stage: stage,
    library: library,
    settings: settings,
  );
}

void main() {
  group('阶段 2 · 真实认知裂隙与心智关系边映射', () {
    test(
      '普通 secret 事实不再误归为 rift，仅真实 riftSummary / misbelieved / conflicted 归为 rift；心智边全知映射且严格模式过滤（L1）',
      () {
        const raw = sdk.StarMap(
          points: <sdk.StarPoint>[
            sdk.StarPoint(
              id: 'ent_yi',
              label: '乙',
              kind: 'entity',
              firstDepth: 1,
              lastDepth: 6,
              knowledgeStatus: 'known',
            ),
            sdk.StarPoint(
              id: 'ent_secret_agent',
              label: '暗线接头人',
              kind: 'entity',
              firstDepth: 5,
              lastDepth: 6,
            ),
            sdk.StarPoint(
              id: 'cl_secret_plain',
              label: '暗阁密约',
              kind: 'event',
              firstDepth: 2,
              lastDepth: 2,
              knowledgeStatus: 'unaware',
            ),
            sdk.StarPoint(
              id: 'cl_rift_misbelief',
              label: '保险柜',
              kind: 'state',
              firstDepth: 4,
              lastDepth: 4,
              knowledgeStatus: 'misbelieved',
              riftSummary: '客观：保险柜 ｜ 乙认为：抽屉',
            ),
            sdk.StarPoint(
              id: 'cl_rift_conflicted',
              label: '账本去向',
              kind: 'fact',
              firstDepth: 5,
              lastDepth: 5,
              knowledgeStatus: 'conflicted',
            ),
            sdk.StarPoint(
              id: 'cl_conceal',
              label: '私藏密钥',
              kind: 'fact',
              firstDepth: 6,
              lastDepth: 6,
              knowledgeStatus: 'known',
              riftSummary: '乙隐瞒了私藏密钥',
            ),
            sdk.StarPoint(
              id: 'cl_believed',
              label: '港口封锁',
              kind: 'fact',
              firstDepth: 3,
              lastDepth: 3,
              knowledgeStatus: 'believed',
            ),
            sdk.StarPoint(
              id: 'th_main',
              label: '追查密钥',
              kind: 'thread',
              firstDepth: 2,
              lastDepth: 6,
              knowledgeStatus: 'unknown',
            ),
          ],
          edges: <sdk.StarEdge>[
            sdk.StarEdge(
              id: 'me_1',
              source: 'ent_yi',
              target: 'cl_rift_misbelief',
              kind: 'misbelieves',
              relation: 'misbelieves',
              validFromDepth: 4,
              weight: 1.0,
            ),
            sdk.StarEdge(
              id: 'me_2',
              source: 'ent_yi',
              target: 'cl_secret_plain',
              kind: 'unaware_of',
              relation: 'unaware_of',
              validFromDepth: 2,
              weight: 1.0,
            ),
            sdk.StarEdge(
              id: 'me_3',
              source: 'ent_yi',
              target: 'cl_conceal',
              kind: 'conceals',
              relation: 'conceals',
              validFromDepth: 6,
              weight: 1.0,
            ),
            sdk.StarEdge(
              id: 'ce_1',
              source: 'cl_secret_plain',
              target: 'cl_rift_misbelief',
              kind: 'causes',
              relation: 'causes',
              validFromDepth: 4,
              weight: 1.2,
            ),
          ],
          state: sdk.WorldState(
            depth: 6,
            time: '第 2 日 · 子夜',
            entities: <sdk.Entity>[
              sdk.Entity(
                id: 'ent_yi',
                name: '乙',
                kind: 'person',
                depth: 1,
                description: '档案室值夜人',
                visibility: sdk.Visibility.public,
              ),
              sdk.Entity(
                id: 'ent_secret_agent',
                name: '暗线接头人',
                kind: 'person',
                depth: 5,
                description: '全知视角秘密人物',
                visibility: sdk.Visibility.secret,
              ),
            ],
            claims: <sdk.Claim>[
              sdk.Claim(
                id: 'cl_secret_plain',
                kind: sdk.ClaimKind.event,
                subjectEntityId: 'ent_yi',
                predicate: '签订',
                value: '暗阁密约',
                depth: 2,
                visibility: sdk.Visibility.secret,
              ),
              sdk.Claim(
                id: 'cl_rift_misbelief',
                kind: sdk.ClaimKind.state,
                subjectEntityId: 'ent_yi',
                predicate: '印章位置',
                value: '保险柜',
                depth: 4,
                visibility: sdk.Visibility.public,
              ),
              sdk.Claim(
                id: 'cl_rift_conflicted',
                kind: sdk.ClaimKind.fact,
                subjectEntityId: 'ent_yi',
                predicate: '怀疑',
                value: '账本去向',
                depth: 5,
                visibility: sdk.Visibility.public,
              ),
              sdk.Claim(
                id: 'cl_conceal',
                kind: sdk.ClaimKind.fact,
                subjectEntityId: 'ent_yi',
                predicate: '持有',
                value: '私藏密钥',
                depth: 6,
                visibility: sdk.Visibility.secret,
              ),
              sdk.Claim(
                id: 'cl_believed',
                kind: sdk.ClaimKind.fact,
                subjectEntityId: 'ent_yi',
                predicate: '听闻',
                value: '港口封锁',
                depth: 3,
                visibility: sdk.Visibility.public,
              ),
            ],
            threads: <sdk.Thread>[
              sdk.Thread(
                id: 'th_main',
                title: '追查密钥',
                summary: '找回丢失的钥匙',
                firstDepth: 2,
                depth: 6,
                status: sdk.ThreadStatus.open,
                visibility: sdk.Visibility.public,
              ),
            ],
          ),
        );

        final omni = NativeVelariaGateway.mapStarMap(
          raw,
          clockLabel: '第 2 日 · 子夜',
          strict: false,
        );

        // H4: 全知秘密人物直接进入投影透镜候选
        expect(
          omni.viewerLensCandidates.map((c) => c.id),
          <String>['ent_yi', 'ent_secret_agent'],
        );

        // 普通 secret 事件不再误标为 rift，保留事件属性与 isSecret 标记
        final plainSecret = omni.nodes.firstWhere(
          (n) => n.id == 'cl_secret_plain',
        );
        expect(plainSecret.kind, StarMapNodeKind.event);
        expect(plainSecret.semanticKind, 'event');
        expect(plainSecret.kindLabel, '事件');
        expect(plainSecret.isSecret, isTrue);
        expect(plainSecret.knowledgeStatus, 'unaware');
        expect(plainSecret.riftSummary, isNull);

        // 真实裂隙归为 StarMapNodeKind.rift
        final misbelief = omni.nodes.firstWhere(
          (n) => n.id == 'cl_rift_misbelief',
        );
        expect(misbelief.kind, StarMapNodeKind.rift);
        expect(misbelief.kindLabel, '认知裂隙');
        expect(misbelief.knowledgeStatus, 'misbelieved');
        expect(misbelief.riftSummary, '客观：保险柜 ｜ 乙认为：抽屉');
        expect(misbelief.isRevisableClaim, isTrue);

        final conflicted = omni.nodes.firstWhere(
          (n) => n.id == 'cl_rift_conflicted',
        );
        expect(conflicted.kind, StarMapNodeKind.rift);
        expect(conflicted.knowledgeStatus, 'conflicted');

        final conceal = omni.nodes.firstWhere((n) => n.id == 'cl_conceal');
        expect(conceal.kind, StarMapNodeKind.rift);
        expect(conceal.isSecret, isTrue);
        expect(conceal.knowledgeStatus, 'known');
        expect(conceal.riftSummary, '乙隐瞒了私藏密钥');

        final believed = omni.nodes.firstWhere((n) => n.id == 'cl_believed');
        expect(believed.kind, StarMapNodeKind.event);
        expect(believed.knowledgeStatus, 'believed');

        final entity = omni.nodes.firstWhere((n) => n.id == 'ent_yi');
        expect(entity.knowledgeStatus, 'known');
        expect(entity.isRevisableClaim, isFalse);
        expect(entity.isPersonLike, isTrue);

        final thread = omni.nodes.firstWhere((n) => n.id == 'th_main');
        expect(thread.knowledgeStatus, 'unknown');
        expect(thread.isRevisableClaim, isFalse);

        expect(omni.riftCount, 3);
        expect(omni.secretCount, 3); // 1 秘密人物 + 2 秘密事实

        // 三类心智边与因果边清晰区分
        final eMis = omni.edges.firstWhere((e) => e.id == 'me_1');
        expect(eMis.edgeKind, 'misbelieves');
        expect(eMis.label, '错信');
        expect(eMis.isMentalRelation, isTrue);
        expect(eMis.isMisbelieves, isTrue);
        expect(eMis.isCausalRelation, isFalse);
        expect(eMis.isStructural, isFalse);

        final eUnaware = omni.edges.firstWhere((e) => e.id == 'me_2');
        expect(eUnaware.edgeKind, 'unaware_of');
        expect(eUnaware.label, '不知情');
        expect(eUnaware.isMentalRelation, isTrue);
        expect(eUnaware.isUnawareOf, isTrue);

        final eConceal = omni.edges.firstWhere((e) => e.id == 'me_3');
        expect(eConceal.edgeKind, 'conceals');
        expect(eConceal.label, '隐瞒');
        expect(eConceal.isMentalRelation, isTrue);
        expect(eConceal.isConceals, isTrue);

        final eCause = omni.edges.firstWhere((e) => e.id == 'ce_1');
        expect(eCause.isCausalRelation, isTrue);
        expect(eCause.isMentalRelation, isFalse);

        // L1: 严格视角下绝不暴露 riftSummary、裂隙或三类心智边
        final strict = NativeVelariaGateway.mapStarMap(
          raw,
          clockLabel: '第 2 日 · 子夜',
          strict: true,
        );
        expect(strict.riftCount, 0);
        for (final node in strict.nodes) {
          expect(node.riftSummary, isNull);
          expect(node.kind, isNot(StarMapNodeKind.rift));
        }
        expect(strict.edges.any((e) => e.isMentalRelation), isFalse);
        expect(strict.edges.map((e) => e.id), <String>['ce_1']);
      },
    );

    test('resolveViewerEntityId 严格模式强制返回 null，全知模式透传有效实体 ID', () {
      expect(
        NativeVelariaGateway.resolveViewerEntityId(
          strict: true,
          viewerEntityId: 'ent_yi',
        ),
        isNull,
      );
      expect(
        NativeVelariaGateway.resolveViewerEntityId(
          strict: false,
          viewerEntityId: '  ent_yi  ',
        ),
        'ent_yi',
      );
      expect(
        NativeVelariaGateway.resolveViewerEntityId(
          strict: false,
          viewerEntityId: '   ',
        ),
        isNull,
      );
    });

    test('[L2] DemoVelariaGateway 普通秘密不标为裂隙，否认映射到 conflicted 与原生一致', () async {
      final gw = DemoVelariaGateway();
      addTearDown(gw.dispose);
      final stage = await gw.loadSession('sess_wugang_1');
      final secretNode = stage.starMap.nodes.firstWhere(
        (n) => n.id == 'n_rift_raid',
      );
      expect(secretNode.kind, StarMapNodeKind.event);
      expect(secretNode.isSecret, isTrue);

      await gw.reviseEntityBelief(
        'sess_wugang_1',
        'n_shen',
        'n_ev_arrive',
        attitude: sdk.Attitude.rejects,
      );
      final afterReject = await gw.queryStarMap(
        'sess_wugang_1',
        strict: false,
        viewerEntityId: 'n_shen',
      );
      expect(
        afterReject.nodes
            .firstWhere((n) => n.id == 'n_ev_arrive')
            .knowledgeStatus,
        'conflicted',
      );
    });
  });

  group('阶段 2 · 角色认知透镜、H1–H4 与 L3 控制器状态机回归', () {
    test('切换角色透镜保留当前楼层切片、清空选中节点、丢弃过期竞态响应，切严格/切分支/切会话自动重置透镜', () async {
      final gateway = _Stage2TestGateway(initialStrict: false);
      final app = _createStageControllers(gateway);
      addTearDown(() async {
        app.stage.dispose();
        app.library.dispose();
        app.settings.dispose();
        app.shell.dispose();
        await gateway.dispose();
      });
      await app.stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);

      final sid = app.stage.activeStage!.session.id;
      app.stage.selectStarNode('n_shen');
      expect(app.stage.selectedStarNodeId, 'n_shen');

      // 设楼层切片为第 3 层
      app.stage.setStarMapFloorSlice(3);
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(app.stage.starMapFloorSlice, 3);

      // 竞态验证：先切透镜 n_shen（挂起），再快速切透镜 n_lu（立刻返回）
      final gateShen = Completer<StarMapProjectionVm>();
      final gateLu = Completer<StarMapProjectionVm>();
      gateway.starMapGates['$sid|false|3|n_shen'] = gateShen;
      gateway.starMapGates['$sid|false|3|n_lu'] = gateLu;

      app.stage.setStarMapViewerEntityId('n_shen');
      expect(app.stage.selectedStarNodeId, isNull);
      expect(app.stage.starMapViewerEntityId, 'n_shen');
      expect(app.stage.isStarMapLensPending, isTrue);

      app.stage.setStarMapViewerEntityId('n_lu');
      expect(app.stage.starMapViewerEntityId, 'n_lu');

      // 后发先至：n_lu 先完成（投影中包含 n_lu 人物节点）
      const luMap = StarMapProjectionVm(
        nodes: <StarMapNode>[
          StarMapNode(
            id: 'n_lu',
            label: '陆闻舟',
            kind: StarMapNodeKind.entity,
            kindLabel: '人物',
            isPersonLike: true,
            floor: 2,
          ),
          StarMapNode(
            id: 'cl_lu_only',
            label: '陆闻舟视角节点',
            kind: StarMapNodeKind.rift,
            knowledgeStatus: 'misbelieved',
            riftSummary: '客观：保险柜 ｜ 陆闻舟认为：暗格',
            floor: 3,
            exactFloor: 3,
          ),
        ],
        edges: <StarMapEdge>[],
        minFloor: 1,
        maxFloor: 4,
        clockLabel: '第 3 日 · 暮色',
      );
      gateLu.complete(luMap);
      await Future<void>.delayed(Duration.zero);
      expect(app.stage.isStarMapLensPending, isFalse);
      expect(app.stage.committedStarMapViewerEntityId, 'n_lu');
      expect(
        app.stage.activeStage!.starMap.nodes.map((n) => n.id),
        <String>['n_lu', 'cl_lu_only'],
      );

      // 过期响应迟到：n_shen 晚到，必须被彻底丢弃
      const staleShenMap = StarMapProjectionVm(
        nodes: <StarMapNode>[
          StarMapNode(
            id: 'cl_stale_shen',
            label: '过期沈清梧响应',
            kind: StarMapNodeKind.event,
            floor: 3,
          ),
        ],
        edges: <StarMapEdge>[],
        minFloor: 1,
        maxFloor: 4,
        clockLabel: '第 3 日 · 暮色',
      );
      gateShen.complete(staleShenMap);
      await Future<void>.delayed(Duration.zero);
      expect(
        app.stage.activeStage!.starMap.nodes.map((n) => n.id),
        <String>['n_lu', 'cl_lu_only'],
      );

      // 切分支自动重置角色透镜为 null
      final altBranch = app.stage.activeStage!.branches.firstWhere(
        (b) => !b.isActive,
      );
      await app.stage.switchBranch(altBranch.id);
      expect(app.stage.starMapViewerEntityId, isNull);
      expect(app.stage.committedStarMapViewerEntityId, isNull);

      // 切会话（真实切到 sess_bailu_1）自动重置角色透镜为 null
      gateway.starMapGates.clear();
      app.stage.setStarMapViewerEntityId('n_shen');
      await Future<void>.delayed(Duration.zero);
      expect(app.stage.starMapViewerEntityId, 'n_shen');

      await app.stage.openSession('sess_bailu_1');
      await Future<void>.delayed(Duration.zero);
      expect(app.stage.activeStage!.session.id, 'sess_bailu_1');
      expect(app.stage.starMapViewerEntityId, isNull);
      expect(app.stage.committedStarMapViewerEntityId, isNull);

      // 切回 sess_wugang_1 选透镜 -> 切回严格视角 -> 透镜自动清空且严格查询透传 viewerEntityId = null
      await app.stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);
      app.stage.setStarMapViewerEntityId('n_shen');
      await Future<void>.delayed(Duration.zero);
      expect(app.stage.starMapViewerEntityId, 'n_shen');

      gateway.starMapQueries.clear();
      await app.stage.updateToggles(epistemicStrict: true);
      await Future<void>.delayed(Duration.zero);
      expect(app.stage.activeStage!.epistemicStrict, isTrue);
      expect(app.stage.starMapViewerEntityId, isNull);
      expect(
        gateway.starMapQueries.any(
          (q) => q.strict == true && q.viewerEntityId == null,
        ),
        isTrue,
      );

      // 严格模式下尝试设置透镜被拦截
      app.stage.setStarMapViewerEntityId('n_shen');
      expect(app.stage.starMapViewerEntityId, isNull);
    });

    test('[H1] 切透镜加载中与失败期间防错对旧图提交纠偏，失败自动回滚到已提交透镜', () async {
      final gateway = _Stage2TestGateway(initialStrict: false);
      final app = _createStageControllers(gateway);
      addTearDown(() async {
        app.stage.dispose();
        app.library.dispose();
        app.settings.dispose();
        app.shell.dispose();
        await gateway.dispose();
      });
      await app.stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);

      final sid = app.stage.activeStage!.session.id;
      app.stage.setStarMapViewerEntityId('n_shen');
      await Future<void>.delayed(Duration.zero);
      expect(app.stage.committedStarMapViewerEntityId, 'n_shen');

      // 1. 切到 n_lu 挂起加载中 -> 拒绝提交任何纠偏（既不能用 n_lu 也不能用 n_shen）
      final pendingLu = Completer<StarMapProjectionVm>();
      gateway.starMapGates['$sid|false|head|n_lu'] = pendingLu;
      app.stage.setStarMapViewerEntityId('n_lu');
      expect(app.stage.isStarMapLensPending, isTrue);
      expect(app.stage.starMapLoading, isTrue);

      await app.stage.reviseEntityBelief(
        'n_lu',
        'n_ev_arrive',
        attitude: sdk.Attitude.accepts,
      );
      await app.stage.forgetClaimForEntity('n_shen', 'n_ev_arrive');
      expect(gateway.reviseCalls, isEmpty);
      expect(gateway.forgetCalls, isEmpty);

      // 2. 切透镜失败 -> 自动回滚到已提交透镜 n_shen，且错误态下仍拒绝纠偏直到重试成功
      pendingLu.completeError(StateError('模拟透镜切换失败'));
      await Future<void>.delayed(Duration.zero);
      expect(app.stage.starMapLoading, isFalse);
      expect(app.stage.starMapError, isNotNull);
      expect(app.stage.starMapViewerEntityId, 'n_shen');
      expect(app.stage.committedStarMapViewerEntityId, 'n_shen');
      expect(app.stage.isStarMapLensPending, isFalse);

      await app.stage.reviseEntityBelief(
        'n_shen',
        'n_ev_arrive',
        attitude: sdk.Attitude.accepts,
      );
      expect(gateway.reviseCalls, isEmpty);

      // 3. 重试清除错误后即可正常纠偏
      gateway.starMapGates.clear();
      await app.stage.retryStarMap();
      expect(app.stage.starMapError, isNull);
      await app.stage.reviseEntityBelief(
        'n_shen',
        'n_ev_arrive',
        attitude: sdk.Attitude.accepts,
      );
      expect(gateway.reviseCalls.length, 1);
      expect(gateway.reviseCalls.single.entityId, 'n_shen');
    });

    test('[H2 + L3] 历史切片拒绝纠偏；最新层防重入、书签不误跳过静默刷新、失败提示与严格切换静默', () async {
      final gateway = _Stage2TestGateway(initialStrict: false);
      final app = _createStageControllers(gateway);
      addTearDown(() async {
        app.stage.dispose();
        app.library.dispose();
        app.settings.dispose();
        app.shell.dispose();
        await gateway.dispose();
      });
      await app.stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);

      app.stage.setStarMapViewerEntityId('n_shen');
      await Future<void>.delayed(Duration.zero);

      // [H2] 切到历史切片第 3 层 -> 纠偏必须被控制器直接拦截
      app.stage.setStarMapFloorSlice(3);
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(app.stage.committedStarMapFloorSlice, 3);
      await app.stage.reviseEntityBelief(
        'n_shen',
        'n_ev_arrive',
        attitude: sdk.Attitude.doubts,
      );
      await app.stage.forgetClaimForEntity('n_shen', 'n_ev_arrive');
      expect(gateway.reviseCalls, isEmpty);
      expect(gateway.forgetCalls, isEmpty);

      // 回到最新层
      app.stage.setStarMapFloorSlice(null);
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(app.stage.starMapFloorSlice, isNull);
      expect(app.stage.committedStarMapFloorSlice, isNull);
      gateway.starMapQueries.clear();

      // [L3] 纠偏挂起期间创建无关书签 -> 放行后仍执行静默星图刷新，且防重入拦截二次纠偏
      final gate = Completer<void>();
      gateway.beliefGate = gate;

      final first = app.stage.reviseEntityBelief(
        'n_shen',
        'n_ev_arrive',
        attitude: sdk.Attitude.doubts,
      );
      expect(app.stage.isRevisingBelief, isTrue);

      await app.stage.forgetClaimForEntity('n_shen', 'n_ev_arrive');
      expect(gateway.reviseCalls.length, 1);
      expect(gateway.forgetCalls, isEmpty);

      await app.stage.createBookmark('无关书签');

      gate.complete();
      await first;
      expect(app.stage.isRevisingBelief, isFalse);
      expect(app.stage.starMapLoading, isFalse);
      expect(gateway.starMapQueries.length, 1);
      expect(gateway.starMapQueries.single.viewerEntityId, 'n_shen');
      expect(
        app.stage.activeStage!.starMap.nodes
            .firstWhere((n) => n.id == 'n_ev_arrive')
            .knowledgeStatus,
        'conflicted',
      );

      // [L4] failBelief = true 时弹出失败提示且正确解锁 isRevisingBelief
      gateway.beliefGate = null;
      gateway.failBelief = true;
      app.shell.dismissNotice();
      await app.stage.forgetClaimForEntity('n_shen', 'n_ev_arrive');
      expect(app.stage.isRevisingBelief, isFalse);
      expect(app.shell.statusToast, contains('调整角色认知失败'));

      // [L3] 纠偏失败前切到严格模式 -> 严格模式吞掉旧纠偏的迟到失败提示
      final failLaterGate = Completer<void>();
      gateway.beliefGate = failLaterGate;
      app.shell.dismissNotice();
      final pendingFail = app.stage.reviseEntityBelief(
        'n_shen',
        'n_ev_arrive',
        attitude: sdk.Attitude.accepts,
      );
      await app.stage.updateToggles(epistemicStrict: true);
      app.shell.dismissNotice();
      failLaterGate.complete();
      await pendingFail;
      expect(app.stage.isRevisingBelief, isFalse);
      expect(app.shell.statusToast, isNull);
    });

    test('[H3] 全知延迟 editPassage 期间切到严格视角，放行旧编辑快照绝不翻回全知；loadSession 失败仍本地收口严格视角', () async {
      final gateway = _Stage2TestGateway(initialStrict: false);
      final app = _createStageControllers(gateway);
      addTearDown(() async {
        app.stage.dispose();
        app.library.dispose();
        app.settings.dispose();
        app.shell.dispose();
        await gateway.dispose();
      });
      await app.stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);

      final omniSnapshot = app.stage.activeStage!;
      expect(omniSnapshot.epistemicStrict, isFalse);
      app.stage.setStarMapViewerEntityId('n_shen');
      await Future<void>.delayed(Duration.zero);

      // 1. 发起延迟 editPassage（挂起）
      final editGate = Completer<StageStateVm>();
      gateway.editPassageGate = editGate;
      final editFuture = app.stage.editPassage(
        omniSnapshot.passages.first.id,
        '已修订的新段落正文',
      );

      // 2. 期间切换为严格视角并完成
      await app.stage.updateToggles(epistemicStrict: true);
      await Future<void>.delayed(Duration.zero);
      expect(app.stage.activeStage!.epistemicStrict, isTrue);
      expect(app.stage.starMapViewerEntityId, isNull);

      // 3. 放行旧的全知 editPassage 快照 -> 绝不翻回全知视角，保留严格模式与正文修订
      editGate.complete(
        omniSnapshot.copyWith(
          epistemicStrict: false,
          passages: <PassageVm>[
            omniSnapshot.passages.first.copyWith(content: '已修订的新段落正文'),
            ...omniSnapshot.passages.skip(1),
          ],
        ),
      );
      await editFuture;
      await Future<void>.delayed(Duration.zero);
      expect(app.stage.activeStage!.epistemicStrict, isTrue);
      expect(app.stage.starMapViewerEntityId, isNull);
      expect(app.stage.activeStage!.passages.first.content, '已修订的新段落正文');

      // 4. 切回全知 -> 反向交错：严格切换写入期间发起编辑取得旧全知快照并晚归 -> 绝不翻回全知
      await app.stage.updateToggles(epistemicStrict: false);
      await Future<void>.delayed(Duration.zero);
      final writeGate = Completer<void>();
      gateway.toggleWriteGate = writeGate;
      final strictSwitchFuture = app.stage.updateToggles(epistemicStrict: true);
      await Future<void>.delayed(Duration.zero);

      final interleavedEditGate = Completer<StageStateVm>();
      gateway.editPassageGate = interleavedEditGate;
      final interleavedEditFuture = app.stage.editPassage(
        omniSnapshot.passages.first.id,
        '写入期间编辑的正文',
      );

      writeGate.complete();
      gateway.toggleWriteGate = null;
      await strictSwitchFuture;
      expect(app.stage.activeStage!.epistemicStrict, isTrue);

      interleavedEditGate.complete(
        omniSnapshot.copyWith(
          epistemicStrict: false,
          passages: <PassageVm>[
            omniSnapshot.passages.first.copyWith(content: '写入期间编辑的正文'),
            ...omniSnapshot.passages.skip(1),
          ],
        ),
      );
      gateway.editPassageGate = null;
      await interleavedEditFuture;
      await Future<void>.delayed(Duration.zero);
      expect(app.stage.activeStage!.epistemicStrict, isTrue);

      // 5. 切回全知 -> 再次切严格但 loadSession 失败 -> 挂起严格重查期间确认旧图已清空且本地同步为严格视角
      await app.stage.updateToggles(epistemicStrict: false);
      await Future<void>.delayed(Duration.zero);
      app.stage.setStarMapViewerEntityId('n_shen');
      await Future<void>.delayed(Duration.zero);

      final strictReloadGate = Completer<StarMapProjectionVm>();
      gateway.starMapGates['sess_wugang_1|true|head|all'] = strictReloadGate;
      gateway.failNextLoadSession = true;
      gateway.starMapQueries.clear();
      await app.stage.updateToggles(epistemicStrict: true);
      expect(app.stage.activeStage!.epistemicStrict, isTrue);
      expect(app.stage.activeStage!.starMap.nodes, isEmpty);
      expect(app.stage.starMapViewerEntityId, isNull);
      expect(app.stage.committedStarMapViewerEntityId, isNull);
      strictReloadGate.complete(
        const StarMapProjectionVm(
          nodes: <StarMapNode>[],
          edges: <StarMapEdge>[],
          minFloor: 1,
          maxFloor: 1,
          clockLabel: '严格切面',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        gateway.starMapQueries.any(
          (q) => q.strict == true && q.viewerEntityId == null,
        ),
        isTrue,
      );
    });

    test('[H4] 回退到人物尚未出现的早期历史切片时，自动将角色透镜重置为 null（全知全局）', () async {
      final gateway = _Stage2TestGateway(initialStrict: false);
      final app = _createStageControllers(gateway);
      addTearDown(() async {
        app.stage.dispose();
        app.library.dispose();
        app.settings.dispose();
        app.shell.dispose();
        await gateway.dispose();
      });
      await app.stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);

      // n_lu 在第 2 层才出现；最新层（第 4 层）可以选中 n_lu
      app.stage.setStarMapViewerEntityId('n_lu');
      await Future<void>.delayed(Duration.zero);
      expect(app.stage.starMapViewerEntityId, 'n_lu');
      expect(app.stage.committedStarMapViewerEntityId, 'n_lu');

      // 回退到第 1 层（n_lu 尚未出现） -> 自动清空透镜回全知全局
      app.stage.setStarMapFloorSlice(1);
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(app.stage.committedStarMapFloorSlice, 1);
      expect(
        app.stage.activeStage!.starMap.viewerLensCandidates.any(
          (c) => c.id == 'n_lu',
        ),
        isFalse,
      );
      expect(app.stage.starMapViewerEntityId, isNull);
      expect(app.stage.committedStarMapViewerEntityId, isNull);
    });
  });

  group('阶段 2 · 抽屉(360px)/全屏角色透镜、认知裂隙对比条、心智邻边与单角色纠偏 UI', () {
    testWidgets(
      '全知 360px 抽屉与 360px 窄视口全屏弹窗无溢出；秘密人物入候选、展示 ← 错信 / 错信 →、历史切片显示回到最新层纠偏、加载/失败禁用纠偏',
      (tester) async {
        tester.view.physicalSize = const Size(360, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var yiStatus = 'misbelieved';
        String? yiRift = '客观：保险柜 ｜ 乙认为：抽屉';

        final gateway = _Stage2TestGateway(
          initialStrict: false,
          // 刻意让 stage.entities 仅含地点（验证 H4 透镜候选直接来自当前星图投影，含全知秘密人物）
          customEntities: const <EntityVm>[
            EntityVm(
              id: 'ent_vault',
              name: '档案室',
              kind: 'location',
              summary: '密档所在地',
            ),
          ],
          starMapBuilder: ({
            required sessionId,
            required strict,
            maxDepth,
            viewerEntityId,
          }) {
            final depth = maxDepth ?? 3;
            final isYiLens = !strict && viewerEntityId == 'ent_yi';
            return StarMapProjectionVm(
              nodes: <StarMapNode>[
                StarMapNode(
                  id: 'ent_yi',
                  label: '乙',
                  kind: StarMapNodeKind.entity,
                  semanticKind: 'entity',
                  kindLabel: '人物',
                  isPersonLike: true,
                  isSecret: true,
                  floor: 1,
                  exactFloor: 1,
                  knowledgeStatus: isYiLens ? 'known' : null,
                ),
                if (depth >= 3)
                  StarMapNode(
                    id: 'ent_late_secret',
                    label: '暗线人',
                    kind: StarMapNodeKind.entity,
                    semanticKind: 'entity',
                    kindLabel: '人物',
                    isPersonLike: true,
                    isSecret: true,
                    floor: 3,
                    exactFloor: 3,
                  ),
                StarMapNode(
                  id: 'cl_seal',
                  label: '保险柜',
                  kind: isYiLens &&
                          (yiRift != null ||
                              yiStatus == 'misbelieved' ||
                              yiStatus == 'conflicted')
                      ? StarMapNodeKind.rift
                      : StarMapNodeKind.event,
                  semanticKind: 'state',
                  kindLabel: isYiLens &&
                          (yiRift != null ||
                              yiStatus == 'misbelieved' ||
                              yiStatus == 'conflicted')
                      ? '认知裂隙'
                      : '状态',
                  floor: 2,
                  exactFloor: 2,
                  detailSummary: '印章 · 位置 · 保险柜',
                  knowledgeStatus: isYiLens ? yiStatus : null,
                  riftSummary: isYiLens ? yiRift : null,
                  isSecret: true,
                ),
              ],
              edges: <StarMapEdge>[
                if (isYiLens)
                  const StarMapEdge(
                    id: 'me_mis',
                    sourceId: 'ent_yi',
                    targetId: 'cl_seal',
                    edgeKind: 'misbelieves',
                    label: '错信',
                    isCognitiveRift: true,
                    validFromFloor: 2,
                  ),
              ],
              minFloor: 1,
              maxFloor: depth,
              clockLabel: '第 2 日 · 子夜',
            );
          },
        );

        final app = _createStageControllers(gateway);
        addTearDown(() async {
          app.stage.dispose();
          app.library.dispose();
          app.settings.dispose();
          app.shell.dispose();
          await gateway.dispose();
        });
        await app.settings.updatePolicy(
          const NarrativePolicyVm(enableSilentHistorian: true),
        );
        await app.stage.openSession('sess_wugang_1');
        await tester.pump();
        app.stage.setBackstageTab(1);

        await tester.pumpWidget(
          _wrapDrawerTest(
            width: 360,
            height: 760,
            child: BackstageDrawerContent(
              stageController: app.stage,
              libraryController: app.library,
              settingsController: app.settings,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. H4: 尽管 stage.entities 无人物，全知星图中的秘密人物「乙」「暗线人」均进入透镜候选
        expect(find.byKey(const Key('vela_starmap_viewer_lens')), findsOneWidget);
        expect(find.text(VelaL10n.memory.viewerLensAll), findsOneWidget);

        await tester.tap(find.byKey(const Key('vela_starmap_viewer_lens')));
        await tester.pumpAndSettle();
        expect(find.text('乙'), findsWidgets);
        expect(find.text('暗线人'), findsWidgets);
        await tester.tap(find.text('乙').last);
        await tester.pumpAndSettle();
        expect(app.stage.starMapViewerEntityId, 'ent_yi');
        expect(find.text('透镜 · 乙'), findsOneWidget);

        // 2. 选中 cl_seal：展示状态徽标、裂隙对比条、入边邻边芯片「← 错信」与四个纠偏按钮
        app.stage.selectStarNode('cl_seal');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_star_map_knowledge_status_badge')),
          findsOneWidget,
        );
        expect(find.text('错信'), findsOneWidget);
        expect(find.text('← 错信'), findsOneWidget);
        expect(find.byKey(const Key('vela_star_map_rift_banner')), findsOneWidget);
        expect(
          find.text('认知裂隙 · 客观：保险柜 ｜ 乙认为：抽屉'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('vela_star_map_belief_actions')), findsOneWidget);

        // 选中 ent_yi：展示出边邻边芯片「错信 →」，且绝不渲染纠偏按钮
        app.stage.selectStarNode('ent_yi');
        await tester.pumpAndSettle();
        expect(find.text('错信 →'), findsOneWidget);
        expect(find.byKey(const Key('vela_star_map_belief_actions')), findsNothing);

        // 3. [H2] 切到历史切片第 2 层 -> 隐藏四个纠偏按钮，显示「回到最新层纠偏」且点击回最新层
        app.stage.setStarMapFloorSlice(2);
        await tester.pump(const Duration(milliseconds: 140));
        await tester.pumpAndSettle();
        app.stage.selectStarNode('cl_seal');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_star_map_belief_actions')), findsNothing);
        expect(
          find.byKey(const Key('vela_star_map_back_to_latest_for_belief')),
          findsOneWidget,
        );
        expect(find.text('回到最新层纠偏'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('vela_star_map_back_to_latest_for_belief')),
        );
        await tester.pump(const Duration(milliseconds: 140));
        await tester.pumpAndSettle();
        expect(app.stage.starMapFloorSlice, isNull);
        app.stage.selectStarNode('cl_seal');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_star_map_belief_actions')), findsOneWidget);

        // 4. [H1] 切换透镜到暗线人挂起期间（loading/pending）选中节点，四个按钮禁用且点击不提交
        final sid = app.stage.activeStage!.session.id;
        final pendingLate = Completer<StarMapProjectionVm>();
        gateway.starMapGates['$sid|false|head|ent_late_secret'] = pendingLate;
        app.stage.setStarMapViewerEntityId('ent_late_secret');
        app.stage.selectStarNode('cl_seal');
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_star_map_belief_accept')));
        await tester.pump();
        expect(gateway.reviseCalls, isEmpty);

        pendingLate.completeError(StateError('超时'));
        await tester.pumpAndSettle();
        expect(app.stage.starMapViewerEntityId, 'ent_yi');
        expect(app.stage.starMapError, isNotNull);
        await tester.tap(find.byKey(const Key('vela_star_map_belief_accept')));
        await tester.pump();
        expect(gateway.reviseCalls, isEmpty);

        // 重试恢复后正常点击「相信」并验证防重入
        gateway.starMapGates.clear();
        await app.stage.retryStarMap();
        await tester.pumpAndSettle();

        final acceptGate = Completer<void>();
        gateway.beliefGate = acceptGate;
        yiStatus = 'believed';
        yiRift = null;
        await tester.tap(find.byKey(const Key('vela_star_map_belief_accept')));
        await tester.pump();
        expect(app.stage.isRevisingBelief, isTrue);
        await tester.tap(find.byKey(const Key('vela_star_map_belief_reject')));
        await tester.pump();
        expect(gateway.reviseCalls.length, 1);

        acceptGate.complete();
        gateway.beliefGate = null;
        await tester.pumpAndSettle();
        expect(gateway.reviseCalls.single.attitude, sdk.Attitude.accepts);
        expect(find.byKey(const Key('vela_star_map_rift_banner')), findsNothing);

        // 5. 360px 窄视口下打开全屏星图弹窗 -> 透镜胶囊与纠偏栏渲染无溢出，且历史切片同样只读
        await tester.tap(find.byKey(const Key('vela_starmap_fullscreen_btn')));
        await tester.pumpAndSettle();
        final fullscreenBody = find.byKey(
          const Key('vela_fullscreen_starmap_body'),
        );
        expect(
          find.descendant(
            of: fullscreenBody,
            matching: find.byKey(
              const Key('vela_fullscreen_starmap_viewer_lens'),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: fullscreenBody,
            matching: find.byKey(const Key('vela_star_map_belief_actions')),
          ),
          findsOneWidget,
        );
        // 全屏下切换到历史第 2 层 -> 显示「回到最新层纠偏」且不渲染四个纠偏按钮
        app.stage.setStarMapFloorSlice(2);
        await tester.pump(const Duration(milliseconds: 140));
        await tester.pumpAndSettle();
        app.stage.selectStarNode('cl_seal');
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: fullscreenBody,
            matching: find.byKey(const Key('vela_star_map_belief_actions')),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: fullscreenBody,
            matching: find.byKey(
              const Key('vela_star_map_back_to_latest_for_belief'),
            ),
          ),
          findsOneWidget,
        );
        app.stage.setStarMapFloorSlice(null);
        await tester.pump(const Duration(milliseconds: 140));
        await tester.pumpAndSettle();
        Navigator.of(tester.element(fullscreenBody)).pop();
        await tester.pumpAndSettle();

        // 6. 切回严格视角 -> 透镜胶囊、裂隙对比条、纠偏入口全部隐藏
        await app.stage.updateToggles(epistemicStrict: true);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_starmap_viewer_lens')), findsNothing);
        app.stage.selectStarNode('cl_seal');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_star_map_rift_banner')), findsNothing);
        expect(find.byKey(const Key('vela_star_map_belief_actions')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('全知视角但星图投影无人物节点时不渲染角色透镜；严格视角 MemoryStarMap 绝不渲染裂隙或纠偏按钮', (
      tester,
    ) async {
      final gateway = _Stage2TestGateway(
        initialStrict: false,
        starMapBuilder: ({
          required sessionId,
          required strict,
          maxDepth,
          viewerEntityId,
        }) => const StarMapProjectionVm(
          nodes: <StarMapNode>[
            StarMapNode(
              id: 'ent_loc',
              label: '钟楼',
              kind: StarMapNodeKind.entity,
              kindLabel: '地点',
              floor: 1,
            ),
            StarMapNode(
              id: 'ent_item',
              label: '黄铜钥匙',
              kind: StarMapNodeKind.entity,
              kindLabel: '物品',
              floor: 1,
            ),
          ],
          edges: <StarMapEdge>[],
          minFloor: 1,
          maxFloor: 1,
          clockLabel: '第 1 日',
        ),
      );
      final app = _createStageControllers(gateway);
      addTearDown(() async {
        app.stage.dispose();
        app.library.dispose();
        app.settings.dispose();
        app.shell.dispose();
        await gateway.dispose();
      });
      await app.settings.updatePolicy(
        const NarrativePolicyVm(enableSilentHistorian: true),
      );
      await app.stage.openSession('sess_wugang_1');
      await tester.pump();
      app.stage.setBackstageTab(1);

      await tester.pumpWidget(
        _wrapDrawerTest(
          child: BackstageDrawerContent(
            stageController: app.stage,
            libraryController: app.library,
            settingsController: app.settings,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_starmap_viewer_lens')), findsNothing);

      // 直接渲染严格模式 MemoryStarMap，即便节点携带 riftSummary 与 viewerEntityId 也绝不渲染裂隙与纠偏入口
      await tester.pumpWidget(
        _wrapDrawerTest(
          width: 480,
          height: 420,
          child: MemoryStarMap(
            sessionId: 'strict-guard-test',
            actorFogEnabled: true,
            viewerEntityId: 'ent_yi',
            selectedNodeId: 'cl_1',
            onReviseEntityBelief: (_, _, _) {},
            onForgetClaimForEntity: (_, _) {},
            nodes: const <StarMapNode>[
              StarMapNode(
                id: 'cl_1',
                label: '保险柜',
                kind: StarMapNodeKind.event,
                semanticKind: 'fact',
                knowledgeStatus: 'misbelieved',
                riftSummary: '客观：保险柜 ｜ 乙认为：抽屉',
                isKnownToActor: true,
              ),
            ],
            edges: const <StarMapEdge>[],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_star_map_node_detail_card')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('vela_star_map_rift_banner')), findsNothing);
      expect(
        find.byKey(const Key('vela_star_map_knowledge_status_badge')),
        findsNothing,
      );
      expect(find.byKey(const Key('vela_star_map_belief_actions')), findsNothing);
    });
  });
}
