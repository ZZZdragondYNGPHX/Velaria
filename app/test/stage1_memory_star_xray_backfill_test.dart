import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/pages/stage/backstage_drawer.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

class _Stage1TestGateway extends DemoVelariaGateway {
  _Stage1TestGateway({
    this.customStarMap,
    this.customRecall,
    this.chronicleStatusByPassage = const <String, String>{},
    this.clearOtherEvolutionOnPassages = false,
    this.initialAutoExtractMemory = true,
  });

  final StarMapProjectionVm? customStarMap;
  final RecallXRayVm? customRecall;
  final Map<String, String> chronicleStatusByPassage;
  final bool clearOtherEvolutionOnPassages;
  final bool initialAutoExtractMemory;

  final StreamController<GatewayBackgroundEvent> customEvents =
      StreamController<GatewayBackgroundEvent>.broadcast();

  final List<({String sessionId, String nodeId, bool force})> backfillCalls =
      <({String sessionId, String nodeId, bool force})>[];
  Completer<sdk.NodeMeta>? backfillGate;
  bool failBackfill = false;
  int starMapQueryCount = 0;
  int loadSessionCount = 0;
  final Map<String, String> persistedStatusOverride = <String, String>{};

  @override
  Stream<GatewayBackgroundEvent> get backgroundEvents => customEvents.stream;

  @override
  Future<void> dispose() async {
    await customEvents.close();
    await super.dispose();
  }

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    loadSessionCount += 1;
    final base = await super.loadSession(sessionId);
    final passages = base.passages
        .map((p) {
          final status =
              persistedStatusOverride[p.id] ?? chronicleStatusByPassage[p.id];
          if (clearOtherEvolutionOnPassages) {
            return p.copyWith(
              clearEvolution: status == null,
              chronicleStatus: status,
              clearChronicleStatus: status == null,
              evolution: status == null
                  ? null
                  : EvolutionSummaryVm(chronicleStatus: status),
            );
          }
          if (status == null) return p;
          return p.copyWith(
            chronicleStatus: status,
            evolution: (p.evolution ?? const EvolutionSummaryVm()).copyWith(
              chronicleStatus: status,
            ),
          );
        })
        .toList(growable: false);
    return base.copyWith(
      autoExtractMemory: initialAutoExtractMemory,
      passages: passages,
      starMap: customStarMap ?? base.starMap,
      recallXRay: customRecall ?? base.recallXRay,
    );
  }

  @override
  Future<StarMapProjectionVm> queryStarMap(
    String sessionId, {
    required bool strict,
    int? maxDepth,
    String? viewerEntityId,
  }) async {
    starMapQueryCount += 1;
    if (customStarMap != null) return customStarMap!;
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
    if (customRecall != null) return customRecall!;
    return super.queryRecallOnly(sessionId, strict: strict, query: query);
  }

  @override
  Future<sdk.NodeMeta> backfillChronicle(
    String sessionId,
    String nodeId, {
    bool force = false,
  }) async {
    backfillCalls.add((sessionId: sessionId, nodeId: nodeId, force: force));
    if (failBackfill) {
      throw StateError('史官模型连接超时');
    }
    if (backfillGate != null) {
      return backfillGate!.future;
    }
    persistedStatusOverride[nodeId] = 'done';
    return super.backfillChronicle(sessionId, nodeId, force: force);
  }
}

