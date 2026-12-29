import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/widgets/engines/memory_star_map.dart';

import 'test_helpers.dart';

List<StarMapNode> _sampleNodes() => const <StarMapNode>[
  StarMapNode(
    id: 'e-lin',
    label: '林雾',
    kind: StarMapNodeKind.entity,
    floor: 1,
    importance: 1.6,
  ),
  StarMapNode(
    id: 'ev-bell',
    label: '钟楼失火',
    kind: StarMapNodeKind.event,
    floor: 2,
  ),
  StarMapNode(
    id: 'lp-key',
    label: '黄铜钥匙去向',
    kind: StarMapNodeKind.loop,
    floor: 3,
    hasOpenLoop: true,
  ),
  StarMapNode(
    id: 'rf-secret',
    label: '隐藏的信件',
    kind: StarMapNodeKind.rift,
    floor: 4,
    isKnownToActor: false,
  ),
];

List<StarMapEdge> _sampleEdges() => const <StarMapEdge>[
  StarMapEdge(
    id: 'edge-1',
    sourceId: 'e-lin',
    targetId: 'ev-bell',
    label: '目击',
  ),
  StarMapEdge(
    id: 'edge-2',
    sourceId: 'ev-bell',
    targetId: 'lp-key',
    label: '引出',
  ),
  StarMapEdge(
    id: 'edge-3',
    sourceId: 'lp-key',
    targetId: 'rf-secret',
    label: '未知裂隙',
    isCognitiveRift: true,
  ),
];

