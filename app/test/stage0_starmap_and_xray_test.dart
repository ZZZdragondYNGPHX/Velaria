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

class _Stage0TestGateway extends DemoVelariaGateway {
  final StreamController<GatewayBackgroundEvent> customEvents =
      StreamController<GatewayBackgroundEvent>.broadcast();
  final Map<String, Completer<StarMapProjectionVm>> starMapGates =
      <String, Completer<StarMapProjectionVm>>{};
  final List<({String sessionId, bool strict, int? maxDepth})> starMapQueries =
      <({String sessionId, bool strict, int? maxDepth})>[];
  final List<Completer<StageStateVm>> loadSessionQueue =
      <Completer<StageStateVm>>[];
  Completer<RecallXRayVm>? recallGate;
  bool failStarMap = false;
  bool failRecall = false;
  bool failSwitchBranch = false;
  bool returnEmptyOnLoad = true;
  bool currentStrict = true;
  RecallXRayVm? customRecall;

  @override
  Stream<GatewayBackgroundEvent> get backgroundEvents => customEvents.stream;

  @override
  Future<void> dispose() async {
    await customEvents.close();
    await super.dispose();
  }

  String _gateKey(String sid, bool strict, int? maxDepth) =>
      '$sid|$strict|${maxDepth ?? 'head'}';

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    if (loadSessionQueue.isNotEmpty) {
      return loadSessionQueue.removeAt(0).future;
    }
    return buildStageSnapshot(sessionId, strict: currentStrict);
  }

  Future<StageStateVm> buildStageSnapshot(
    String sessionId, {
    required bool strict,
  }) async {
    final base = await super.loadSession(sessionId);
    final withStrict = base.copyWith(epistemicStrict: strict);
    if (!returnEmptyOnLoad) {
      return customRecall != null
          ? withStrict.copyWith(recallXRay: customRecall)
          : withStrict;
    }
    return withStrict.copyWith(
      starMap: StarMapProjectionVm(
        nodes: const <StarMapNode>[],
        edges: const <StarMapEdge>[],
        minFloor: 1,
        maxFloor: 1,
        clockLabel: base.session.clockLabel,
      ),
      recallXRay:
          customRecall ??
          const RecallXRayVm(
            recallId: '',
            tokenBudget: 1200,
            tokenUsed: 0,
            seedNodeIds: <String>{},
            activeNodeIds: <String>{},
            activeEdgeIds: <String>{},
            candidates: <RecallCandidateVm>[],
          ),
    );
  }

  @override
  Future<StageStateVm> switchBranch(String sessionId, String branchId) async {
    if (failSwitchBranch) {
      throw StateError('模拟切分支失败');
    }
    return super.switchBranch(sessionId, branchId);
  }

  Completer<void>? toggleWriteGate;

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
      currentStrict = epistemicStrict;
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
    ));
    if (failStarMap) {
      throw StateError('模拟星图投影失败');
    }
    final keyed =
        starMapGates[_gateKey(sessionId, strict, maxDepth)] ??
        starMapGates[sessionId];
    if (keyed != null) {
      return keyed.future;
    }
    return super.queryStarMap(
      sessionId,
      strict: strict,
      maxDepth: maxDepth,
      viewerEntityId: viewerEntityId,
    );
  }

  @override
  Future<RecallXRayVm> queryRecallOnly(
    String sessionId, {
    required bool strict,
    String query = '',
  }) async {
    if (failRecall) {
      throw StateError('模拟召回重排超时');
    }
    if (recallGate != null) {
      return recallGate!.future;
    }
    if (customRecall != null) return customRecall!;
    return super.queryRecallOnly(sessionId, strict: strict, query: query);
  }
}