void main() {
  group('阶段 1 · 记忆星图真实语义映射与因果/分区视图', () {
    test('mapStarMap 完整消费 StarPoint/StarEdge 因果边、失效边、salience(含0.0)、firstDepth、情态、多证据、别名与分区', () {
      const raw = sdk.StarMap(
        points: <sdk.StarPoint>[
          sdk.StarPoint(
            id: 'ent_shen',
            label: '沈清梧',
            kind: 'entity',
            firstDepth: 2,
            lastDepth: 9,
            salience: 0.9,
            zone: 'active',
          ),
          sdk.StarPoint(
            id: 'ev_fire',
            label: '钟楼起火',
            kind: 'event',
            firstDepth: 4,
            lastDepth: 4,
            salience: 0.95,
            modality: sdk.Modality.fact,
            zone: 'far',
          ),
          sdk.StarPoint(
            id: 'st_alibi',
            label: '声称人在码头',
            kind: 'state',
            firstDepth: 7,
            lastDepth: 7,
            salience: 0.0,
            modality: sdk.Modality.claim,
            zone: 'bridge',
          ),
          sdk.StarPoint(
            id: 'th_key',
            label: '黄铜钥匙去向',
            kind: 'thread',
            firstDepth: 3,
            lastDepth: 8,
            salience: 0.6,
            zone: 'active',
          ),
          sdk.StarPoint(
            id: 'cl_secret',
            label: '暗阁密约',
            kind: 'fact',
            firstDepth: 8,
            lastDepth: 8,
            salience: 0.7,
            modality: sdk.Modality.plan,
            zone: 'active',
          ),
        ],
        edges: <sdk.StarEdge>[
          sdk.StarEdge(
            id: 'ce_causes_1',
            source: 'ev_fire',
            target: 'st_alibi',
            kind: 'causes',
            relation: 'causes',
            validFromDepth: 4,
            weight: 1.5,
          ),
          sdk.StarEdge(
            id: 'ce_contra_2',
            source: 'st_alibi',
            target: 'ev_fire',
            kind: 'contradicts',
            relation: 'contradicts',
            validFromDepth: 7,
            invalidAtDepth: 9,
            weight: 1.2,
          ),
          sdk.StarEdge(
            id: 'se_part_1',
            source: 'ent_shen',
            target: 'ev_fire',
            kind: 'participant',
            relation: 'witness',
            validFromDepth: 4,
            weight: 1.0,
          ),
        ],
        state: sdk.WorldState(
          depth: 9,
          time: '第 4 日 · 夜雨',
          entities: <sdk.Entity>[
            sdk.Entity(
              id: 'ent_shen',
              name: '沈清梧',
              kind: 'person',
              depth: 2,
              description: '旧书店掌柜',
              aliases: <String>['沈掌柜', '雾港书商'],
              visibility: sdk.Visibility.public,
            ),
          ],
          claims: <sdk.Claim>[
            sdk.Claim(
              id: 'ev_fire',
              kind: sdk.ClaimKind.event,
              subjectEntityId: 'ent_shen',
              predicate: '目击',
              value: '钟楼起火',
              depth: 4,
              salience: 0.95,
              modality: sdk.Modality.fact,
              sceneTag: '钟楼外阶',
              evidenceStale: true,
              evidences: <sdk.Evidence>[
                sdk.Evidence(nodeId: 'n4', quote: '火舌从钟楼三层扑出。'),
                sdk.Evidence(nodeId: 'n5', quote: '铜钟在浓烟里闷响一声。'),
                sdk.Evidence(nodeId: 'n6', quote: '灰烬落满石阶。'),
              ],
              visibility: sdk.Visibility.public,
            ),
            sdk.Claim(
              id: 'st_alibi',
              kind: sdk.ClaimKind.state,
              subjectEntityId: 'ent_shen',
              predicate: '供述',
              value: '声称人在码头',
              depth: 7,
              salience: 0.0,
              modality: sdk.Modality.claim,
              visibility: sdk.Visibility.public,
            ),
            sdk.Claim(
              id: 'cl_secret',
              kind: sdk.ClaimKind.fact,
              subjectEntityId: 'ent_shen',
              predicate: '密谋',
              value: '暗阁密约',
              depth: 8,
              modality: sdk.Modality.plan,
              visibility: sdk.Visibility.secret,
            ),
          ],
          threads: <sdk.Thread>[
            sdk.Thread(
              id: 'th_key',
              title: '黄铜钥匙去向',
              summary: '寻找钟楼钥匙',
              firstDepth: 3,
              depth: 8,
              status: sdk.ThreadStatus.open,
              visibility: sdk.Visibility.public,
            ),
          ],
        ),
      );

      final mapped = NativeVelariaGateway.mapStarMap(
        raw,
        clockLabel: '第 4 日 · 夜雨',
        strict: false,
      );

      expect(mapped.maxFloor, 9);
      expect(mapped.entityCount, 1);
      expect(mapped.eventCount, 1);
      expect(mapped.factCount, 2);
      expect(mapped.threadCount, 1);
      expect(mapped.riftCount, 0);
      expect(mapped.secretCount, 1);
      expect(mapped.activeEdgeCount, 2);
      expect(mapped.invalidEdgeCount, 1);
      expect(mapped.hasZoneStats, isTrue);
      expect(mapped.farZoneCount, 1);
      expect(mapped.bridgeZoneCount, 1);
      expect(mapped.activeZoneCount, 3);

      // 实体具有真实首次出现层与别名
      final ent = mapped.nodes.firstWhere((n) => n.id == 'ent_shen');
      expect(ent.exactFloor, 2);
      expect(ent.aliases, <String>['沈掌柜', '雾港书商']);
      expect(ent.zone, 'active');

      // [L1] salience == 0.0 按最小重要性 0.75 映射，严格低于高 salience 与默认 0.5
      final ev = mapped.nodes.firstWhere((n) => n.id == 'ev_fire');
      expect(ev.semanticKind, 'event');
      expect(ev.kindLabel, '事件');
      expect(ev.sceneTag, '钟楼外阶');
      expect(ev.evidenceStale, isTrue);
      expect(ev.detailQuotes.length, 3);
      expect(ev.zone, 'far');

      final st = mapped.nodes.firstWhere((n) => n.id == 'st_alibi');
      expect(st.semanticKind, 'state');
      expect(st.kindLabel, '状态');
      expect(st.modality, 'claim');
      expect(st.zone, 'bridge');
      expect(st.importance, closeTo(0.75, 1e-6));
      expect(ev.importance, greaterThan(st.importance));

      // 线索具有真实 firstDepth
      final th = mapped.nodes.firstWhere((n) => n.id == 'th_key');
      expect(th.exactFloor, 3);

      // 全知视角保留普通秘密的事实属性与秘密标记（不再误归为裂隙），严格视角信任后端投影
      final secOmni = mapped.nodes.firstWhere((n) => n.id == 'cl_secret');
      expect(secOmni.kind, StarMapNodeKind.event);
      expect(secOmni.isSecret, isTrue);
      expect(secOmni.isKnownToActor, isFalse);
      final strictMapped = NativeVelariaGateway.mapStarMap(
        raw,
        clockLabel: '第 4 日 · 夜雨',
        strict: true,
      );
      expect(
        strictMapped.nodes.firstWhere((n) => n.id == 'cl_secret').isKnownToActor,
        isTrue,
      );

      // 稳定边 ID、因果语义、失效边、权重完整保留
      final causal = mapped.edges.firstWhere((e) => e.id == 'ce_causes_1');
      expect(causal.edgeKind, 'causes');
      expect(causal.isStrongCausal, isTrue);
      expect(causal.isInvalid, isFalse);
      expect(causal.validFromFloor, 4);
      expect(causal.weight, 1.5);
      expect(causal.label, '导致');

      final invalidContra = mapped.edges.firstWhere(
        (e) => e.id == 'ce_contra_2',
      );
      expect(invalidContra.edgeKind, 'contradicts');
      expect(invalidContra.isContradicts, isTrue);
      expect(invalidContra.isInvalid, isTrue);
      expect(invalidContra.invalidAtFloor, 9);
      expect(invalidContra.label, '矛盾');

      // [L5] 召回涟漪计划跳过失效边
      final plan = buildRecallRipplePlan(
        wave: const StarMapRecallWave(
          recallId: 'r_skip_invalid',
          seedNodeIds: <String>{'ev_fire'},
          activeNodeIds: <String>{'ev_fire', 'st_alibi'},
          activeEdgeIds: <String>{'ce_causes_1', 'ce_contra_2'},
        ),
        visibleNodes: mapped.nodes,
        visibleEdges: mapped.edges,
      );
      expect(plan.edgePlans.containsKey('ce_causes_1'), isTrue);
      expect(plan.edgePlans.containsKey('ce_contra_2'), isFalse);
    });

    testWidgets('节点详情浮卡展示情态/场景/多引文(+N)/证据失配/别名，且入边/出边方向准确不倒写', (
      tester,
    ) async {
      final cache = StarMapSessionCache();
      cache.save(
        'stage1-detail',
        positions: const <String, StarMapCachedNode>{
          'ev_1': StarMapCachedNode(position: Offset.zero),
          'ent_1': StarMapCachedNode(position: Offset(90, 0)),
          'ev_cause': StarMapCachedNode(position: Offset(-90, 0)),
          'ev_effect': StarMapCachedNode(position: Offset(0, -90)),
          'sec_fog': StarMapCachedNode(position: Offset(0, 90)),
        },
      );

      final nodes = const <StarMapNode>[
        StarMapNode(
          id: 'ev_1',
          label: '宣称子时离港',
          kind: StarMapNodeKind.event,
          semanticKind: 'event',
          kindLabel: '事件',
          exactFloor: 5,
          modality: 'claim',
          sceneTag: '三号码头',
          detailSummary: '沈清梧 · 供述 · 子时离港',
          detailQuotes: <String>[
            '第一条原文引文：钟声响时船已解缆。',
            '第二条原文引文：栈桥灯火熄灭。',
            '第三条原文引文：潮水退至石阶。',
          ],
          evidenceStale: true,
        ),
        StarMapNode(
          id: 'ent_1',
          label: '沈清梧',
          kind: StarMapNodeKind.entity,
          semanticKind: 'entity',
          kindLabel: '人物',
          exactFloor: 1,
          aliases: <String>['沈掌柜', '旧书商'],
          detailSummary: '潮声书店主人',
        ),
        StarMapNode(
          id: 'ev_cause',
          label: '封港令下达',
          kind: StarMapNodeKind.event,
          semanticKind: 'event',
          kindLabel: '事件',
          exactFloor: 4,
        ),
        StarMapNode(
          id: 'ev_effect',
          label: '巡防艇搜查',
          kind: StarMapNodeKind.event,
          semanticKind: 'event',
          kindLabel: '事件',
          exactFloor: 6,
        ),
        StarMapNode(
          id: 'sec_fog',
          label: '暗阁密件',
          kind: StarMapNodeKind.rift,
          kindLabel: '秘密',
          isKnownToActor: false,
        ),
      ];
      final edges = const <StarMapEdge>[
        StarMapEdge(
          id: 'e_struct',
          sourceId: 'ent_1',
          targetId: 'ev_1',
          edgeKind: 'participant',
          label: '主体',
          isParticipation: true,
        ),
        // ev_cause -> ev_1 (对 ev_1 是入边：← 导致)
        StarMapEdge(
          id: 'e_causal_in',
          sourceId: 'ev_cause',
          targetId: 'ev_1',
          edgeKind: 'causes',
          label: '导致',
        ),
        // ev_1 -> ev_effect (对 ev_1 是出边：促成 →)
        StarMapEdge(
          id: 'e_causal_out',
          sourceId: 'ev_1',
          targetId: 'ev_effect',
          edgeKind: 'enables',
          label: '促成',
        ),
        StarMapEdge(
          id: 'e_fog',
          sourceId: 'ev_1',
          targetId: 'sec_fog',
          edgeKind: 'enables',
          label: '促成',
        ),
      ];

      String? selected = 'ev_1';
      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageLight),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SizedBox(
                width: 680,
                height: 460,
                child: MemoryStarMap(
                  sessionId: 'stage1-detail',
                  cache: cache,
                  nodes: nodes,
                  edges: edges,
                  selectedNodeId: selected,
                  actorFogEnabled: true,
                  onSelectNode: (id) => setState(() => selected = id),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 情态「说辞」、场景「三号码头」、前 2 条引文 + 「+1」、证据失配轻提示
      expect(find.text('说辞'), findsOneWidget);
      expect(find.text('三号码头'), findsOneWidget);
      expect(find.text('第一条原文引文：钟声响时船已解缆。'), findsOneWidget);
      expect(find.text('第二条原文引文：栈桥灯火熄灭。'), findsOneWidget);
      expect(find.text('第三条原文引文：潮水退至石阶。'), findsNothing);
      expect(find.byKey(const Key('vela_star_map_quote_more')), findsOneWidget);
      expect(find.text('+1'), findsOneWidget);
      expect(
        find.byKey(const Key('vela_star_map_evidence_stale')),
        findsOneWidget,
      );
      expect(find.text(VelaL10n.memory.evidenceStaleHint), findsOneWidget);

      // [L2] 邻居芯片准确区分入边与出边方向，不把「封港令下达 导致 宣称子时离港」倒写
      final inChip = find.byKey(const Key('vela_star_map_neighbor_ev_cause'));
      final outChip = find.byKey(const Key('vela_star_map_neighbor_ev_effect'));
      expect(find.descendant(of: inChip, matching: find.text('← 导致')), findsOneWidget);
      expect(find.descendant(of: inChip, matching: find.text('导致 →')), findsNothing);
      expect(find.descendant(of: outChip, matching: find.text('促成 →')), findsOneWidget);
      expect(find.descendant(of: outChip, matching: find.text('← 促成')), findsNothing);

      // 迷雾邻居被隔离，因果邻居排在结构邻居之前
      expect(find.byKey(const Key('vela_star_map_neighbor_sec_fog')), findsNothing);
      final causalChipPos = tester.getTopLeft(inChip);
      final structChipPos = tester.getTopLeft(
        find.byKey(const Key('vela_star_map_neighbor_ent_1')),
      );
      expect(causalChipPos.dx, lessThan(structChipPos.dx));

      // 点击入边邻居切换到 ev_cause -> 此时看到指向 ev_1 的出边「导致 →」
      await tester.tap(inChip);
      await tester.pumpAndSettle();
      expect(selected, 'ev_cause');
      final backToEv1 = find.byKey(const Key('vela_star_map_neighbor_ev_1'));
      expect(find.descendant(of: backToEv1, matching: find.text('导致 →')), findsOneWidget);

      // 切回 ev_1 再点击实体邻居 -> 展示别名且不展示默认 fact 情态徽标
      await tester.tap(backToEv1);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_star_map_neighbor_ent_1')));
      await tester.pumpAndSettle();
      expect(selected, 'ent_1');
      expect(find.byKey(const Key('vela_star_map_aliases')), findsOneWidget);
      expect(find.text('别名：沈掌柜 · 旧书商'), findsOneWidget);
      expect(find.byKey(const Key('vela_star_map_modality_badge')), findsNothing);
    });

    testWidgets('[H3] MemoryTimeScrubber 分区条色块真实渲染高度为 4.0 且宽度按比例分布，无 zone 不编造', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageDark),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 428,
                child: MemoryTimeScrubber(
                  minFloor: 1,
                  maxFloor: 10,
                  selectedFloor: null,
                  entityCount: 3,
                  eventCount: 2,
                  factCount: 4,
                  threadCount: 1,
                  activeEdgeCount: 7,
                  invalidEdgeCount: 2,
                  farZoneCount: 2,
                  bridgeZoneCount: 3,
                  activeZoneCount: 5,
                  onFloorChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('实体 3 · 事件 2 · 事实 4 · 线索 1 · 有效 7 · 失效 2'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('vela_scrubber_zone_bar')), findsOneWidget);
      expect(find.text('远期 2'), findsOneWidget);
      expect(find.text('热桥接 3'), findsOneWidget);
      expect(find.text('活跃窗 5'), findsOneWidget);

      final farSize = tester.getSize(
        find.byKey(const Key('vela_scrubber_zone_far')),
      );
      final bridgeSize = tester.getSize(
        find.byKey(const Key('vela_scrubber_zone_bridge')),
      );
      final activeSize = tester.getSize(
        find.byKey(const Key('vela_scrubber_zone_active')),
      );
      expect(farSize.height, closeTo(4.0, 1e-6));
      expect(bridgeSize.height, closeTo(4.0, 1e-6));
      expect(activeSize.height, closeTo(4.0, 1e-6));
      final totalWidth = farSize.width + bridgeSize.width + activeSize.width;
      expect(totalWidth, greaterThan(0));
      expect(farSize.width / totalWidth, closeTo(0.2, 0.02));
      expect(bridgeSize.width / totalWidth, closeTo(0.3, 0.02));
      expect(activeSize.width / totalWidth, closeTo(0.5, 0.02));

      // 无 zone 数据时不编造分区条
      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageDark),
          home: Scaffold(
            body: MemoryTimeScrubber(
              minFloor: 1,
              maxFloor: 10,
              selectedFloor: null,
              entityCount: 3,
              factCount: 4,
              threadCount: 1,
              activeEdgeCount: 7,
              onFloorChanged: (_) {},
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('vela_scrubber_zone_bar')), findsNothing);
    });
  });

  group('阶段 1 · 召回透视真实可解释视图（实测/预览、入选/淘汰、桥接与因果边联动）', () {
    test('mapRecallXRay 映射 last_generation/preview、memoryBudget、included/reason、bridge 与 selectedEdgeIds', () {
      const rawRay = sdk.RecallXRay(
        mode: 'last_generation',
        budget: 4000,
        used: 1820,
        memoryBudget: 1200,
        memoryUsed: 460,
        bridgeNodeIds: <String>['turn_bridge_3'],
        selectedEdgeIds: <String>['ce_causes_1'],
        items: <sdk.RecallItem>[
          sdk.RecallItem(
            id: 'turn_bridge_3',
            kind: 'bridge',
            depth: 3,
            included: true,
            score: 1.0,
            reason: '紧邻原文窗口',
            sources: <String>['bridge'],
            text: '她低声提到钟楼失火的旧事。',
          ),
          sdk.RecallItem(
            id: 'ev_fire',
            kind: 'event',
            depth: 4,
            included: true,
            score: 18.5,
            reason: '关键词与因果链双命中',
            sources: <String>['bm25', 'graph'],
            text: '钟楼三层起火',
          ),
          sdk.RecallItem(
            id: 'cl_dropped',
            kind: 'fact',
            depth: 2,
            included: false,
            score: -1.25,
            reason: '超出记忆预算或候选上限',
            sources: <String>['rerank'],
            text: '码头昨日风向偏南',
          ),
        ],
      );

      final mapped = NativeVelariaGateway.mapRecallXRay(rawRay);
      expect(mapped.mode, 'last_generation');
      expect(mapped.isLastGeneration, isTrue);
      expect(mapped.memoryBudget, 1200);
      expect(mapped.memoryUsed, 460);
      expect(mapped.bridgeNodeIds, <String>{'turn_bridge_3'});
      expect(mapped.selectedEdgeIds, <String>{'ce_causes_1'});
      expect(mapped.activeEdgeIds, <String>{'ce_causes_1'});
      expect(mapped.seedNodeIds, <String>{'ev_fire'});

      expect(mapped.candidates[0].isBridge, isTrue);
      expect(mapped.candidates[0].itemKind, 'bridge');
      expect(mapped.candidates[0].included, isTrue);
      expect(mapped.candidates[0].floor, 3);
      expect(mapped.candidates[0].reason, '紧邻原文窗口');

      expect(mapped.candidates[1].included, isTrue);
      expect(mapped.candidates[1].itemKind, 'event');
      expect(mapped.candidates[1].score, 18.5);

      expect(mapped.candidates[2].included, isFalse);
      expect(mapped.candidates[2].score, -1.25);
      expect(mapped.candidates[2].reason, '超出记忆预算或候选上限');

      final previewMapped = NativeVelariaGateway.mapRecallXRay(
        const sdk.RecallXRay(mode: 'preview', budget: 2000, used: 300),
      );
      expect(previewMapped.mode, 'preview');
      expect(previewMapped.isLastGeneration, isFalse);
    });

    testWidgets('_RecallXRayTab 分别展示 last_generation 与 preview 模式、入选高亮与未入选折叠并联动因果边', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const starMap = StarMapProjectionVm(
        nodes: <StarMapNode>[
          StarMapNode(
            id: 'ev_fire',
            label: '钟楼起火',
            kind: StarMapNodeKind.event,
            semanticKind: 'event',
            exactFloor: 4,
          ),
          StarMapNode(
            id: 'st_alibi',
            label: '码头不在场证明',
            kind: StarMapNodeKind.event,
            semanticKind: 'state',
            exactFloor: 7,
          ),
        ],
        edges: <StarMapEdge>[
          StarMapEdge(
            id: 'ce_causes_1',
            sourceId: 'ev_fire',
            targetId: 'st_alibi',
            edgeKind: 'causes',
            label: '导致',
          ),
        ],
        minFloor: 1,
        maxFloor: 7,
        clockLabel: '第 4 日',
      );
      const lastGenXray = RecallXRayVm(
        recallId: 'rec_last_gen',
        mode: 'last_generation',
        tokenBudget: 4000,
        tokenUsed: 1800,
        memoryBudget: 1200,
        memoryUsed: 480,
        seedNodeIds: <String>{'ev_fire'},
        activeNodeIds: <String>{'ev_fire', 'st_alibi'},
        activeEdgeIds: <String>{'ce_causes_1'},
        bridgeNodeIds: <String>{'turn_bridge_3'},
        selectedEdgeIds: <String>{'ce_causes_1'},
        candidates: <RecallCandidateVm>[
          RecallCandidateVm(
            id: 'cand_fire',
            label: '钟楼起火',
            kind: StarMapNodeKind.event,
            itemKind: 'event',
            score: 18.5,
            included: true,
            reason: '因果链命中',
            nodeId: 'ev_fire',
            floor: 4,
            excerpt: '钟楼三层起火',
          ),
          RecallCandidateVm(
            id: 'cand_bridge',
            label: '热桥接旧对话',
            kind: StarMapNodeKind.event,
            itemKind: 'bridge',
            isBridge: true,
            score: 1.0,
            included: true,
            reason: '紧邻原文窗口',
            nodeId: 'turn_bridge_3',
            floor: 3,
            excerpt: '刚出窗的一句对白',
          ),
          RecallCandidateVm(
            id: 'cand_dropped',
            label: '低分淘汰项',
            kind: StarMapNodeKind.event,
            itemKind: 'fact',
            score: -2.5,
            included: false,
            reason: '超出记忆预算或候选上限',
            nodeId: 'cl_dropped',
            floor: 2,
            excerpt: '昨日天气晴',
          ),
        ],
      );

      final gw = _Stage1TestGateway(
        customStarMap: starMap,
        customRecall: lastGenXray,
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
      stage.setBackstageTab(2);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageLight),
          home: Scaffold(
            body: SizedBox(
              width: 390,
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

      // 1. 上轮生成实测模式
      expect(find.text(VelaL10n.memory.recallLastGeneration), findsOneWidget);
      expect(find.byKey(const Key('vela_xray_memory_budget')), findsOneWidget);
      expect(find.text('480 / 1200 tok'), findsOneWidget);
      expect(find.text('热桥接 1'), findsOneWidget);
      expect(find.text('关联边 1'), findsOneWidget);
      expect(find.text('已入选'), findsNWidgets(2));
      expect(find.text('未入选'), findsOneWidget);
      expect(find.text('超出记忆预算或候选上限'), findsOneWidget);
      expect(find.text('-2.50'), findsOneWidget);

      // 折叠未入选列表
      await tester.tap(find.byKey(const Key('vela_xray_excluded_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_xray_cand_cand_dropped')), findsNothing);

      // 点击非星图桥接项不误跳，点击真实星图节点触发涟漪并携带 selectedEdgeIds
      await tester.tap(find.byKey(const Key('vela_xray_cand_cand_bridge')));
      await tester.pumpAndSettle();
      expect(stage.backstageTabIndex, 2);

      await tester.tap(find.byKey(const Key('vela_xray_cand_cand_fire')));
      await tester.pumpAndSettle();
      expect(stage.backstageTabIndex, 1);
      expect(stage.selectedStarNodeId, 'ev_fire');
      expect(
        stage.activeRecallWave?.activeEdgeIds,
        contains('ce_causes_1'),
      );

      // 2. preview 模式展示「实时召回预览」
      final previewGw = _Stage1TestGateway(
        customStarMap: starMap,
        customRecall: const RecallXRayVm(
          recallId: 'rec_preview',
          mode: 'preview',
          tokenBudget: 2400,
          tokenUsed: 320,
          seedNodeIds: <String>{'ev_fire'},
          activeNodeIds: <String>{'ev_fire'},
          activeEdgeIds: <String>{},
          candidates: <RecallCandidateVm>[
            RecallCandidateVm(
              id: 'cand_prev',
              label: '实时命中项',
              kind: StarMapNodeKind.event,
              itemKind: 'event',
              score: 9.5,
              included: true,
              reason: '实时检索命中',
              nodeId: 'ev_fire',
              floor: 4,
              excerpt: '钟楼起火',
            ),
          ],
        ),
      );
      final pShell = AppShellController(gateway: previewGw);
      final pStage = StageSessionController(gateway: previewGw, shell: pShell);
      final pLib = LibraryController(gateway: previewGw, shell: pShell);
      final pSettings = SettingsController(
        gateway: previewGw,
        shell: pShell,
        stageController: pStage,
      );
      addTearDown(() async {
        pSettings.dispose();
        pLib.dispose();
        pStage.dispose();
        pShell.dispose();
        await previewGw.dispose();
      });
      await pSettings.updatePolicy(
        const NarrativePolicyVm(enableSilentHistorian: true, enableRerank: true),
      );
      await pStage.openSession('sess_wugang_1');
      pStage.setBackstageTab(2);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildVelaThemeData(VelaTheme.stageLight),
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 820,
              child: BackstageDrawerContent(
                key: const ValueKey('preview_drawer'),
                stageController: pStage,
                libraryController: pLib,
                settingsController: pSettings,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(VelaL10n.memory.recallLivePreview), findsOneWidget);
      expect(find.text(VelaL10n.memory.recallLastGeneration), findsNothing);
    });
  });

  group('阶段 1 · 迟到/失败史官段落补抽入口、竞态防重与审查回归', () {
    test('mapNodeMeta 正确映射 chronicleStatus(pending/done/stale/failed) 与 chronicleError 可见性策略', () {
      expect(
        NativeVelariaGateway.mapNodeMeta(const sdk.NodeMeta()),
        isNull,
      );
      final doneZero = NativeVelariaGateway.mapNodeMeta(
        const sdk.NodeMeta(chronicleStatus: 'done'),
      );
      expect(doneZero, isNotNull);
      expect(doneZero!.chronicleStatus, 'done');
      expect(doneZero.worldChangesCount, 0);
      expect(doneZero.needsBackfill, isFalse);

      final doneWithErr = NativeVelariaGateway.mapNodeMeta(
        const sdk.NodeMeta(
          chronicleStatus: 'done',
          chronicleError: '请求受限 (429)',
        ),
      );
      expect(doneWithErr, isNotNull);
      expect(doneWithErr!.chronicleStatus, 'done');
      expect(doneWithErr.chronicleError, '请求受限 (429)');
      expect(doneWithErr.hasChronicleFailure, isTrue);

      final pending = NativeVelariaGateway.mapNodeMeta(
        const sdk.NodeMeta(chronicleStatus: 'pending'),
      );
      expect(pending, isNotNull);
      expect(pending!.chronicleStatus, 'pending');

      final stale = NativeVelariaGateway.mapNodeMeta(
        const sdk.NodeMeta(chronicleStatus: 'stale'),
      );
      expect(stale, isNotNull);
      expect(stale!.chronicleStatus, 'stale');
      expect(stale.needsBackfill, isTrue);
      expect(stale.isBackfillFailed, isFalse);

      final failed = NativeVelariaGateway.mapNodeMeta(
        const sdk.NodeMeta(chronicleStatus: 'failed', facts: 1),
      );
      expect(failed, isNotNull);
      expect(failed!.chronicleStatus, 'failed');
      expect(failed.isBackfillFailed, isTrue);
      expect(failed.worldChangesCount, 1);

      // 纯正文关闭全局史官时不打扰；开启全局史官后即便关自动史官也可进入手动补抽/重抽
      expect(
        stale.visibleFor(
          const NarrativePolicyVm(enableSilentHistorian: false),
          autoExtractMemory: false,
        ),
        isNull,
      );
      expect(
        stale.visibleFor(
          const NarrativePolicyVm(enableSilentHistorian: true),
          autoExtractMemory: false,
        )?.needsBackfill,
        isTrue,
      );
      expect(
        stale.visibleFor(
          const NarrativePolicyVm(enableSilentHistorian: true),
          autoExtractMemory: true,
        )?.needsBackfill,
        isTrue,
      );
    });

    test('[H1 + L4] backfillChronicle 局部更新、防重、合并伴生 node_evolved，且迟到结果绝不覆盖正文编辑', () async {
      final gw = _Stage1TestGateway(
        chronicleStatusByPassage: const <String, String>{'p_4': 'failed'},
      );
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
      gw.starMapQueryCount = 0;
      gw.loadSessionCount = 0;

      // 1. 并发重复点击同一节点：只发 1 次 backfillChronicle，且伴生 node_evolved 不触发二次整局加载
      final gate = Completer<sdk.NodeMeta>();
      gw.backfillGate = gate;
      final f1 = stage.backfillChronicle('p_4');
      final f2 = stage.backfillChronicle('p_4');
      expect(stage.isBackfillingNode('p_4'), isTrue);
      expect(gw.backfillCalls.length, 1);

      // 模拟后端在返回前先广播了伴生 EventNodeEvolved
      gw.customEvents.add(
        const GatewayBackgroundEvent(
          kind: 'node_evolved',
          sessionId: 'sess_wugang_1',
          nodeId: 'p_4',
          evolution: EvolutionSummaryVm(
            worldChangesCount: 2,
            changeHighlights: <String>['归档 2 条世界事实变化'],
            chronicleStatus: 'done',
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(gw.loadSessionCount, 0);

      gate.complete(const sdk.NodeMeta(facts: 2, chronicleStatus: 'done'));
      gw.backfillGate = null;
      await Future.wait(<Future<void>>[f1, f2]);
      await Future<void>.delayed(Duration.zero);

      expect(stage.isBackfillingNode('p_4'), isFalse);
      final donePassage = stage.activeStage!.passages.firstWhere(
        (p) => p.id == 'p_4',
      );
      expect(donePassage.chronicleStatus, 'done');
      expect(donePassage.evolution?.worldChangesCount, 2);
      expect(gw.starMapQueryCount, 1);
      expect(gw.loadSessionCount, 1);

      // 尾随的伴生 node_evolved 同样被去重，不触发二次加载
      gw.customEvents.add(
        const GatewayBackgroundEvent(
          kind: 'node_evolved',
          sessionId: 'sess_wugang_1',
          nodeId: 'p_4',
          evolution: EvolutionSummaryVm(
            worldChangesCount: 2,
            chronicleStatus: 'done',
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(gw.loadSessionCount, 1);

      // 2. [H1] 补抽进行中用户编辑了正文（快照版本推进）：返回前后的伴生事件与迟到接口返回均绝不覆盖新正文与新状态
      final lateGate = Completer<sdk.NodeMeta>();
      gw.backfillGate = lateGate;
      final lateFuture = stage.backfillChronicle('p_4');
      await stage.editPassage('p_4', '这是用户在补抽期间亲手改写的新正文。');
      expect(
        stage.activeStage!.passages.firstWhere((p) => p.id == 'p_4').content,
        '这是用户在补抽期间亲手改写的新正文。',
      );

      // 2a. 编辑完成后、补抽返回前的伴生 node_evolved 不得覆盖新状态
      gw.customEvents.add(
        const GatewayBackgroundEvent(
          kind: 'node_evolved',
          sessionId: 'sess_wugang_1',
          nodeId: 'p_4',
          evolution: EvolutionSummaryVm(
            worldChangesCount: 7,
            chronicleStatus: 'done',
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        stage.activeStage!.passages
            .firstWhere((p) => p.id == 'p_4')
            .evolution
            ?.worldChangesCount,
        isNot(7),
      );

      // 2b. 补抽返回后与随后到达的伴生 node_evolved 同样不得覆盖新正文与新状态
      lateGate.complete(const sdk.NodeMeta(facts: 9, chronicleStatus: 'done'));
      gw.backfillGate = null;
      await lateFuture;
      gw.customEvents.add(
        const GatewayBackgroundEvent(
          kind: 'node_evolved',
          sessionId: 'sess_wugang_1',
          nodeId: 'p_4',
          evolution: EvolutionSummaryVm(
            worldChangesCount: 8,
            chronicleStatus: 'done',
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final afterLate = stage.activeStage!.passages.firstWhere(
        (p) => p.id == 'p_4',
      );
      expect(afterLate.content, '这是用户在补抽期间亲手改写的新正文。');
      expect(afterLate.evolution?.worldChangesCount, isNot(8));
      expect(afterLate.evolution?.worldChangesCount, isNot(9));

      // 3. 补抽进行中退出舞台：迟到返回被 sessionEpoch 拦截
      final exitGate = Completer<sdk.NodeMeta>();
      gw.backfillGate = exitGate;
      final exitFuture = stage.backfillChronicle('p_4');
      expect(stage.isBackfillingNode('p_4'), isTrue);
      stage.returnToStageLanding();
      expect(stage.isBackfillingNode('p_4'), isFalse);
      exitGate.complete(const sdk.NodeMeta(facts: 1, chronicleStatus: 'done'));
      await exitFuture;
      expect(stage.activeStage, isNull);
    });

    test('failBackfill 展示错误提示、解锁按钮并支持重试恢复', () async {
      final gw = _Stage1TestGateway(
        chronicleStatusByPassage: const <String, String>{'p_4': 'failed'},
      )..failBackfill = true;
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

      await stage.backfillChronicle('p_4');
      expect(stage.isBackfillingNode('p_4'), isFalse);
      expect(shell.statusToast, contains('史官模型连接超时'));
      expect(
        stage.activeStage!.passages
            .firstWhere((p) => p.id == 'p_4')
            .chronicleStatus,
        'failed',
      );

      // 重试成功恢复
      gw.failBackfill = false;
      await stage.backfillChronicle('p_4');
      expect(stage.isBackfillingNode('p_4'), isFalse);
      expect(
        stage.activeStage!.passages
            .firstWhere((p) => p.id == 'p_4')
            .chronicleStatus,
        'done',
      );
    });

    test('[H2] evolution_failed 绝不把已 done 段落误标为 failed（例如史官成功但事实体检失败）', () async {
      final gw = _Stage1TestGateway(
        chronicleStatusByPassage: const <String, String>{'p_4': 'done'},
      );
      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      addTearDown(() async {
        stage.dispose();
        shell.dispose();
        await gw.dispose();
      });
      stage.syncNarrativePolicy(
        const NarrativePolicyVm(
          enableSilentHistorian: true,
          enableDirector: true,
        ),
      );
      await stage.openSession('sess_wugang_1');
      expect(
        stage.activeStage!.passages
            .firstWhere((p) => p.id == 'p_4')
            .chronicleStatus,
        'done',
      );

      // 收到通用 evolution_failed（如事实体检模型超时），后端持久化仍为 done
      gw.customEvents.add(
        const GatewayBackgroundEvent(
          kind: 'evolution_failed',
          sessionId: 'sess_wugang_1',
          nodeId: 'p_4',
          errorMessage: '事实体检超时',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final p4 = stage.activeStage!.passages.firstWhere((p) => p.id == 'p_4');
      expect(p4.chronicleStatus, 'done');
      expect(p4.evolution?.needsBackfill ?? false, isFalse);
      expect(shell.statusToast, contains('事实体检超时'));
    });

    testWidgets('段落微标在真正纯正文零微标隐身，开启自动史官后 failed 展示极轻补抽入口并支持一键补抽', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 1. 真正纯正文（无工具/骰子/体检记录 + 关自动史官）：即使段落带 stale 也完全零微标
      final pureProseGw = _Stage1TestGateway(
        chronicleStatusByPassage: const <String, String>{'p_4': 'stale'},
        clearOtherEvolutionOnPassages: true,
        initialAutoExtractMemory: false,
      );
      addTearDown(pureProseGw.dispose);
      await tester.pumpWidget(
        VelaApp(
          key: const ValueKey('stage1_pure_prose'),
          gateway: pureProseGw,
          openLatestOnStart: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(EvolutionMicroGlyph), findsNothing);
      expect(find.byKey(const Key('vela_evolution_backfill_dot')), findsNothing);

      // 2. 开启自动史官 + 段落为 failed：展示微标，点击侧栏一键「补抽记忆」零弹框触发补抽
      final activeGw = _Stage1TestGateway(
        chronicleStatusByPassage: const <String, String>{'p_4': 'failed'},
        clearOtherEvolutionOnPassages: true,
        initialAutoExtractMemory: true,
      );
      addTearDown(activeGw.dispose);
      await tester.pumpWidget(
        VelaApp(
          key: const ValueKey('stage1_active_backfill'),
          gateway: activeGw,
          openLatestOnStart: true,
        ),
      );
      await tester.pumpAndSettle();
      final page = tester.widget<StagePage>(find.byType(StagePage));
      await page.settingsController.updatePolicy(
        const NarrativePolicyVm(enableSilentHistorian: true),
      );
      await tester.pumpAndSettle();

      final glyph = find.byKey(const Key('vela_evolution_glyph_p_4'));
      expect(glyph, findsOneWidget);
      await Scrollable.ensureVisible(tester.element(glyph), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(glyph);
      await tester.pumpAndSettle();

      // [L3] 稳定标题「记忆演化」+ 补抽卡片
      expect(find.textContaining('记忆演化'), findsOneWidget);
      expect(
        find.byKey(const Key('vela_chronicle_backfill_card_p_4')),
        findsOneWidget,
      );
      expect(find.text(VelaL10n.stage.chronicleFailed), findsAtLeastNWidgets(1));
      final btn = find.byKey(const Key('vela_backfill_chronicle_p_4'));
      expect(btn, findsOneWidget);

      await tester.tap(btn);
      await tester.pumpAndSettle();

      expect(activeGw.backfillCalls.length, 1);
      expect(activeGw.backfillCalls.single.nodeId, 'p_4');
      expect(activeGw.backfillCalls.single.force, isFalse);
      // 补抽完成后状态更新为 done，顶部卡片常驻并切换为「重新抽取」（force: true）
      expect(
        find.byKey(const Key('vela_chronicle_backfill_card_p_4')),
        findsOneWidget,
      );
      expect(find.text(VelaL10n.stage.chronicleDone), findsOneWidget);
      expect(find.text(VelaL10n.stage.reextractChronicle), findsOneWidget);
    });
  });
}