void main() {
  group('星图黄金角初布点、分帧预算与三波星光涟漪', () {
    test('黄金角确定性初布点与 4ms 分帧力导收敛', () {
      final nodes = _sampleNodes();
      final posA = assignGoldenAnglePositions(nodes);
      final posB = assignGoldenAnglePositions(nodes);
      expect(posA, equals(posB));

      final sim = StarMapForceSimulation(nodes: nodes, edges: _sampleEdges());
      expect(sim.isDone, isFalse);

      var frames = 0;
      while (!sim.isDone && frames < 200) {
        final step = sim.runBudgetedFrame(budgetMs: kStarMapFrameBudgetMs);
        expect(step.ticksExecuted, greaterThan(0));
        frames += 1;
      }
      expect(sim.isDone, isTrue);
      expect(sim.exportCache().length, nodes.length);
    });

    test('三波 1800ms 星光召回涟漪按 Hop 0/1/2 准确传播', () {
      final plan = buildRecallRipplePlan(
        wave: const StarMapRecallWave(
          recallId: 'rec-1',
          seedNodeIds: <String>{'e-lin'},
          activeNodeIds: <String>{'e-lin', 'ev-bell', 'lp-key'},
          activeEdgeIds: <String>{'edge-1', 'edge-2'},
        ),
        visibleNodes: _sampleNodes(),
        visibleEdges: _sampleEdges(),
      );

      expect(plan.durationMs, 1800);
      expect(plan.nodeHops['e-lin'], 0);
      expect(plan.nodeHops['ev-bell'], 1);
      expect(plan.nodeHops['lp-key'], 2);

      // Hop 0 在 200ms 时主环与二次回声环均活跃
      final hop0 = sampleStarNodeRipple(200, 0);
      expect(hop0, isNotNull);
      expect(hop0!.primaryAlpha, greaterThan(0));
      expect(hop0.secondaryAlpha, greaterThan(0));

      // Hop 1 在 200ms 尚未开始，在 600ms 活跃
      expect(sampleStarNodeRipple(200, 1), isNull);
      expect(sampleStarNodeRipple(600, 1), isNotNull);

      // 超过 1800ms 后全部归零静默
      expect(sampleStarNodeRipple(1800, 2), isNull);
      expect(sampleStarEdgeRipple(1500, plan.edgePlans['edge-1']!), isNull);
    });
  });

  group('MemoryStarMap 交互、缓存、迷雾与时间切片滑块', () {
    testWidgets('分帧预热落入会话缓存，支持点选节点、缩放与重播星光涟漪', (tester) async {
      final cache = StarMapSessionCache();
      // 预置单节点在原点，确保居中映射后点击画布中心精准命中
      cache.save(
        'session-1',
        positions: const <String, StarMapCachedNode>{
          'e-lin': StarMapCachedNode(position: Offset.zero),
        },
      );

      String? selectedId;

      await tester.pumpWidget(
        wrapVelaTestApp(
          StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SizedBox(
                width: 640,
                height: 420,
                child: MemoryStarMap(
                  sessionId: 'session-1',
                  cache: cache,
                  nodes: <StarMapNode>[_sampleNodes().first],
                  edges: const <StarMapEdge>[],
                  selectedNodeId: selectedId,
                  actorFogEnabled: true,
                  recallWave: const StarMapRecallWave(
                    recallId: 'r-1',
                    seedNodeIds: <String>{'e-lin'},
                  ),
                  onSelectNode: (id) => setState(() => selectedId = id),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // 点击画布中心精准选中节点
      await tester.tap(find.byKey(const Key('vela_star_map_canvas')));
      await tester.pump();
      expect(selectedId, 'e-lin');

      // 点击缩放与重播召回波纹按钮
      await tester.tap(find.byKey(const Key('vela_star_map_zoom_out')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('vela_star_map_replay_ripple')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text(VelaL10n.memory.actorFogOn), findsOneWidget);
      expect(cache.size, 1);
    });

    testWidgets('MemoryTimeScrubber 真实节点语义统计、拖拽回溯、加载态隐藏假层数与回到最新交互正常', (
      tester,
    ) async {
      int? selectedFloor;

      await tester.pumpWidget(
        wrapVelaTestApp(
          StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: MemoryTimeScrubber(
                  minFloor: 1,
                  maxFloor: 12,
                  selectedFloor: selectedFloor,
                  storyClockLabel: '第 3 日 · 暮色',
                  entityCount: 4,
                  factCount: 18,
                  threadCount: 3,
                  activeEdgeCount: 24,
                  onFloorChanged: (f) => setState(() => selectedFloor = f),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('第 12 / 12 层'), findsOneWidget);
      expect(find.text('第 3 日 · 暮色'), findsOneWidget);
      expect(find.text('实体 4 · 事实 18 · 线索 3 · 关联 24'), findsOneWidget);
      expect(find.text(VelaL10n.memory.kindEntity), findsOneWidget);
      expect(find.text(VelaL10n.memory.kindFact), findsOneWidget);
      expect(find.text(VelaL10n.memory.kindLoop), findsOneWidget);
      expect(find.text(VelaL10n.memory.kindRift), findsOneWidget);
      expect(find.byKey(const Key('vela_scrubber_reset')), findsNothing);

      // 拖到历史楼层 -> 出现回溯徽标与回到最新按钮
      final slider = find.byKey(const Key('vela_scrubber_slider'));
      final sliderRect = tester.getRect(slider);
      await tester.tapAt(
        Offset(sliderRect.left + sliderRect.width * 0.25, sliderRect.center.dy),
      );
      await tester.pumpAndSettle();

      expect(selectedFloor, isNotNull);
      expect(selectedFloor, lessThan(12));
      expect(find.text(VelaL10n.memory.historyScrubbing), findsOneWidget);
      expect(find.byKey(const Key('vela_scrubber_reset')), findsOneWidget);

      // 点击回到最新 -> 重置为 null
      await tester.tap(find.byKey(const Key('vela_scrubber_reset')));
      await tester.pumpAndSettle();
      expect(selectedFloor, isNull);

      // 加载中绝不展示虚假的「第 1 / 1 层」
      await tester.pumpWidget(
        wrapVelaTestApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: MemoryTimeScrubber(
                minFloor: 1,
                maxFloor: 1,
                selectedFloor: null,
                isLoading: true,
                onFloorChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      expect(find.text(VelaL10n.memory.loadingStarMap), findsOneWidget);
      expect(find.text('第 1 / 1 层'), findsNothing);
    });

    testWidgets('回归：MemoryStarMap 切会话 A→B 绝不把 A 的布局与相机写入 B 的缓存', (
      tester,
    ) async {
      final cache = StarMapSessionCache();
      const nodeA = StarMapNode(
        id: 'node-a',
        label: '会话甲节点',
        kind: StarMapNodeKind.entity,
      );
      const nodeB = StarMapNode(
        id: 'node-b',
        label: '会话乙节点',
        kind: StarMapNodeKind.event,
      );

      // 预置会话 A 的专属位置与自定义相机
      const customCameraA = StarMapCamera(
        offset: Offset(123, 45),
        scale: 2.1,
      );
      cache.save(
        'session-a',
        positions: const <String, StarMapCachedNode>{
          'node-a': StarMapCachedNode(position: Offset(88, -66), pinned: true),
        },
        camera: customCameraA,
      );

      var sessionId = 'session-a';
      var nodes = const <StarMapNode>[nodeA];
      late void Function(VoidCallback) outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return wrapVelaTestApp(
              Scaffold(
                body: SizedBox(
                  width: 640,
                  height: 420,
                  child: MemoryStarMap(
                    sessionId: sessionId,
                    cache: cache,
                    nodes: nodes,
                    edges: const <StarMapEdge>[],
                  ),
                ),
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      // 切换至会话 B（此前 B 无任何缓存）
      outerSetState(() {
        sessionId = 'session-b';
        nodes = const <StarMapNode>[nodeB];
      });
      await tester.pumpAndSettle();

      final cachedA = cache.get('session-a');
      final cachedB = cache.get('session-b');

      // A 仍完整保存自身节点与相机
      expect(cachedA, isNotNull);
      expect(cachedA!.positions.containsKey('node-a'), isTrue);
      expect(cachedA.positions.containsKey('node-b'), isFalse);
      expect(cachedA.camera?.scale, closeTo(2.1, 1e-3));

      // B 绝未被 A 的节点或相机污染
      expect(cachedB, isNotNull);
      expect(cachedB!.positions.containsKey('node-b'), isTrue);
      expect(cachedB.positions.containsKey('node-a'), isFalse);
      expect(cachedB.camera?.scale, isNot(closeTo(2.1, 1e-3)));
    });

    testWidgets('回归：MemoryTimeScrubber 播放中直接卸载绝不在 dispose 内调用 setState', (
      tester,
    ) async {
      int? selectedFloor = 1;
      var mounted = true;
      late void Function(VoidCallback) outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return wrapVelaTestApp(
              Scaffold(
                body: mounted
                    ? MemoryTimeScrubber(
                        minFloor: 1,
                        maxFloor: 6,
                        selectedFloor: selectedFloor,
                        onFloorChanged: (f) => setState(() => selectedFloor = f),
                      )
                    : const SizedBox.shrink(),
              ),
            );
          },
        ),
      );

      // 启动自动播放计时器
      await tester.tap(find.byKey(const Key('vela_scrubber_play')));
      await tester.pump(const Duration(milliseconds: 100));

      // 播放中直接卸载组件：应静默取消 Timer，绝不触发 setState 异常
      outerSetState(() => mounted = false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