void main() {
  group('阶段 0 · 视角契约与原生映射', () {
    test('resolvePerspective 与 Rust actor_view 完全一致', () {
      expect(
        NativeVelariaGateway.resolvePerspective(
          strict: true,
          protagonistCharacterId: 'char_shen',
        ),
        sdk.Perspective.actor,
      );
      expect(
        NativeVelariaGateway.resolvePerspective(
          strict: true,
          protagonistCharacterId: null,
        ),
        sdk.Perspective.player,
      );
      expect(
        NativeVelariaGateway.resolvePerspective(
          strict: true,
          protagonistCharacterId: '   ',
        ),
        sdk.Perspective.player,
      );
      expect(
        NativeVelariaGateway.resolvePerspective(
          strict: false,
          protagonistCharacterId: 'char_shen',
        ),
        sdk.Perspective.director,
      );
      expect(
        NativeVelariaGateway.resolvePerspective(
          strict: false,
          protagonistCharacterId: null,
        ),
        sdk.Perspective.director,
      );
    });

    test('mapStarMapForTest 填充真实实体/事实/秘密/线索详情，不给实体和线索编造第 1 层', () {
      const raw = sdk.StarMap(
        points: <sdk.StarPoint>[
          sdk.StarPoint(id: 'ent_1', label: '沈清梧', x: 0, y: 0),
          sdk.StarPoint(id: 'cl_1', label: '火漆信已拆封', x: 1, y: 0),
          sdk.StarPoint(id: 'cl_secret', label: '暗阁清查令', x: 0, y: 1),
          sdk.StarPoint(id: 'th_1', label: '双锚航线', x: 1, y: 1),
        ],
        edges: <sdk.StarEdge>[
          sdk.StarEdge(source: 'ent_1', target: 'cl_1', relation: '持有'),
        ],
        state: sdk.WorldState(
          depth: 6,
          time: '第 3 日 · 暮色',
          entities: <sdk.Entity>[
            sdk.Entity(
              id: 'ent_1',
              name: '沈清梧',
              kind: 'person',
              description: '旧书店掌柜，熟知雾港密档',
              visibility: sdk.Visibility.public,
            ),
          ],
          claims: <sdk.Claim>[
            sdk.Claim(
              id: 'cl_1',
              subjectEntityId: 'ent_1',
              predicate: '持有',
              value: '双锚火漆信',
              depth: 5,
              confirmed: true,
              quote: '她将拆开的火漆信收入袖中。',
              visibility: sdk.Visibility.public,
            ),
            sdk.Claim(
              id: 'cl_secret',
              subjectEntityId: 'ent_1',
              predicate: '隐藏',
              value: '子时暗阁清查令',
              depth: 6,
              visibility: sdk.Visibility.secret,
            ),
          ],
          threads: <sdk.Thread>[
            sdk.Thread(
              id: 'th_1',
              title: '双锚航线',
              summary: '查明三号泊位失踪商船去向',
              status: sdk.ThreadStatus.open,
              triggerCondition: '出示铜牌',
              deadline: '第 4 日 · 黎明',
              visibility: sdk.Visibility.public,
            ),
          ],
        ),
      );

      final mapped = NativeVelariaGateway.mapStarMap(
        raw,
        clockLabel: '第 3 日 · 暮色',
      );
      expect(mapped.maxFloor, 6);
      expect(mapped.entityCount, 1);
      expect(mapped.factCount, 2);
      expect(mapped.riftCount, 0);
      expect(mapped.secretCount, 1);
      expect(mapped.threadCount, 1);
      expect(mapped.activeEdgeCount, 1);

      final ent = mapped.nodes.firstWhere((n) => n.id == 'ent_1');
      expect(ent.kindLabel, '人物');
      expect(ent.exactFloor, isNull);
      expect(ent.detailSummary, '旧书店掌柜，熟知雾港密档');

      final fact = mapped.nodes.firstWhere((n) => n.id == 'cl_1');
      expect(fact.kindLabel, '事实与状态');
      expect(fact.exactFloor, 5);
      expect(fact.detailSummary, '沈清梧 · 持有 · 双锚火漆信');
      expect(fact.detailQuote, '她将拆开的火漆信收入袖中。');
      expect(fact.detailMeta, '已确认');

      final secret = mapped.nodes.firstWhere((n) => n.id == 'cl_secret');
      expect(secret.kind, StarMapNodeKind.event);
      expect(secret.kindLabel, '事实与状态');
      expect(secret.isSecret, isTrue);
      expect(secret.exactFloor, 6);
      expect(secret.isKnownToActor, isFalse);

      final thread = mapped.nodes.firstWhere((n) => n.id == 'th_1');
      expect(thread.kind, StarMapNodeKind.loop);
      expect(thread.kindLabel, '线索');
      expect(thread.exactFloor, isNull);
      expect(thread.detailSummary, '进行中 · 查明三号泊位失踪商船去向');
      expect(thread.detailMeta, '触发：出示铜牌 · 到期：第 4 日 · 黎明');

      // [L2] 严格视角下后端已授权返回的秘密线索对当前角色可见，全知视角保留秘密视觉区分
      const secretThreadRaw = sdk.StarMap(
        points: <sdk.StarPoint>[
          sdk.StarPoint(id: 'th_secret', label: '暗线委托', x: 0, y: 0),
        ],
        state: sdk.WorldState(
          depth: 3,
          threads: <sdk.Thread>[
            sdk.Thread(
              id: 'th_secret',
              title: '暗线委托',
              summary: '角色亲自参与的秘密线索',
              visibility: sdk.Visibility.secret,
            ),
          ],
        ),
      );
      final strictMapped = NativeVelariaGateway.mapStarMap(
        secretThreadRaw,
        clockLabel: '第 3 日',
        strict: true,
      );
      final omniscientMapped = NativeVelariaGateway.mapStarMap(
        secretThreadRaw,
        clockLabel: '第 3 日',
        strict: false,
      );
      expect(strictMapped.nodes.single.isKnownToActor, isTrue);
      expect(omniscientMapped.nodes.single.isKnownToActor, isFalse);
    });

    test('mapRecallXRay 保留有限原始分值（含高分与负分），不被 clamp(0, 1) 饱和或归零', () {
      const rawRay = sdk.RecallXRay(
        budget: 1200,
        used: 420,
        items: <sdk.RecallItem>[
          sdk.RecallItem(
            id: 'clock',
            score: 1000,
            sources: <String>['clock'],
            text: '当前时钟：第 3 日 · 暮色',
          ),
          sdk.RecallItem(
            id: 'th_1',
            score: 500,
            sources: <String>['thread'],
            text: '线索：双锚航线',
          ),
          sdk.RecallItem(
            id: 'cl_1',
            score: 12.5,
            sources: <String>['bm25'],
            text: '火漆信已拆封',
          ),
          sdk.RecallItem(
            id: 'cl_neg',
            score: -2.75,
            sources: <String>['rerank'],
            text: '负分重排条目',
          ),
        ],
      );

      final mapped = NativeVelariaGateway.mapRecallXRay(rawRay);
      expect(mapped.candidates[0].score, 1000.0);
      expect(mapped.candidates[1].score, 500.0);
      expect(mapped.candidates[2].score, 12.5);
      expect(mapped.candidates[3].score, -2.75);
    });
  });

  group('阶段 0 · 解耦加载、切视角防泄露、真实 maxDepth 切片', () {
    test('切视角禁用旧图复用，星图独立于慢/失败 recall 毫秒级回填，且失败支持重试', () async {
      final gw = _Stage0TestGateway()..currentStrict = false;
      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      addTearDown(() async {
        stage.dispose();
        shell.dispose();
        await gw.dispose();
      });
      stage.syncNarrativePolicy(
        const NarrativePolicyVm(enableSilentHistorian: true, enableRerank: true),
      );

      // 1. 全知视角加载完成（recall 始终挂起且不影响星图）
      gw.recallGate = Completer<RecallXRayVm>();
      await stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);
      expect(stage.activeStage!.epistemicStrict, isFalse);
      expect(stage.starMapLoading, isFalse);
      expect(stage.activeStage!.starMap.nodes, isNotEmpty);

      // 2. 全知 -> 严格视角：必须立刻清空旧全知星图，进入 loading 态，绝不泄露秘密
      final strictMapGate = Completer<StarMapProjectionVm>();
      gw.starMapGates['sess_wugang_1|true|head'] = strictMapGate;
      gw.failRecall = true; // recall 失败也不能阻塞或清空星图

      await stage.updateToggles(epistemicStrict: true);
      expect(stage.activeStage!.epistemicStrict, isTrue);
      expect(stage.activeStage!.starMap.nodes, isEmpty);
      expect(stage.starMapLoading, isTrue);
      expect(stage.starMapError, isNull);

      // 3. 快星图返回后立即渲染，即使 recall 已失败
      strictMapGate.complete(
        const StarMapProjectionVm(
          nodes: <StarMapNode>[
            StarMapNode(
              id: 'n_pub',
              label: '沈清梧',
              kind: StarMapNodeKind.entity,
              kindLabel: '人物',
            ),
          ],
          edges: <StarMapEdge>[],
          minFloor: 1,
          maxFloor: 4,
          clockLabel: '第 3 日 · 暮色',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(stage.starMapLoading, isFalse);
      expect(stage.starMapError, isNull);
      expect(stage.activeStage!.starMap.nodes.single.id, 'n_pub');
      expect(shell.statusToast, isNull);

      // 4. 星图请求失败展示错误态，调用 retryStarMap 可恢复
      gw.starMapGates.clear();
      gw.failStarMap = true;
      await stage.retryStarMap();
      expect(stage.starMapLoading, isFalse);
      expect(stage.starMapError, isNotNull);

      gw.failStarMap = false;
      await stage.retryStarMap();
      expect(stage.starMapLoading, isFalse);
      expect(stage.starMapError, isNull);
      expect(stage.activeStage!.starMap.nodes, isNotEmpty);
    });

    test('时间滑块走防抖后端 maxDepth 投影、保留 headMaxFloor 上限并防竞态覆盖', () async {
      final gw = _Stage0TestGateway();
      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      addTearDown(() async {
        stage.dispose();
        shell.dispose();
        await gw.dispose();
      });
      stage.syncNarrativePolicy(
        const NarrativePolicyVm(enableSilentHistorian: true),
      );

      gw.starMapGates['sess_wugang_1|true|head'] =
          Completer<StarMapProjectionVm>()..complete(
            const StarMapProjectionVm(
              nodes: <StarMapNode>[
                StarMapNode(id: 'n1', label: '一', kind: StarMapNodeKind.entity),
                StarMapNode(
                  id: 'n8',
                  label: '八',
                  kind: StarMapNodeKind.event,
                  floor: 8,
                  exactFloor: 8,
                ),
              ],
              edges: <StarMapEdge>[],
              minFloor: 1,
              maxFloor: 8,
              clockLabel: '第 8 日',
            ),
          );

      await stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);
      expect(stage.starMapHeadMaxFloor, 8);
      gw.starMapQueries.clear();
      gw.starMapGates.clear();

      // 1. 连续快速拖动 6 -> 4 -> 2（100ms 内合并为单次 maxDepth: 2 请求）
      final gate2 = Completer<StarMapProjectionVm>();
      gw.starMapGates['sess_wugang_1|true|2'] = gate2;
      stage.setStarMapFloorSlice(6);
      stage.setStarMapFloorSlice(4);
      stage.setStarMapFloorSlice(2);
      expect(stage.starMapFloorSlice, 2);
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(gw.starMapQueries.length, 1);
      expect(gw.starMapQueries.single.maxDepth, 2);

      // 2. 在 2 号切片请求未返回时又拖到 5：迟到的 2 号切片绝不覆盖 5 号切片
      final gate5 = Completer<StarMapProjectionVm>();
      gw.starMapGates['sess_wugang_1|true|5'] = gate5;
      stage.setStarMapFloorSlice(5);
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(gw.starMapQueries.length, 2);
      expect(gw.starMapQueries.last.maxDepth, 5);

      gate2.complete(
        const StarMapProjectionVm(
          nodes: <StarMapNode>[
            StarMapNode(id: 'stale_2', label: '旧切片', kind: StarMapNodeKind.event),
          ],
          edges: <StarMapEdge>[],
          minFloor: 1,
          maxFloor: 2,
          clockLabel: '第 2 日',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(stage.activeStage!.starMap.nodes.any((n) => n.id == 'stale_2'), isFalse);

      gate5.complete(
        const StarMapProjectionVm(
          nodes: <StarMapNode>[
            StarMapNode(id: 'slice_5', label: '第五层投影', kind: StarMapNodeKind.event),
          ],
          edges: <StarMapEdge>[],
          minFloor: 1,
          maxFloor: 5,
          clockLabel: '第 5 日',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(stage.activeStage!.starMap.nodes.single.id, 'slice_5');
      expect(stage.activeStage!.starMap.clockLabel, '第 5 日');
      // headMaxFloor 绝不因历史切片 depth 较小而缩窄
      expect(stage.starMapHeadMaxFloor, 8);

      // 3. 切视角自动重置 starMapFloorSlice 为 null
      gw.starMapGates.clear();
      await stage.updateToggles(epistemicStrict: false);
      expect(stage.starMapFloorSlice, isNull);
    });
  });

  group('阶段 0 · 节点详情浮卡、全屏实时监听与召回透视归一化', () {
    testWidgets('节点详情浮卡：非迷雾弹出、无精确层数不编造第1层、邻居上限5+K、迷雾节点静默忽略', (
      tester,
    ) async {
      final cache = StarMapSessionCache();
      cache.save(
        'detail-sess',
        positions: const <String, StarMapCachedNode>{
          'ent_center': StarMapCachedNode(position: Offset.zero),
          'fog_secret': StarMapCachedNode(position: Offset(120, 0)),
        },
      );

      final nodes = <StarMapNode>[
        const StarMapNode(
          id: 'ent_center',
          label: '沈清梧',
          kind: StarMapNodeKind.entity,
          kindLabel: '人物',
          detailSummary: '潮声旧书店掌柜，保存着失踪船员的来信。',
          exactFloor: null,
        ),
        const StarMapNode(
          id: 'fact_1',
          label: '火漆信已拆封',
          kind: StarMapNodeKind.event,
          kindLabel: '事实与状态',
          exactFloor: 3,
          detailSummary: '沈清梧 · 拆封 · 双锚火漆信',
          detailQuote: '松烟火漆应声而裂。',
        ),
        for (var i = 2; i <= 6; i++)
          StarMapNode(
            id: 'nb_$i',
            label: '关联节点$i',
            kind: StarMapNodeKind.entity,
            kindLabel: '物品',
          ),
        const StarMapNode(
          id: 'fog_secret',
          label: '绝密清查令',
          kind: StarMapNodeKind.rift,
          kindLabel: '秘密',
          isKnownToActor: false,
        ),
      ];
      final edges = <StarMapEdge>[
        const StarMapEdge(id: 'e1', sourceId: 'ent_center', targetId: 'fact_1'),
        for (var i = 2; i <= 6; i++)
          StarMapEdge(id: 'e$i', sourceId: 'ent_center', targetId: 'nb_$i'),
        const StarMapEdge(
          id: 'e_fog',
          sourceId: 'ent_center',
          targetId: 'fog_secret',
        ),
      ];

      String? selectedId;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageLight),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SizedBox(
                width: 640,
                height: 440,
                child: MemoryStarMap(
                  sessionId: 'detail-sess',
                  cache: cache,
                  nodes: nodes,
                  edges: edges,
                  selectedNodeId: selectedId,
                  actorFogEnabled: true,
                  onSelectNode: (id) => setState(() => selectedId = id),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 选中实体节点 -> 弹出浮卡，展示人物徽标、摘要、6条可见边（排除迷雾边）、5个邻居芯片 + '+1'，不编造第 1 层
      await tester.runAsync(() async {});
      // 直接以非迷雾节点触发选中
      selectedId = 'ent_center';
      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageLight),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SizedBox(
                width: 640,
                height: 440,
                child: MemoryStarMap(
                  sessionId: 'detail-sess',
                  cache: cache,
                  nodes: nodes,
                  edges: edges,
                  selectedNodeId: selectedId,
                  actorFogEnabled: true,
                  onSelectNode: (id) => setState(() => selectedId = id),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('vela_star_map_node_detail_card')),
        findsOneWidget,
      );
      expect(find.text('人物'), findsOneWidget);
      expect(find.text('关联 6'), findsOneWidget);
      expect(find.text('第 1 层'), findsNothing);
      expect(find.text('+1'), findsOneWidget);
      // 迷雾邻居绝不出现在芯片列表中
      expect(find.byKey(const Key('vela_star_map_neighbor_fog_secret')), findsNothing);

      // 2. 点击邻居芯片切换到事实节点 -> 显示真实第 3 层与原文引文
      await tester.tap(find.byKey(const Key('vela_star_map_neighbor_fact_1')));
      await tester.pumpAndSettle();
      expect(selectedId, 'fact_1');
      expect(find.text('事实与状态'), findsOneWidget);
      expect(find.text('第 3 层'), findsOneWidget);
      expect(find.text('松烟火漆应声而裂。'), findsOneWidget);

      // 3. 点击右上角关闭按钮收起浮卡
      await tester.tap(find.byKey(const Key('vela_star_map_detail_close')));
      await tester.pumpAndSettle();
      expect(selectedId, isNull);
      expect(
        find.byKey(const Key('vela_star_map_node_detail_card')),
        findsNothing,
      );

      // 4. 严格视角点击迷雾节点：静默忽略，绝不弹出详情
      final fogOnlyCache = StarMapSessionCache();
      fogOnlyCache.save(
        'fog-only',
        positions: const <String, StarMapCachedNode>{
          'fog_secret': StarMapCachedNode(position: Offset.zero),
        },
      );
      String? fogSelected;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageDark),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SizedBox(
                width: 640,
                height: 440,
                child: MemoryStarMap(
                  sessionId: 'fog-only',
                  cache: fogOnlyCache,
                  nodes: const <StarMapNode>[
                    StarMapNode(
                      id: 'fog_secret',
                      label: '绝密清查令',
                      kind: StarMapNodeKind.rift,
                      kindLabel: '秘密',
                      detailSummary: '不应泄露的内容',
                      isKnownToActor: false,
                    ),
                  ],
                  edges: const <StarMapEdge>[],
                  selectedNodeId: fogSelected,
                  actorFogEnabled: true,
                  onSelectNode: (id) => setState(() => fogSelected = id),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_star_map_canvas')));
      await tester.pumpAndSettle();
      expect(fogSelected, isNull);
      expect(
        find.byKey(const Key('vela_star_map_node_detail_card')),
        findsNothing,
      );

      // 5. 加载态 / 错误态 + 重试 / 真空态三态分明
      var retryTapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageLight),
          home: const Scaffold(
            body: SizedBox(
              width: 400,
              height: 300,
              child: MemoryStarMap(
                nodes: <StarMapNode>[],
                edges: <StarMapEdge>[],
                isLoading: true,
              ),
            ),
          ),
        ),
      );
      expect(find.text(VelaL10n.memory.loadingStarMap), findsOneWidget);
      expect(find.text(VelaL10n.memory.emptyStarMap), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageLight),
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 300,
              child: MemoryStarMap(
                nodes: const <StarMapNode>[],
                edges: const <StarMapEdge>[],
                errorMessage: '投影超时',
                onRetry: () => retryTapped += 1,
              ),
            ),
          ),
        ),
      );
      expect(find.text(VelaL10n.memory.starMapLoadFailed), findsOneWidget);
      expect(find.text(VelaL10n.memory.emptyStarMap), findsNothing);
      await tester.tap(find.byKey(const Key('vela_star_map_retry_btn')));
      expect(retryTapped, 1);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageLight),
          home: const Scaffold(
            body: SizedBox(
              width: 400,
              height: 300,
              child: MemoryStarMap(
                nodes: <StarMapNode>[],
                edges: <StarMapEdge>[],
              ),
            ),
          ),
        ),
      );
      expect(find.text(VelaL10n.memory.emptyStarMap), findsOneWidget);
    });

    testWidgets('全屏星图弹窗通过 ListenableBuilder 实时响应选中节点与浮卡，召回透视展示实时预览与相对归一化进度条', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Stage0TestGateway()
        ..returnEmptyOnLoad = false
        ..customRecall = const RecallXRayVm(
          recallId: 'rec_norm',
          tokenBudget: 1200,
          tokenUsed: 320,
          seedNodeIds: <String>{'n_shen'},
          activeNodeIds: <String>{'n_shen'},
          activeEdgeIds: <String>{},
          candidates: <RecallCandidateVm>[
            RecallCandidateVm(
              id: 'cand_clock',
              label: '当前时钟',
              kind: StarMapNodeKind.event,
              score: 1000,
              included: true,
              reason: '来源：clock',
              nodeId: 'n_shen',
              floor: 0,
              excerpt: '第 3 日 · 暮色',
            ),
            RecallCandidateVm(
              id: 'cand_half',
              label: '双锚线索',
              kind: StarMapNodeKind.loop,
              score: 500,
              included: true,
              reason: '来源：thread',
              nodeId: 'n_loop_seal',
              floor: 0,
              excerpt: '追查双锚火漆印',
            ),
          ],
        );

      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      final library = LibraryController(gateway: gw, shell: shell);
      final settings = SettingsController(
        gateway: gw,
        shell: shell,
        stageController: stage,
      );
      addTearDown(() async {
        settings.dispose();
        library.dispose();
        stage.dispose();
        shell.dispose();
        await gw.dispose();
      });

      await settings.updatePolicy(
        const NarrativePolicyVm(enableSilentHistorian: true, enableRerank: true),
      );
      await stage.openSession('sess_wugang_1');
      stage.setBackstageTab(1);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageLight),
          home: Scaffold(
            body: SizedBox(
              width: 380,
              height: 820,
              child: BackstageDrawerContent(
                stageController: stage,
                libraryController: library,
                settingsController: settings,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 打开全屏星图弹窗，并在弹窗子树内精准验证选中态与详情浮卡实时更新
      await tester.tap(find.byKey(const Key('vela_starmap_fullscreen_btn')));
      await tester.pumpAndSettle();

      final fullscreenBody = find.byKey(const Key('vela_fullscreen_starmap_body'));
      expect(fullscreenBody, findsOneWidget);
      expect(
        find.descendant(
          of: fullscreenBody,
          matching: find.byKey(const Key('vela_star_map_node_detail_card')),
        ),
        findsNothing,
      );

      stage.selectStarNode('n_ev_arrive');
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: fullscreenBody,
          matching: find.byKey(const Key('vela_star_map_node_detail_card')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: fullscreenBody, matching: find.text('事实与状态')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: fullscreenBody, matching: find.text('第 3 层')),
        findsOneWidget,
      );

      // 关闭全屏弹窗
      Navigator.of(
        tester.element(
          find.descendant(
            of: fullscreenBody,
            matching: find.byKey(const Key('vela_star_map_detail_close')),
          ),
        ),
      ).pop();
      await tester.pumpAndSettle();

      // 2. 切到召回透视 Tab -> 展示「实时召回预览」、原始分值 1000 / 500、相对进度条 1.0 / 0.5
      await tester.tap(find.byKey(const Key('vela_backstage_tab_2')));
      await tester.pumpAndSettle();
      expect(find.text(VelaL10n.memory.recallLivePreview), findsOneWidget);
      expect(find.text('1000'), findsOneWidget);
      expect(find.text('500'), findsOneWidget);
      expect(find.text('100%'), findsNothing);

      final bar1 = tester.widget<FractionallySizedBox>(
        find.byKey(const Key('vela_xray_bar_cand_clock')),
      );
      final bar2 = tester.widget<FractionallySizedBox>(
        find.byKey(const Key('vela_xray_bar_cand_half')),
      );
      expect(bar1.widthFactor, closeTo(1.0, 1e-6));
      expect(bar2.widthFactor, closeTo(0.5, 1e-6));

      // [L2] 点击非星图节点（如 clock / tracker:*）不写入无效 selectedStarNodeId，也不误切星图页签
      stage.setBackstageTab(2);
      stage.selectStarNode('n_shen');
      stage.triggerRecallRipple(
        const RecallCandidateVm(
          id: 'rc_clock',
          label: '时钟',
          kind: StarMapNodeKind.event,
          score: 1000,
          included: true,
          reason: '来源：clock',
          nodeId: 'clock',
          floor: 0,
          excerpt: '第 3 日',
        ),
        focusStarMap: true,
      );
      expect(stage.selectedStarNodeId, 'n_shen');
      expect(stage.backstageTabIndex, 2);
    });
  });

  group('阶段 0 · 审查回归（H1–H4 + L1/L3）', () {
    test('[H1] 拖动切片立即清空选中节点；切片查询失败回退到已提交楼层，不把旧图标成目标楼层', () async {
      final gw = _Stage0TestGateway();
      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      addTearDown(() async {
        stage.dispose();
        shell.dispose();
        await gw.dispose();
      });
      stage.syncNarrativePolicy(
        const NarrativePolicyVm(enableSilentHistorian: true),
      );

      gw.starMapGates['sess_wugang_1|true|head'] =
          Completer<StarMapProjectionVm>()..complete(
            const StarMapProjectionVm(
              nodes: <StarMapNode>[
                StarMapNode(
                  id: 'n_late',
                  label: '末层事实',
                  kind: StarMapNodeKind.event,
                  floor: 6,
                  exactFloor: 6,
                ),
              ],
              edges: <StarMapEdge>[],
              minFloor: 1,
              maxFloor: 6,
              clockLabel: '第 6 日',
            ),
          );
      await stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);
      stage.selectStarNode('n_late');
      expect(stage.selectedStarNodeId, 'n_late');
      expect(stage.committedStarMapFloorSlice, isNull);

      // 拖动到第 2 层：必须立刻清空选中节点，且加载中标记 pendingSlice，不误报已提交
      gw.starMapGates.clear();
      gw.failStarMap = true;
      stage.setStarMapFloorSlice(2);
      expect(stage.selectedStarNodeId, isNull);
      expect(stage.starMapFloorSlice, 2);
      expect(stage.committedStarMapFloorSlice, isNull);
      expect(stage.isStarMapSlicePending, isTrue);

      // 防抖触发查询并失败 -> 滑块目标自动回退到 committedStarMapFloorSlice (null)
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(stage.starMapLoading, isFalse);
      expect(stage.starMapError, isNotNull);
      expect(stage.starMapFloorSlice, isNull);
      expect(stage.isStarMapSlicePending, isFalse);
    });

    testWidgets('[H2] 自动播放接入真实控制器归一化后，播到最新层自动停止且绝不循环回第 1 层', (
      tester,
    ) async {
      final gw = _Stage0TestGateway()..returnEmptyOnLoad = false;
      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      addTearDown(() async {
        stage.dispose();
        shell.dispose();
        await gw.dispose();
      });
      stage.syncNarrativePolicy(
        const NarrativePolicyVm(enableSilentHistorian: true),
      );
      await stage.openSession('sess_wugang_1');
      await tester.pump();
      expect(stage.starMapHeadMaxFloor, 4);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageLight),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: stage,
              builder: (context, _) {
                final s = stage.activeStage!;
                return MemoryTimeScrubber(
                  minFloor: s.starMap.minFloor,
                  maxFloor: stage.starMapHeadMaxFloor,
                  selectedFloor: stage.starMapFloorSlice,
                  onFloorChanged: stage.setStarMapFloorSlice,
                  isPendingSlice: stage.isStarMapSlicePending,
                  hasSliceError: stage.starMapError != null,
                  contextKey: '${s.session.id}|${s.epistemicStrict}',
                );
              },
            ),
          ),
        ),
      );

      // 点击播放：从第 1 层依次推进 1 -> 2 -> 3 -> 最新(null) 后停止
      await tester.tap(find.byKey(const Key('vela_scrubber_play')));
      await tester.pump();
      expect(stage.starMapFloorSlice, 1);

      await tester.pump(const Duration(milliseconds: 850));
      expect(stage.starMapFloorSlice, 2);

      await tester.pump(const Duration(milliseconds: 850));
      expect(stage.starMapFloorSlice, 3);

      await tester.pump(const Duration(milliseconds: 850));
      expect(stage.starMapFloorSlice, isNull);

      // 再过两轮播放周期：绝不能循环回第 1 层
      await tester.pump(const Duration(milliseconds: 1700));
      expect(stage.starMapFloorSlice, isNull);
    });

    test('[H3] 后台 node_evolved 的旧全知 loadSession 晚于严格视角切换返回时被丢弃', () async {
      final gw = _Stage0TestGateway()..currentStrict = false;
      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      addTearDown(() async {
        stage.dispose();
        shell.dispose();
        await gw.dispose();
      });
      stage.syncNarrativePolicy(
        const NarrativePolicyVm(enableSilentHistorian: true),
      );
      await stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);
      expect(stage.activeStage!.epistemicStrict, isFalse);

      // 1. 后台 node_evolved 发起 loadSession，挂起在 Completer 上（将返回旧全知快照）
      final staleOmniscientLoad = Completer<StageStateVm>();
      gw.loadSessionQueue.add(staleOmniscientLoad);
      gw.customEvents.add(
        const GatewayBackgroundEvent(
          kind: 'node_evolved',
          sessionId: 'sess_wugang_1',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // 2. 期间用户切换到严格视角并率先完成
      await stage.updateToggles(epistemicStrict: true);
      expect(stage.activeStage!.epistemicStrict, isTrue);

      // 3. 迟到的旧全知 loadSession 返回 -> 必须被快照版本拦截，绝不覆盖严格视角
      staleOmniscientLoad.complete(
        await gw.buildStageSnapshot('sess_wugang_1', strict: false),
      );
      await Future<void>.delayed(Duration.zero);
      expect(stage.activeStage!.epistemicStrict, isTrue);

      // 4. 反向交错：用户先切回全知（挂起在配置写入），期间后台 node_evolved 抢先触发 -> 后台被拦截且绝不误杀用户切换
      final writeGate = Completer<void>();
      gw.toggleWriteGate = writeGate;
      final toggleFuture = stage.updateToggles(epistemicStrict: false);
      await Future<void>.delayed(Duration.zero);
      gw.customEvents.add(
        const GatewayBackgroundEvent(
          kind: 'node_evolved',
          sessionId: 'sess_wugang_1',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      // 写入放行后，用户切换必须成功落地为全知视角
      writeGate.complete();
      gw.toggleWriteGate = null;
      await toggleFuture;
      expect(stage.activeStage!.epistemicStrict, isFalse);
    });

    test('[H4 + L1] 历史切片遇后台演化保留 headMaxFloor 不退化；切分支失败不卡死 starMapLoading', () async {
      final gw = _Stage0TestGateway();
      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      addTearDown(() async {
        stage.dispose();
        shell.dispose();
        await gw.dispose();
      });
      stage.syncNarrativePolicy(
        const NarrativePolicyVm(enableSilentHistorian: true),
      );

      gw.starMapGates['sess_wugang_1|true|head'] =
          Completer<StarMapProjectionVm>()..complete(
            const StarMapProjectionVm(
              nodes: <StarMapNode>[
                StarMapNode(id: 'n8', label: '第八层', kind: StarMapNodeKind.event, floor: 8, exactFloor: 8),
              ],
              edges: <StarMapEdge>[],
              minFloor: 1,
              maxFloor: 8,
              clockLabel: '第 8 日',
            ),
          );
      await stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);
      expect(stage.starMapHeadMaxFloor, 8);

      // 切到历史第 2 层并落库提交
      gw.starMapGates['sess_wugang_1|true|2'] = Completer<StarMapProjectionVm>()
        ..complete(
          const StarMapProjectionVm(
            nodes: <StarMapNode>[
              StarMapNode(id: 'n2', label: '第二层', kind: StarMapNodeKind.event, floor: 2, exactFloor: 2),
            ],
            edges: <StarMapEdge>[],
            minFloor: 1,
            maxFloor: 2,
            clockLabel: '第 2 日',
          ),
        );
      stage.setStarMapFloorSlice(2);
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(stage.activeStage!.starMap.maxFloor, 2);
      expect(stage.committedStarMapFloorSlice, 2);
      expect(stage.starMapHeadMaxFloor, 8);

      // [H4] 此时触发 node_evolved，新 HEAD 星图尚未返回前复用旧第 2 层图谱 -> headMaxFloor 绝不退化为 2
      final nextHeadGate = Completer<StarMapProjectionVm>();
      gw.starMapGates['sess_wugang_1|true|head'] = nextHeadGate;
      gw.customEvents.add(
        const GatewayBackgroundEvent(
          kind: 'node_evolved',
          sessionId: 'sess_wugang_1',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(stage.starMapFloorSlice, isNull);
      expect(stage.starMapHeadMaxFloor, 8);
      expect(stage.starMapLoading, isTrue);

      // [L1] 在星图仍在 loading 时切分支失败 -> 保留原舞台且不卡死在旧 loading 上
      gw.failSwitchBranch = true;
      gw.starMapGates.clear();
      await stage.switchBranch('br_confront');
      await Future<void>.delayed(Duration.zero);
      expect(stage.activeStage!.session.id, 'sess_wugang_1');
      expect(stage.starMapLoading, isFalse);
    });
  });
}
