import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/vela_controls.dart';
import '../../design/vela_surface.dart';

/// 星图黄金角（黄金分割螺旋，保证确定性初布点）。
const double kStarMapGoldenAngle = math.pi * (3 - 2.23606797749979);

/// 每帧分帧预热最大时间预算（ms），绝不阻塞 UI 线程。
const int kStarMapFrameBudgetMs = 4;
const int kStarMapMaxPrewarmTicks = 120;
const int kStarMapReducedMotionMaxTicks = 64;
const double kStarMapLodLabelThreshold = 0.55;
const int kStarMapMaxNodeLabels = 32;
const int kStarMapMaxEdgeLabels = 12;
const double kStarMapMinZoom = 0.18;
const double kStarMapMaxZoom = 3.2;

/// 记忆星图节点矿物语义类别。
enum StarMapNodeKind {
  /// 实体：黛青
  entity,

  /// 事件：赤赭
  event,

  /// 伏笔：琥珀
  loop,

  /// 认知裂隙：梅紫
  rift,
}

/// 全知角色透镜下的快捷信念纠偏态度。
enum StarMapBeliefAttitude { accepts, doubts, rejects }

/// 星图节点纯视图模型。
@immutable
class StarMapNode {
  const StarMapNode({
    required this.id,
    required this.label,
    required this.kind,
    this.semanticKind,
    this.kindLabel,
    this.sublabel,
    this.floor = 1,
    this.exactFloor,
    this.detailSummary,
    this.detailQuote,
    this.detailQuotes = const <String>[],
    this.detailMeta,
    this.modality,
    this.sceneTag,
    this.aliases = const <String>[],
    this.zone,
    this.knowledgeStatus,
    this.riftSummary,
    this.isSecret = false,
    this.isPersonLike = false,
    this.evidenceStale = false,
    this.hasOpenLoop = false,
    this.isKnownToActor = true,
    this.importance = 1.0,
  });

  final String id;
  final String label;
  final StarMapNodeKind kind;

  /// 后端原始节点语义类别：`entity | event | state | fact | thread`。
  final String? semanticKind;

  /// 具体语义类别标签（如「人物」「地点」「事件」「状态」「事实与状态」「认知裂隙」「线索」）。
  final String? kindLabel;
  final String? sublabel;

  /// 布局排序用的基础楼层；仅 `exactFloor != null` 表示具备后端真实提交层数。
  final int floor;
  final int? exactFloor;

  /// 节点详情摘要正文（实体描述 / 主体·谓词·值 / 线索状态与摘要）。
  final String? detailSummary;

  /// 原文首条引文（兼容单引文读取）。
  final String? detailQuote;

  /// 原文多条引文（来自后端 `Claim.evidences`）。
  final List<String> detailQuotes;

  /// 补充元信息（如线索触发条件/到期时间、事实确认态）。
  final String? detailMeta;

  /// 情态：`fact | claim | belief | plan`。
  final String? modality;

  /// 场景标签（来自 `Claim.sceneTag`）。
  final String? sceneTag;

  /// 实体别名列表（来自 `Entity.aliases`）。
  final List<String> aliases;

  /// 后端真实截断分区：`active | bridge | far`（无数据时为 null）。
  final String? zone;

  /// 角色视角认知状态：`known | believed | misbelieved | unaware | conflicted | unknown`。
  final String? knowledgeStatus;

  /// 全知视角下的认知裂隙对比摘要（严格视角恒为 null）。
  final String? riftSummary;

  /// 是否属于秘密可见性条目（普通秘密保留原事实/事件属性并带此标记，不再误归为裂隙）。
  final bool isSecret;

  /// 是否为人物类实体节点（供全知星图角色认知透镜直接派生候选，涵盖秘密人物）。
  final bool isPersonLike;

  /// 原文证据是否失配（正文已改动，引文待核对）。
  final bool evidenceStale;
  final bool hasOpenLoop;

  /// 当开启角色认知迷雾滤镜时，false 的节点将被柔暗降饱和。
  final bool isKnownToActor;
  final double importance;

  /// 是否可作为全知视角下的角色认知透镜候选。
  bool get isViewerLensCandidate {
    if (kind != StarMapNodeKind.entity) return false;
    if (isPersonLike) return true;
    final lbl = kindLabel?.trim();
    return lbl == '人物' || lbl == '角色' || lbl == '玩家';
  }

  /// 是否为可按单角色纠偏的事实/事件/状态节点（实体与线索不可纠偏）。
  bool get isRevisableClaim =>
      (kind == StarMapNodeKind.event || kind == StarMapNodeKind.rift) &&
      semanticKind != 'entity' &&
      semanticKind != 'thread';

  /// 合并后的有效引文列表（优先 `detailQuotes`，回退 `detailQuote`）。
  List<String> get effectiveQuotes {
    if (detailQuotes.isNotEmpty) {
      return detailQuotes
          .map((q) => q.trim())
          .where((q) => q.isNotEmpty)
          .toList(growable: false);
    }
    final single = detailQuote?.trim() ?? '';
    return single.isEmpty ? const <String>[] : <String>[single];
  }
}

/// 星图边纯视图模型。
@immutable
class StarMapEdge {
  const StarMapEdge({
    required this.id,
    required this.sourceId,
    required this.targetId,
    this.label,
    this.edgeKind,
    this.weight = 1.0,
    this.isInvalid = false,
    this.isCognitiveRift = false,
    this.isParticipation = false,
    this.validFromFloor = 1,
    this.invalidAtFloor,
  });

  final String id;
  final String sourceId;
  final String targetId;
  final String? label;

  /// 后端原始边类型：
  /// 因果边 `causes | enables | fulfills | contradicts | follows`；
  /// 心智边 `misbelieves | unaware_of | conceals`；
  /// 结构边 `state | participant | knows | involved | evidence`。
  final String? edgeKind;
  final double weight;
  final bool isInvalid;
  final bool isCognitiveRift;
  final bool isParticipation;
  final int validFromFloor;
  final int? invalidAtFloor;

  bool get isCausalRelation => const <String>{
    'causes',
    'enables',
    'fulfills',
    'contradicts',
    'follows',
  }.contains(edgeKind);

  bool get isStrongCausal => const <String>{
    'causes',
    'enables',
    'fulfills',
    'contradicts',
  }.contains(edgeKind);

  bool get isContradicts => edgeKind == 'contradicts';

  bool get isMentalRelation => const <String>{
    'misbelieves',
    'unaware_of',
    'conceals',
  }.contains(edgeKind);

  bool get isMisbelieves => edgeKind == 'misbelieves';
  bool get isUnawareOf => edgeKind == 'unaware_of';
  bool get isConceals => edgeKind == 'conceals';

  bool get isStructural => const <String>{
    'state',
    'participant',
    'knows',
    'involved',
    'evidence',
  }.contains(edgeKind);
}

/// 召回星光波纹输入模型（单次召回触发三波 1800ms 星光涟漪）。
@immutable
class StarMapRecallWave {
  const StarMapRecallWave({
    required this.recallId,
    this.seedNodeIds = const <String>{},
    this.activeNodeIds = const <String>{},
    this.activeEdgeIds = const <String>{},
  });

  final String recallId;
  final Set<String> seedNodeIds;
  final Set<String> activeNodeIds;
  final Set<String> activeEdgeIds;
}

/// 星图 2D 相机变换。
@immutable
class StarMapCamera {
  const StarMapCamera({required this.offset, required this.scale});

  final Offset offset;
  final double scale;

  Offset worldToScreen(Offset world) => world * scale + offset;

  Offset screenToWorld(Offset screen) => (screen - offset) / scale;
}

/// 节点布局缓存快照。
@immutable
class StarMapCachedNode {
  const StarMapCachedNode({required this.position, this.pinned = false});

  final Offset position;
  final bool pinned;
}

/// 按会话缓存收敛后的星图坐标与相机（有界 LRU）。
class StarMapSessionCache {
  StarMapSessionCache({this.maxSessions = 5});

  final int maxSessions;
  final LinkedHashMap<String, _SessionCacheEntry> _store =
      LinkedHashMap<String, _SessionCacheEntry>();

  int get size => _store.length;

  ({Map<String, StarMapCachedNode> positions, StarMapCamera? camera})? get(
    String sessionId,
  ) {
    final entry = _store.remove(sessionId);
    if (entry == null) return null;
    _store[sessionId] = entry;
    return (
      positions: Map<String, StarMapCachedNode>.from(entry.positions),
      camera: entry.camera,
    );
  }

  void save(
    String sessionId, {
    required Map<String, StarMapCachedNode> positions,
    StarMapCamera? camera,
  }) {
    if (positions.isEmpty) return;
    _store.remove(sessionId);
    _store[sessionId] = _SessionCacheEntry(
      positions: Map<String, StarMapCachedNode>.from(positions),
      camera: camera,
    );
    while (_store.length > maxSessions) {
      _store.remove(_store.keys.first);
    }
  }

  void clear() => _store.clear();
}

class _SessionCacheEntry {
  const _SessionCacheEntry({required this.positions, required this.camera});

  final Map<String, StarMapCachedNode> positions;
  final StarMapCamera? camera;
}

/// 黄金角确定性初布点：实体居内盘螺旋，事件/伏笔/裂隙居外环。
Map<String, Offset> assignGoldenAnglePositions(
  List<StarMapNode> nodes, {
  Map<String, StarMapCachedNode> cached = const <String, StarMapCachedNode>{},
}) {
  final result = <String, Offset>{};
  final uncachedEntities = <StarMapNode>[];
  final uncachedOthers = <StarMapNode>[];

  for (final node in nodes) {
    final hit = cached[node.id];
    if (hit != null && hit.position.dx.isFinite && hit.position.dy.isFinite) {
      result[node.id] = hit.position;
    } else if (node.kind == StarMapNodeKind.entity) {
      uncachedEntities.add(node);
    } else {
      uncachedOthers.add(node);
    }
  }

  uncachedEntities.sort(
    (a, b) => a.floor != b.floor ? a.floor.compareTo(b.floor) : a.id.compareTo(b.id),
  );
  uncachedOthers.sort(
    (a, b) => a.floor != b.floor ? a.floor.compareTo(b.floor) : a.id.compareTo(b.id),
  );

  for (var i = 0; i < uncachedEntities.length; i++) {
    final r = 78.0 + math.sqrt(i + 1) * 54.0;
    final angle = i * kStarMapGoldenAngle;
    result[uncachedEntities[i].id] = Offset(
      math.cos(angle) * r,
      math.sin(angle) * r,
    );
  }

  final outerBase = math.max(
    210.0,
    110.0 + math.sqrt(uncachedEntities.length + 1) * 54.0,
  );
  for (var i = 0; i < uncachedOthers.length; i++) {
    final node = uncachedOthers[i];
    final r = outerBase + math.sqrt(i + 1) * 52.0;
    final angle = i * kStarMapGoldenAngle + node.floor * 0.13;
    result[node.id] = Offset(math.cos(angle) * r, math.sin(angle) * r);
  }

  return result;
}

/// 纯 Dart 分帧力导布局引擎（斥力 + 弹簧 + 向心力 + 碰撞分离）。
class StarMapForceSimulation {
  StarMapForceSimulation({
    required this.nodes,
    required this.edges,
    Map<String, StarMapCachedNode> cached = const <String, StarMapCachedNode>{},
    bool reducedMotion = false,
  }) : maxTicks = reducedMotion
           ? kStarMapReducedMotionMaxTicks
           : kStarMapMaxPrewarmTicks,
       alphaDecay = reducedMotion ? 0.075 : 0.055 {
    final initial = assignGoldenAnglePositions(nodes, cached: cached);
    for (final node in nodes) {
      final pos = initial[node.id] ?? Offset.zero;
      final hit = cached[node.id];
      _bodies.add(
        _SimBody(
          node: node,
          x: pos.dx,
          y: pos.dy,
          pinned: hit?.pinned ?? false,
          radius: nodeRadius(node),
        ),
      );
      _byId[node.id] = _bodies.last;
    }

    for (final edge in edges) {
      final s = _byId[edge.sourceId];
      final t = _byId[edge.targetId];
      if (s != null && t != null && s != t) {
        s.degree += 1;
        t.degree += 1;
        _links.add(_SimLink(edge: edge, source: s, target: t));
      }
    }

    // 若全部节点都来自缓存，仅做极轻量收尾无需重算
    final uncachedCount = nodes.where((n) => !cached.containsKey(n.id)).length;
    if (uncachedCount == 0 && nodes.isNotEmpty) {
      alpha = alphaMin;
      completedTicks = maxTicks;
    } else if (uncachedCount < nodes.length) {
      alpha = 0.42;
    }
  }

  final List<StarMapNode> nodes;
  final List<StarMapEdge> edges;
  final int maxTicks;
  final double alphaDecay;
  final double alphaMin = 0.025;

  double alpha = 1.0;
  int completedTicks = 0;

  final List<_SimBody> _bodies = <_SimBody>[];
  final Map<String, _SimBody> _byId = <String, _SimBody>{};
  final List<_SimLink> _links = <_SimLink>[];

  bool get isDone => completedTicks >= maxTicks || alpha <= alphaMin;

  static double nodeRadius(StarMapNode node) {
    final impDelta = (node.importance.clamp(0.55, 2.0) - 1.0);
    return switch (node.kind) {
      StarMapNodeKind.entity => 15.0 + impDelta * 4.5,
      StarMapNodeKind.event => 13.0 + impDelta * 4.2,
      StarMapNodeKind.loop => 13.5 + impDelta * 3.8,
      StarMapNodeKind.rift => 13.0 + impDelta * 3.8,
    };
  }

  Offset? positionOf(String id) {
    final b = _byId[id];
    return b == null ? null : Offset(b.x, b.y);
  }

  void setPinnedPosition(String id, Offset position) {
    final b = _byId[id];
    if (b == null) return;
    b
      ..x = position.dx
      ..y = position.dy
      ..vx = 0
      ..vy = 0
      ..pinned = true;
  }

  Map<String, StarMapCachedNode> exportCache() => <String, StarMapCachedNode>{
    for (final b in _bodies)
      b.node.id: StarMapCachedNode(
        position: Offset(b.x, b.y),
        pinned: b.pinned,
      ),
  };

  /// 单次物理步进。
  void tickOnce() {
    if (_bodies.isEmpty) {
      completedTicks = maxTicks;
      alpha = alphaMin;
      return;
    }

    final n = _bodies.length;
    final chargeBase = -(440.0 + math.min(n, 240) * 1.2);
    final maxDistSq = math.pow(math.min(920.0, math.max(540.0, math.sqrt(n) * 90)), 2).toDouble();
    final gravity = math.max(0.015, 0.036 / math.sqrt(math.max(1, n / 20)));

    // 1. 节点间斥力 + 碰撞分离
    for (var i = 0; i < n; i++) {
      final a = _bodies[i];
      for (var j = i + 1; j < n; j++) {
        final b = _bodies[j];
        var dx = b.x - a.x;
        var dy = b.y - a.y;
        var distSq = dx * dx + dy * dy;
        if (distSq < 1.0) {
          final angle = (i + j + 1) * kStarMapGoldenAngle;
          dx = math.cos(angle) * 2.0;
          dy = math.sin(angle) * 2.0;
          distSq = 4.0;
        }
        if (distSq < maxDistSq) {
          final force = (chargeBase * alpha) / distSq;
          final fx = dx * force;
          final fy = dy * force;
          if (!a.pinned) {
            a.vx += fx;
            a.vy += fy;
          }
          if (!b.pinned) {
            b.vx -= fx;
            b.vy -= fy;
          }
        }

        // 碰撞防重叠
        final minDist = a.radius + b.radius + 32.0;
        if (distSq < minDist * minDist) {
          final dist = math.sqrt(distSq);
          final push = (minDist - dist) / dist * 0.45;
          final px = dx * push;
          final py = dy * push;
          if (!a.pinned) {
            a.x -= px;
            a.y -= py;
          }
          if (!b.pinned) {
            b.x += px;
            b.y += py;
          }
        }
      }
    }

    // 2. 弹簧引力
    for (final link in _links) {
      final s = link.source;
      final t = link.target;
      final dx = t.x - s.x;
      final dy = t.y - s.y;
      final dist = math.max(1.0, math.sqrt(dx * dx + dy * dy));
      final maxDeg = math.max(s.degree, t.degree);
      final targetLen = link.edge.isParticipation
          ? 138.0 + math.min(72.0, math.sqrt(math.max(0, maxDeg - 3)) * 16)
          : link.edge.isCausalRelation
          ? 148.0 + (link.edge.isCognitiveRift ? 18.0 : 0.0)
          : 158.0 + (link.edge.isCognitiveRift ? 24.0 : 0.0);
      final weightMul = link.edge.weight.isFinite
          ? link.edge.weight.clamp(0.5, 1.8)
          : 1.0;
      final strength =
          (link.edge.isInvalid ? 0.16 : (link.edge.isCausalRelation ? 0.38 : 0.34)) *
          (0.75 + 0.25 * weightMul) /
          math.sqrt(math.max(1, math.min(s.degree, t.degree)));
      final k = ((dist - targetLen) / dist) * alpha * strength;
      final fx = dx * k;
      final fy = dy * k;
      if (!s.pinned) {
        s.vx += fx;
        s.vy += fy;
      }
      if (!t.pinned) {
        t.vx -= fx;
        t.vy -= fy;
      }
    }

    // 3. 向心力与阻尼积分
    const velocityDecay = 0.62;
    for (final b in _bodies) {
      if (b.pinned) {
        b.vx = 0;
        b.vy = 0;
        continue;
      }
      b.vx += -b.x * gravity * alpha;
      b.vy += -b.y * gravity * 1.15 * alpha;
      b.vx *= velocityDecay;
      b.vy *= velocityDecay;
      b.x += b.vx;
      b.y += b.vy;
    }

    alpha += (0.0 - alpha) * alphaDecay;
    completedTicks += 1;
  }

  /// 在严格每帧时间预算（默认 4ms）内推进力导布局。
  ({int ticksExecuted, int totalTicks, bool done, int elapsedMicros})
  runBudgetedFrame({int budgetMs = kStarMapFrameBudgetMs}) {
    final watch = Stopwatch()..start();
    final budgetMicros = budgetMs * 1000;
    var executed = 0;

    while (!isDone) {
      if (executed > 0 && watch.elapsedMicroseconds >= budgetMicros) {
        break;
      }
      tickOnce();
      executed += 1;
      if (watch.elapsedMicroseconds >= budgetMicros) {
        break;
      }
    }

    watch.stop();
    return (
      ticksExecuted: executed,
      totalTicks: completedTicks,
      done: isDone,
      elapsedMicros: watch.elapsedMicroseconds,
    );
  }
}

class _SimBody {
  _SimBody({
    required this.node,
    required this.x,
    required this.y,
    required this.pinned,
    required this.radius,
  });

  final StarMapNode node;
  double x;
  double y;
  double vx = 0;
  double vy = 0;
  bool pinned;
  final double radius;
  int degree = 0;
}

class _SimLink {
  _SimLink({required this.edge, required this.source, required this.target});

  final StarMapEdge edge;
  final _SimBody source;
  final _SimBody target;
}

/// 三波 1800ms 星光召回涟漪时间窗口。
@immutable
class StarMapEdgeRipplePlan {
  const StarMapEdgeRipplePlan({
    required this.edgeId,
    required this.reversed,
    required this.startMs,
    required this.endMs,
  });

  final String edgeId;
  final bool reversed;
  final double startMs;
  final double endMs;
}

/// BFS 构建三波星光召回涟漪计划（Hop 0 -> Hop 1 -> Hop 2）。
@immutable
class StarMapRecallRipplePlan {
  const StarMapRecallRipplePlan({
    required this.nodeHops,
    required this.edgePlans,
    required this.durationMs,
  });

  final Map<String, int> nodeHops;
  final Map<String, StarMapEdgeRipplePlan> edgePlans;
  final double durationMs;

  bool get isEmpty => nodeHops.isEmpty;
}

StarMapRecallRipplePlan buildRecallRipplePlan({
  required StarMapRecallWave? wave,
  required List<StarMapNode> visibleNodes,
  required List<StarMapEdge> visibleEdges,
}) {
  if (wave == null || visibleNodes.isEmpty) {
    return const StarMapRecallRipplePlan(
      nodeHops: <String, int>{},
      edgePlans: <String, StarMapEdgeRipplePlan>{},
      durationMs: 0,
    );
  }

  final visibleIds = <String>{for (final n in visibleNodes) n.id};
  final recallNodes = <String>{};
  final wave0 = <String>[];

  for (final n in visibleNodes) {
    if (wave.seedNodeIds.contains(n.id)) {
      wave0.add(n.id);
      recallNodes.add(n.id);
    }
    if (wave.activeNodeIds.contains(n.id)) {
      recallNodes.add(n.id);
    }
  }
  if (wave0.isEmpty) {
    wave0.addAll(recallNodes);
  }
  if (wave0.isEmpty) {
    return const StarMapRecallRipplePlan(
      nodeHops: <String, int>{},
      edgePlans: <String, StarMapEdgeRipplePlan>{},
      durationMs: 0,
    );
  }

  final adj = <String, List<String>>{};
  final qualifyingEdges = <StarMapEdge>[];
  for (final edge in visibleEdges) {
    if (edge.isInvalid) continue;
    if (!visibleIds.contains(edge.sourceId) ||
        !visibleIds.contains(edge.targetId)) {
      continue;
    }
    final active =
        wave.activeEdgeIds.contains(edge.id) ||
        (recallNodes.contains(edge.sourceId) &&
            recallNodes.contains(edge.targetId));
    if (!active) continue;
    qualifyingEdges.add(edge);
    adj.putIfAbsent(edge.sourceId, () => <String>[]).add(edge.targetId);
    adj.putIfAbsent(edge.targetId, () => <String>[]).add(edge.sourceId);
  }

  final nodeHops = <String, int>{};
  final queue = Queue<String>();
  for (final id in wave0) {
    if (!nodeHops.containsKey(id)) {
      nodeHops[id] = 0;
      queue.add(id);
    }
  }

  while (queue.isNotEmpty) {
    final cur = queue.removeFirst();
    final hop = nodeHops[cur]!;
    final nextHop = hop == 0 ? 1 : 2;
    for (final nb in adj[cur] ?? const <String>[]) {
      if (!nodeHops.containsKey(nb)) {
        nodeHops[nb] = nextHop;
        queue.add(nb);
      }
    }
  }

  for (final id in recallNodes) {
    nodeHops.putIfAbsent(id, () => 2);
  }

  final edgePlans = <String, StarMapEdgeRipplePlan>{};
  for (final edge in qualifyingEdges) {
    final hopS = nodeHops[edge.sourceId] ?? 2;
    final hopT = nodeHops[edge.targetId] ?? 2;
    final reversed = hopT < hopS;
    final srcHop = math.min(hopS, hopT);
    edgePlans[edge.id] = StarMapEdgeRipplePlan(
      edgeId: edge.id,
      reversed: reversed,
      startMs: srcHop == 0 ? 120 : 480,
      endMs: srcHop == 0 ? 680 : 1100,
    );
  }

  return StarMapRecallRipplePlan(
    nodeHops: nodeHops,
    edgePlans: edgePlans,
    durationMs: VelaMotion.recallRippleMs.toDouble(),
  );
}

/// 采样节点在 `elapsedMs` 处的三波星光涟漪半径与透明度。
({
  double primaryRadiusDelta,
  double primaryAlpha,
  double secondaryRadiusDelta,
  double secondaryAlpha,
  double glowIntensity,
})?
sampleStarNodeRipple(double elapsedMs, int hop) {
  final (startMs, endMs) = switch (hop) {
    0 => (0.0, 950.0),
    1 => (380.0, 1350.0),
    _ => (720.0, 1800.0),
  };
  if (elapsedMs < startMs || elapsedMs >= endMs || elapsedMs >= 1800.0) {
    return null;
  }

  final raw = (elapsedMs - startMs) / (endMs - startMs);
  final eased = Curves.easeOutCubic.transform(raw.clamp(0.0, 1.0));
  final primaryDelta = eased * (hop == 0 ? 48.0 : 30.0);
  final peak = hop == 0 ? 0.88 : (hop == 1 ? 0.72 : 0.60);
  final attack = math.min(1.0, raw / 0.12);
  final decay = math.pow(1.0 - raw, 1.45).toDouble();
  final primaryAlpha = peak * (0.25 + 0.75 * attack) * decay;

  var secondaryDelta = 0.0;
  var secondaryAlpha = 0.0;
  if (hop == 0 && elapsedMs >= 140.0 && elapsedMs < endMs) {
    final echoRaw = (elapsedMs - 140.0) / (endMs - 140.0);
    final echoEased = Curves.easeOutCubic.transform(echoRaw.clamp(0.0, 1.0));
    secondaryDelta = echoEased * 32.0;
    secondaryAlpha =
        0.54 *
        (0.2 + 0.8 * math.min(1.0, echoRaw / 0.14)) *
        math.pow(1.0 - echoRaw, 1.5).toDouble();
  }

  final glow =
      (hop == 0 ? 1.0 : 0.75) *
      (0.35 + 0.65 * math.min(1.0, raw / 0.15)) *
      math.pow(1.0 - raw, 1.8).toDouble();

  return (
    primaryRadiusDelta: primaryDelta,
    primaryAlpha: primaryAlpha,
    secondaryRadiusDelta: secondaryDelta,
    secondaryAlpha: secondaryAlpha,
    glowIntensity: glow,
  );
}

/// 采样星图边在 `elapsedMs` 处的星光彗星拖尾。
({double tTail, double tHead, double alpha})? sampleStarEdgeRipple(
  double elapsedMs,
  StarMapEdgeRipplePlan plan,
) {
  if (elapsedMs < plan.startMs || elapsedMs >= plan.endMs) return null;
  final raw = (elapsedMs - plan.startMs) / (plan.endMs - plan.startMs);
  final tHead = Curves.easeOutCubic.transform(raw.clamp(0.0, 1.0));
  final trail = 0.28 * (1.0 - raw * 0.45);
  final tTail = math.max(0.0, tHead - trail);
  final alpha = math.pow(math.sin(raw * math.pi), 0.75).toDouble();
  return (tTail: tTail, tHead: tHead, alpha: alpha);
}

/// ChronoWeave 2D 分帧力导记忆星图组件。
class MemoryStarMap extends StatefulWidget {
  const MemoryStarMap({
    super.key,
    required this.nodes,
    required this.edges,
    this.sessionId = 'default',
    this.cache,
    this.selectedNodeId,
    this.onSelectNode,
    this.recallWave,
    this.actorFogEnabled = false,
    this.viewerEntityId,
    this.isRevisingBelief = false,
    this.beliefActionsDisabled = false,
    this.isHistorySlice = false,
    this.onBackToLatestFloor,
    this.onReviseEntityBelief,
    this.onForgetClaimForEntity,
    this.showToolbar = true,
    this.isLoading = false,
    this.errorMessage,
    this.onRetry,
  });

  final List<StarMapNode> nodes;
  final List<StarMapEdge> edges;
  final String sessionId;
  final StarMapSessionCache? cache;
  final String? selectedNodeId;
  final ValueChanged<String?>? onSelectNode;
  final StarMapRecallWave? recallWave;
  final bool actorFogEnabled;
  final String? viewerEntityId;
  final bool isRevisingBelief;
  final bool beliefActionsDisabled;
  final bool isHistorySlice;
  final VoidCallback? onBackToLatestFloor;
  final void Function(
    String entityId,
    String claimId,
    StarMapBeliefAttitude attitude,
  )?
  onReviseEntityBelief;
  final void Function(String entityId, String claimId)? onForgetClaimForEntity;
  final bool showToolbar;
  final bool isLoading;
  final String? errorMessage;
  final VoidCallback? onRetry;

  @override
  State<MemoryStarMap> createState() => _MemoryStarMapState();
}

class _MemoryStarMapState extends State<MemoryStarMap>
    with SingleTickerProviderStateMixin {
  static final StarMapSessionCache _sharedCache = StarMapSessionCache();

  late StarMapForceSimulation _sim;
  late final AnimationController _rippleController;
  StarMapRecallRipplePlan _ripplePlan = const StarMapRecallRipplePlan(
    nodeHops: <String, int>{},
    edgePlans: <String, StarMapEdgeRipplePlan>{},
    durationMs: 0,
  );

  StarMapCamera _camera = const StarMapCamera(offset: Offset.zero, scale: 1.0);
  Size _viewportSize = Size.zero;
  bool _initialized = false;
  bool _hasCentered = false;
  bool _prewarmScheduled = false;
  bool _isPrewarming = false;
  int _simRevision = 0;
  String? _lastPlayedRecallId;

  String? _draggingNodeId;
  DateTime? _lastEmptyTapAt;
  double _gestureStartScale = 1.0;
  Offset _gestureStartFocal = Offset.zero;
  Offset _gestureStartOffset = Offset.zero;

  final Map<String, TextPainter> _labelPainterCache = <String, TextPainter>{};

  StarMapSessionCache get _effectiveCache => widget.cache ?? _sharedCache;

  @override
  void initState() {
    super.initState();
    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: VelaMotion.recallRippleMs),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _initSimulation(reducedMotion: velaReduceMotion(context));
      _syncRecallWave(autoPlay: true);
    } else if (_isPrewarming && !_prewarmScheduled) {
      _schedulePrewarmFrame();
    }
  }

  @override
  void didUpdateWidget(MemoryStarMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sessionChanged =
        oldWidget.sessionId != widget.sessionId ||
        oldWidget.cache != widget.cache;
    final topologyChanged =
        sessionChanged ||
        oldWidget.nodes.length != widget.nodes.length ||
        oldWidget.edges.length != widget.edges.length ||
        !_sameNodeIds(oldWidget.nodes, widget.nodes);

    if (topologyChanged) {
      _saveSessionCache(
        sessionId: oldWidget.sessionId,
        sessionCache: oldWidget.cache ?? _sharedCache,
        nodes: oldWidget.nodes,
      );
      _draggingNodeId = null;
      _hasCentered = false;
      if (sessionChanged) {
        _lastPlayedRecallId = null;
      }
      _initSimulation(reducedMotion: velaReduceMotion(context));
      _simRevision += 1;
    }

    if (oldWidget.recallWave?.recallId != widget.recallWave?.recallId ||
        topologyChanged) {
      _syncRecallWave(autoPlay: true);
    }
  }

  @override
  void dispose() {
    _saveSessionCache();
    _rippleController.dispose();
    for (final tp in _labelPainterCache.values) {
      tp.dispose();
    }
    _labelPainterCache.clear();
    super.dispose();
  }

  bool _sameNodeIds(List<StarMapNode> a, List<StarMapNode> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  void _saveSessionCache({
    String? sessionId,
    StarMapSessionCache? sessionCache,
    List<StarMapNode>? nodes,
  }) {
    final effectiveNodes = nodes ?? widget.nodes;
    if (effectiveNodes.isEmpty || !_initialized) return;
    final targetCache = sessionCache ?? _effectiveCache;
    final targetSessionId = sessionId ?? widget.sessionId;
    targetCache.save(
      targetSessionId,
      positions: _sim.exportCache(),
      camera: _hasCentered ? _camera : null,
    );
  }

  void _initSimulation({required bool reducedMotion}) {
    final restored = _effectiveCache.get(widget.sessionId);
    _sim = StarMapForceSimulation(
      nodes: widget.nodes,
      edges: widget.edges,
      cached: restored?.positions ?? const <String, StarMapCachedNode>{},
      reducedMotion: reducedMotion,
    );
    _isPrewarming = !_sim.isDone;
    if (restored?.camera != null) {
      _camera = restored!.camera!;
      _hasCentered = true;
    } else {
      _camera = const StarMapCamera(offset: Offset.zero, scale: 1.0);
      _hasCentered = false;
      if (_viewportSize.width > 0 && _viewportSize.height > 0) {
        _fitCameraToBounds();
        if (_isPrewarming) {
          _hasCentered = false;
        }
      }
    }
    if (_isPrewarming) {
      _schedulePrewarmFrame();
    }
  }

  void _schedulePrewarmFrame() {
    if (_prewarmScheduled || _sim.isDone) return;
    _prewarmScheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _prewarmScheduled = false;
      if (!mounted) return;
      final step = _sim.runBudgetedFrame(budgetMs: kStarMapFrameBudgetMs);
      _simRevision += 1;
      if (step.done) {
        _isPrewarming = false;
        if (!_hasCentered && _viewportSize.width > 0 && _viewportSize.height > 0) {
          _fitCameraToBounds();
        }
        _saveSessionCache();
        setState(() {});
      } else {
        setState(() {});
        _schedulePrewarmFrame();
      }
    });
  }

  void _syncRecallWave({required bool autoPlay}) {
    _ripplePlan = buildRecallRipplePlan(
      wave: widget.recallWave,
      visibleNodes: widget.nodes,
      visibleEdges: widget.edges,
    );

    final recallId = widget.recallWave?.recallId;
    if (_ripplePlan.isEmpty || recallId == null) {
      _rippleController.stop();
      _rippleController.value = 0;
      return;
    }

    if (autoPlay && recallId != _lastPlayedRecallId) {
      _lastPlayedRecallId = recallId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _playRipple();
      });
    }
  }

  void _playRipple() {
    if (_ripplePlan.isEmpty) return;
    if (velaReduceMotion(context)) {
      _rippleController.stop();
      _rippleController.value = 0;
      setState(() {});
      return;
    }
    _rippleController.forward(from: 0);
  }

  void _fitCameraToBounds() {
    if (_viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    if (widget.nodes.isEmpty) {
      _camera = StarMapCamera(
        offset: Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5),
        scale: 1.0,
      );
      _hasCentered = true;
      return;
    }

    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    for (final node in widget.nodes) {
      final pos = _sim.positionOf(node.id);
      if (pos == null) continue;
      if (pos.dx < minX) minX = pos.dx;
      if (pos.dx > maxX) maxX = pos.dx;
      if (pos.dy < minY) minY = pos.dy;
      if (pos.dy > maxY) maxY = pos.dy;
    }

    if (!minX.isFinite) return;
    const pad = 76.0;
    final bw = math.max(160.0, maxX - minX + pad * 2);
    final bh = math.max(160.0, maxY - minY + pad * 2);
    final rawScale = math.min(
      _viewportSize.width / bw,
      _viewportSize.height / bh,
    );
    final scale = rawScale.clamp(0.45, 1.35);
    final cx = (minX + maxX) * 0.5;
    final cy = (minY + maxY) * 0.5;
    _camera = StarMapCamera(
      offset: Offset(
        _viewportSize.width * 0.5 - cx * scale,
        _viewportSize.height * 0.5 - cy * scale,
      ),
      scale: scale,
    );
    _hasCentered = true;
  }

  String? _hitTestNode(Offset screenPos) {
    final worldPos = _camera.screenToWorld(screenPos);
    String? bestId;
    var bestDist = double.infinity;
    for (final node in widget.nodes) {
      if (widget.actorFogEnabled && !node.isKnownToActor) continue;
      final pos = _sim.positionOf(node.id);
      if (pos == null) continue;
      final hitRadius =
          StarMapForceSimulation.nodeRadius(node) + 10.0 / _camera.scale;
      final dist = (worldPos - pos).distance;
      if (dist <= hitRadius && dist < bestDist) {
        bestDist = dist;
        bestId = node.id;
      }
    }
    return bestId;
  }

  bool _hitTestFoggedNode(Offset screenPos) {
    if (!widget.actorFogEnabled) return false;
    final worldPos = _camera.screenToWorld(screenPos);
    for (final node in widget.nodes) {
      if (node.isKnownToActor) continue;
      final pos = _sim.positionOf(node.id);
      if (pos == null) continue;
      final hitRadius =
          StarMapForceSimulation.nodeRadius(node) + 10.0 / _camera.scale;
      if ((worldPos - pos).distance <= hitRadius) {
        return true;
      }
    }
    return false;
  }

  void _zoomAt(Offset focalPoint, double factor) {
    final nextScale = (_camera.scale * factor).clamp(
      kStarMapMinZoom,
      kStarMapMaxZoom,
    );
    if ((nextScale - _camera.scale).abs() < 1e-4) return;
    final worldBefore = _camera.screenToWorld(focalPoint);
    setState(() {
      _camera = StarMapCamera(
        offset: focalPoint - worldBefore * nextScale,
        scale: nextScale,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final reducedMotion = velaReduceMotion(context);

    if (widget.nodes.isEmpty) {
      if (widget.isLoading) {
        return DecoratedBox(
          key: const Key('vela_star_map_loading'),
          decoration: BoxDecoration(
            color: theme.canvas,
            borderRadius: VelaRadius.mdAll,
            border: Border.all(color: theme.border),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: theme.teaGold,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  VelaL10n.memory.loadingStarMap,
                  style: VelaTypography.ui(fontSize: 13, color: theme.inkSoft),
                ),
              ],
            ),
          ),
        );
      }
      if (widget.errorMessage != null &&
          widget.errorMessage!.trim().isNotEmpty) {
        return DecoratedBox(
          key: const Key('vela_star_map_error'),
          decoration: BoxDecoration(
            color: theme.canvas,
            borderRadius: VelaRadius.mdAll,
            border: Border.all(color: theme.border),
          ),
          child: VelaEmptyState(
            icon: Icons.error_outline_rounded,
            title: VelaL10n.memory.starMapLoadFailed,
            description: widget.errorMessage!.trim(),
            action: widget.onRetry == null
                ? null
                : VelaPillButton(
                    key: const Key('vela_star_map_retry_btn'),
                    label: VelaL10n.common.retry,
                    icon: Icons.refresh_rounded,
                    variant: VelaButtonVariant.gold,
                    size: VelaButtonSize.sm,
                    onPressed: widget.onRetry,
                  ),
          ),
        );
      }
      return DecoratedBox(
        decoration: BoxDecoration(
          color: theme.canvas,
          borderRadius: VelaRadius.mdAll,
          border: Border.all(color: theme.border),
        ),
        child: VelaEmptyState(
          icon: Icons.hub_outlined,
          title: VelaL10n.memory.emptyStarMap,
        ),
      );
    }

    final nodeById = <String, StarMapNode>{for (final n in widget.nodes) n.id: n};
    final selectedNode = widget.selectedNodeId == null
        ? null
        : nodeById[widget.selectedNodeId!];
    final visibleSelectedNode =
        selectedNode != null &&
            (!widget.actorFogEnabled || selectedNode.isKnownToActor)
        ? selectedNode
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(
          constraints.maxWidth.isFinite ? constraints.maxWidth : 640,
          constraints.maxHeight.isFinite ? constraints.maxHeight : 420,
        );
        if (size != _viewportSize) {
          _viewportSize = size;
          if (!_hasCentered) {
            _fitCameraToBounds();
          }
        }

        return ClipRRect(
          borderRadius: VelaRadius.mdAll,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.canvas,
              borderRadius: VelaRadius.mdAll,
              border: Border.all(color: theme.border),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Listener(
                  onPointerSignal: (signal) {
                    if (signal is PointerScrollEvent) {
                      final factor = signal.scrollDelta.dy < 0 ? 1.12 : 0.89;
                      _zoomAt(signal.localPosition, factor);
                    }
                  },
                  child: GestureDetector(
                    key: const Key('vela_star_map_canvas'),
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) {
                      final hit = _hitTestNode(details.localPosition);
                      if (hit == null) {
                        if (_hitTestFoggedNode(details.localPosition)) {
                          return;
                        }
                        final now = DateTime.now();
                        if (_lastEmptyTapAt != null &&
                            now.difference(_lastEmptyTapAt!).inMilliseconds <
                                320) {
                          _lastEmptyTapAt = null;
                          setState(_fitCameraToBounds);
                        } else {
                          _lastEmptyTapAt = now;
                        }
                      } else {
                        _lastEmptyTapAt = null;
                      }
                      widget.onSelectNode?.call(hit);
                    },
                    onScaleStart: (details) {
                      final hit = details.pointerCount == 1
                          ? _hitTestNode(details.localFocalPoint)
                          : null;
                      _draggingNodeId = hit;
                      _gestureStartScale = _camera.scale;
                      _gestureStartFocal = details.localFocalPoint;
                      _gestureStartOffset = _camera.offset;
                    },
                    onScaleUpdate: (details) {
                      if (_draggingNodeId != null &&
                          details.pointerCount == 1) {
                        final world = _camera.screenToWorld(
                          details.localFocalPoint,
                        );
                        setState(() {
                          _sim.setPinnedPosition(_draggingNodeId!, world);
                          _simRevision += 1;
                        });
                        return;
                      }
                      final nextScale = (_gestureStartScale * details.scale)
                          .clamp(kStarMapMinZoom, kStarMapMaxZoom);
                      final worldAnchor =
                          (_gestureStartFocal - _gestureStartOffset) /
                          _gestureStartScale;
                      setState(() {
                        _camera = StarMapCamera(
                          offset:
                              details.localFocalPoint - worldAnchor * nextScale,
                          scale: nextScale,
                        );
                      });
                    },
                    onScaleEnd: (_) {
                      if (_draggingNodeId != null) {
                        _draggingNodeId = null;
                        _saveSessionCache();
                      }
                    },
                    child: CustomPaint(
                      size: size,
                      painter: _MemoryStarMapPainter(
                        sim: _sim,
                        simRevision: _simRevision,
                        nodes: widget.nodes,
                        edges: widget.edges,
                        camera: _camera,
                        selectedNodeId: widget.selectedNodeId,
                        recallWave: widget.recallWave,
                        ripplePlan: _ripplePlan,
                        rippleAnimation: _rippleController,
                        reducedMotion: reducedMotion,
                        actorFogEnabled: widget.actorFogEnabled,
                        theme: theme,
                        labelCache: _labelPainterCache,
                      ),
                    ),
                  ),
                ),
                // 左上角矿物图例与状态微标（留出右上角缩放按钮组空间防遮挡）
                if (widget.showToolbar)
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 148,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        if (widget.isLoading)
                          VelaStatusBadge(
                            label: VelaL10n.memory.loadingStarMap,
                            tone: VelaBadgeTone.gold,
                            dot: true,
                          )
                        else if (_isPrewarming)
                          VelaStatusBadge(
                            label: VelaL10n.memory.prewarming,
                            tone: VelaBadgeTone.gold,
                            dot: true,
                          ),
                        if (widget.actorFogEnabled)
                          VelaStatusBadge(
                            label: VelaL10n.memory.actorFogOn,
                            tone: VelaBadgeTone.rift,
                            icon: Icons.visibility_off_outlined,
                          ),
                        if (widget.errorMessage != null &&
                            widget.errorMessage!.trim().isNotEmpty &&
                            widget.onRetry != null)
                          InkWell(
                            key: const Key('vela_star_map_retry_badge'),
                            borderRadius: VelaRadius.pillAll,
                            onTap: widget.onRetry,
                            child: VelaStatusBadge(
                              label: '切片同步失败 · 点击重试',
                              tone: VelaBadgeTone.terracotta,
                              icon: Icons.refresh_rounded,
                            ),
                          ),
                      ],
                    ),
                  ),
                // 右上角轻量控制胶囊（缩放 / 全览 / 重播星光波纹）
                if (widget.showToolbar)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: VelaFrostedBar(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      borderRadius: VelaRadius.pill,
                      blurSigma: 8,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          _MapToolIconButton(
                            key: const Key('vela_star_map_zoom_in'),
                            icon: Icons.add_rounded,
                            tooltip: '放大',
                            onTap: () => _zoomAt(
                              Offset(
                                _viewportSize.width * 0.5,
                                _viewportSize.height * 0.5,
                              ),
                              1.22,
                            ),
                          ),
                          _MapToolIconButton(
                            key: const Key('vela_star_map_zoom_out'),
                            icon: Icons.remove_rounded,
                            tooltip: '缩小',
                            onTap: () => _zoomAt(
                              Offset(
                                _viewportSize.width * 0.5,
                                _viewportSize.height * 0.5,
                              ),
                              0.82,
                            ),
                          ),
                          _MapToolIconButton(
                            key: const Key('vela_star_map_fit'),
                            icon: Icons.center_focus_strong_rounded,
                            tooltip: VelaL10n.memory.fitAll,
                            onTap: () => setState(_fitCameraToBounds),
                          ),
                          if (!_ripplePlan.isEmpty)
                            _MapToolIconButton(
                              key: const Key('vela_star_map_replay_ripple'),
                              icon: Icons.auto_awesome_rounded,
                              tooltip: VelaL10n.memory.replayRipple,
                              color: theme.teaGold,
                              onTap: _playRipple,
                            ),
                        ],
                      ),
                    ),
                  ),
                // 底部轻量节点详情浮卡（抽屉小窗与全屏模式共享）
                if (visibleSelectedNode != null)
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 10,
                    child: _StarMapNodeDetailCard(
                      node: visibleSelectedNode,
                      edges: widget.edges,
                      nodeById: nodeById,
                      actorFogEnabled: widget.actorFogEnabled,
                      viewerEntityId: widget.actorFogEnabled
                          ? null
                          : widget.viewerEntityId,
                      beliefActionsDisabled:
                          widget.isRevisingBelief ||
                          widget.beliefActionsDisabled ||
                          widget.isLoading ||
                          (widget.errorMessage != null &&
                              widget.errorMessage!.trim().isNotEmpty),
                      isHistorySlice: widget.isHistorySlice,
                      onBackToLatestFloor: widget.onBackToLatestFloor,
                      onReviseEntityBelief: widget.onReviseEntityBelief,
                      onForgetClaimForEntity: widget.onForgetClaimForEntity,
                      maxHeight: math.min(256.0, size.height * 0.62),
                      onClose: () => widget.onSelectNode?.call(null),
                      onSelectNeighbor: (neighborId) =>
                          widget.onSelectNode?.call(neighborId),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StarMapNodeDetailCard extends StatelessWidget {
  const _StarMapNodeDetailCard({
    required this.node,
    required this.edges,
    required this.nodeById,
    required this.actorFogEnabled,
    required this.viewerEntityId,
    required this.beliefActionsDisabled,
    required this.isHistorySlice,
    required this.onBackToLatestFloor,
    required this.onReviseEntityBelief,
    required this.onForgetClaimForEntity,
    required this.maxHeight,
    required this.onClose,
    required this.onSelectNeighbor,
  });

  final StarMapNode node;
  final List<StarMapEdge> edges;
  final Map<String, StarMapNode> nodeById;
  final bool actorFogEnabled;
  final String? viewerEntityId;
  final bool beliefActionsDisabled;
  final bool isHistorySlice;
  final VoidCallback? onBackToLatestFloor;
  final void Function(
    String entityId,
    String claimId,
    StarMapBeliefAttitude attitude,
  )?
  onReviseEntityBelief;
  final void Function(String entityId, String claimId)? onForgetClaimForEntity;
  final double maxHeight;
  final VoidCallback onClose;
  final ValueChanged<String> onSelectNeighbor;

  static VelaBadgeTone _toneForKind(StarMapNodeKind kind) => switch (kind) {
    StarMapNodeKind.entity => VelaBadgeTone.entity,
    StarMapNodeKind.event => VelaBadgeTone.event,
    StarMapNodeKind.loop => VelaBadgeTone.loop,
    StarMapNodeKind.rift => VelaBadgeTone.rift,
  };

  static String _defaultKindLabel(StarMapNodeKind kind) => switch (kind) {
    StarMapNodeKind.entity => VelaL10n.memory.kindEntity,
    StarMapNodeKind.event => '事实与状态',
    StarMapNodeKind.loop => VelaL10n.memory.kindLoop,
    StarMapNodeKind.rift => VelaL10n.memory.kindRift,
  };

  static Color _dotColorForKind(VelaTheme theme, StarMapNodeKind kind) =>
      switch (kind) {
        StarMapNodeKind.entity => theme.entity,
        StarMapNodeKind.event => theme.event,
        StarMapNodeKind.loop => theme.loop,
        StarMapNodeKind.rift => theme.rift,
      };

  static String? _localizedModality(String? modality) => switch (modality) {
    'claim' => VelaL10n.memory.modalityClaim,
    'belief' => VelaL10n.memory.modalityBelief,
    'plan' => VelaL10n.memory.modalityPlan,
    _ => null,
  };

  static ({String label, VelaBadgeTone tone})? _localizedKnowledgeStatus(
    String? status,
  ) => switch (status?.trim().toLowerCase()) {
    'known' => (
      label: VelaL10n.memory.knowledgeKnown,
      tone: VelaBadgeTone.success,
    ),
    'believed' => (
      label: VelaL10n.memory.knowledgeBelieved,
      tone: VelaBadgeTone.entity,
    ),
    'misbelieved' => (
      label: VelaL10n.memory.knowledgeMisbelieved,
      tone: VelaBadgeTone.rift,
    ),
    'unaware' => (
      label: VelaL10n.memory.knowledgeUnaware,
      tone: VelaBadgeTone.neutral,
    ),
    'conflicted' => (
      label: VelaL10n.memory.knowledgeConflicted,
      tone: VelaBadgeTone.loop,
    ),
    'unknown' => (
      label: VelaL10n.memory.knowledgeUnknown,
      tone: VelaBadgeTone.neutral,
    ),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    var connectedEdges = 0;
    final neighborMap =
        <
          String,
          ({StarMapNode node, StarMapEdge edge, bool isOutgoing, int priority})
        >{};
    for (final edge in edges) {
      String? otherId;
      var isOutgoing = true;
      if (edge.sourceId == node.id) {
        otherId = edge.targetId;
        isOutgoing = true;
      } else if (edge.targetId == node.id) {
        otherId = edge.sourceId;
        isOutgoing = false;
      }
      if (otherId == null || otherId == node.id) continue;
      final other = nodeById[otherId];
      if (other == null) continue;
      if (actorFogEnabled && !other.isKnownToActor) continue;
      connectedEdges += 1;
      final priority = edge.isInvalid
          ? 0
          : (edge.isStrongCausal || edge.isMentalRelation)
          ? 3
          : edge.isCausalRelation
          ? 2
          : 1;
      final existing = neighborMap[otherId];
      if (existing == null || priority > existing.priority) {
        neighborMap[otherId] = (
          node: other,
          edge: edge,
          isOutgoing: isOutgoing,
          priority: priority,
        );
      }
    }

    final sortedNeighbors = neighborMap.values.toList(growable: false)
      ..sort((a, b) => b.priority.compareTo(a.priority));
    final visibleNeighbors = sortedNeighbors.take(5).toList(growable: false);
    final overflowCount = sortedNeighbors.length - visibleNeighbors.length;
    final summary = (node.detailSummary?.trim().isNotEmpty ?? false)
        ? node.detailSummary!.trim()
        : ((node.sublabel?.trim().isNotEmpty ?? false)
              ? node.sublabel!.trim()
              : null);
    final quotes = node.effectiveQuotes;
    final visibleQuotes = quotes.take(2).toList(growable: false);
    final overflowQuotes = quotes.length - visibleQuotes.length;
    final meta = (node.detailMeta?.trim().isNotEmpty ?? false)
        ? node.detailMeta!.trim()
        : null;
    final badgeLabel = (node.kindLabel?.trim().isNotEmpty ?? false)
        ? node.kindLabel!.trim()
        : _defaultKindLabel(node.kind);
    final modalityLabel = _localizedModality(node.modality);
    final knowledgeStatusInfo = actorFogEnabled
        ? null
        : _localizedKnowledgeStatus(node.knowledgeStatus);
    final rawRiftSummary = actorFogEnabled ? null : node.riftSummary?.trim();
    final riftBannerText =
        (rawRiftSummary != null && rawRiftSummary.isNotEmpty)
        ? (rawRiftSummary.startsWith(VelaL10n.memory.kindRift)
              ? rawRiftSummary
              : '${VelaL10n.memory.kindRift} · $rawRiftSummary')
        : null;
    final activeViewerId = (!actorFogEnabled &&
            viewerEntityId != null &&
            viewerEntityId!.trim().isNotEmpty)
        ? viewerEntityId!.trim()
        : null;
    final showBeliefActions =
        activeViewerId != null &&
        node.isRevisableClaim &&
        (onReviseEntityBelief != null || onForgetClaimForEntity != null);
    final sceneTag = node.sceneTag?.trim() ?? '';
    final aliases = node.kind == StarMapNodeKind.entity
        ? node.aliases
            .map((a) => a.trim())
            .where((a) => a.isNotEmpty)
            .toList(growable: false)
        : const <String>[];

    return GestureDetector(
      key: const Key('vela_star_map_node_detail_card'),
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: math.max(96.0, maxHeight)),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.surface.withValues(alpha: theme.isDark ? 0.95 : 0.97),
            borderRadius: VelaRadius.mdAll,
            border: Border.all(color: theme.borderStrong),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: theme.shadowColor,
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    VelaStatusBadge(
                      label: badgeLabel,
                      tone: _toneForKind(node.kind),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        node.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: VelaTypography.ui(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: theme.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    InkWell(
                      key: const Key('vela_star_map_detail_close'),
                      borderRadius: VelaRadius.pillAll,
                      onTap: onClose,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: theme.inkSoft,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    if (node.isSecret)
                      VelaStatusBadge(
                        key: const Key('vela_star_map_secret_badge'),
                        label: VelaL10n.memory.kindSecret,
                        tone: VelaBadgeTone.loop,
                        icon: Icons.lock_outline_rounded,
                      ),
                    if (modalityLabel != null)
                      VelaStatusBadge(
                        key: const Key('vela_star_map_modality_badge'),
                        label: modalityLabel,
                        tone: node.modality == 'plan'
                            ? VelaBadgeTone.loop
                            : VelaBadgeTone.neutral,
                      ),
                    if (knowledgeStatusInfo != null)
                      VelaStatusBadge(
                        key: const Key('vela_star_map_knowledge_status_badge'),
                        label: knowledgeStatusInfo.label,
                        tone: knowledgeStatusInfo.tone,
                      ),
                    if (node.exactFloor != null && node.exactFloor! > 0)
                      Text(
                        '第 ${node.exactFloor} 层',
                        style: VelaTypography.tabular(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: theme.teaGold,
                        ),
                      ),
                    if (sceneTag.isNotEmpty)
                      VelaStatusBadge(
                        key: const Key('vela_star_map_scene_tag'),
                        label: sceneTag,
                        tone: VelaBadgeTone.neutral,
                      ),
                    Text(
                      '关联 $connectedEdges',
                      style: VelaTypography.tabular(
                        fontSize: 11.5,
                        color: theme.inkSoft,
                      ),
                    ),
                    if (meta != null)
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: VelaTypography.ui(
                          fontSize: 11.5,
                          color: theme.inkFaint,
                        ),
                      ),
                  ],
                ),
                if (riftBannerText != null) ...<Widget>[
                  const SizedBox(height: 7),
                  Container(
                    key: const Key('vela_star_map_rift_banner'),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5.5,
                    ),
                    decoration: BoxDecoration(
                      color: theme.rift.withValues(
                        alpha: theme.isDark ? 0.16 : 0.09,
                      ),
                      borderRadius: VelaRadius.smAll,
                      border: Border.all(
                        color: theme.rift.withValues(
                          alpha: theme.isDark ? 0.42 : 0.30,
                        ),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(top: 1.5),
                          child: Icon(
                            Icons.psychology_alt_outlined,
                            size: 13.5,
                            color: theme.rift,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            riftBannerText,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: VelaTypography.ui(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              height: 1.38,
                              color: theme.rift,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (aliases.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 5),
                  Text(
                    '别名：${aliases.join(' · ')}',
                    key: const Key('vela_star_map_aliases'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 11.5,
                      color: theme.inkFaint,
                    ),
                  ),
                ],
                if (summary != null) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    summary,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 12,
                      height: 1.45,
                      color: theme.inkSoft,
                    ),
                  ),
                ],
                if (visibleQuotes.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  for (var qi = 0; qi < visibleQuotes.length; qi++) ...<Widget>[
                    if (qi > 0) const SizedBox(height: 4),
                    Container(
                      key: Key('vela_star_map_quote_$qi'),
                      padding: const EdgeInsets.only(left: 8),
                      decoration: BoxDecoration(
                        border: Border(
                          left: BorderSide(
                            color: theme.teaGoldBorder,
                            width: 2,
                          ),
                        ),
                      ),
                      child: Text(
                        visibleQuotes[qi],
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: VelaTypography.serifFamily,
                          fontFamilyFallback: VelaTypography.serifFallback,
                          fontSize: 11.5,
                          height: 1.45,
                          color: theme.inkSoft,
                        ),
                      ),
                    ),
                  ],
                  if (overflowQuotes > 0) ...<Widget>[
                    const SizedBox(height: 3),
                    Padding(
                      padding: const EdgeInsets.only(left: 10),
                      child: Text(
                        '+$overflowQuotes',
                        key: const Key('vela_star_map_quote_more'),
                        style: VelaTypography.tabular(
                          fontSize: 11,
                          color: theme.inkFaint,
                        ),
                      ),
                    ),
                  ],
                ],
                if (node.evidenceStale) ...<Widget>[
                  const SizedBox(height: 6),
                  Row(
                    key: const Key('vela_star_map_evidence_stale'),
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.info_outline_rounded,
                        size: 13,
                        color: theme.loop,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          VelaL10n.memory.evidenceStaleHint,
                          style: VelaTypography.ui(
                            fontSize: 11.5,
                            color: theme.loop,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (visibleNeighbors.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final entry in visibleNeighbors)
                        InkWell(
                          key: Key('vela_star_map_neighbor_${entry.node.id}'),
                          borderRadius: VelaRadius.pillAll,
                          onTap: () => onSelectNeighbor(entry.node.id),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3.5,
                            ),
                            decoration: BoxDecoration(
                              color: !entry.edge.isInvalid &&
                                      entry.edge.isMentalRelation
                                  ? (entry.edge.isConceals
                                        ? theme.loop.withValues(alpha: 0.11)
                                        : theme.rift.withValues(alpha: 0.10))
                                  : entry.edge.isStrongCausal &&
                                        !entry.edge.isInvalid
                                  ? (entry.edge.isContradicts
                                        ? theme.rift.withValues(alpha: 0.10)
                                        : theme.terracottaSoft)
                                  : theme.surfaceAlt,
                              borderRadius: VelaRadius.pillAll,
                              border: Border.all(
                                color: !entry.edge.isInvalid &&
                                        entry.edge.isMentalRelation
                                    ? (entry.edge.isConceals
                                          ? theme.loop.withValues(alpha: 0.42)
                                          : theme.rift.withValues(alpha: 0.42))
                                    : entry.edge.isStrongCausal &&
                                          !entry.edge.isInvalid
                                    ? (entry.edge.isContradicts
                                          ? theme.rift.withValues(alpha: 0.42)
                                          : theme.terracotta.withValues(
                                              alpha: 0.36,
                                            ))
                                    : theme.border,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: _dotColorForKind(
                                      theme,
                                      entry.node.kind,
                                    ),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                if ((entry.edge.isCausalRelation ||
                                        entry.edge.isMentalRelation) &&
                                    (entry.edge.label?.trim().isNotEmpty ??
                                        false)) ...<Widget>[
                                  const SizedBox(width: 4),
                                  Text(
                                    entry.isOutgoing
                                        ? '${entry.edge.label!.trim()} →'
                                        : '← ${entry.edge.label!.trim()}',
                                    style: VelaTypography.ui(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w500,
                                      color: entry.edge.isMentalRelation
                                          ? (entry.edge.isConceals
                                                ? theme.loop
                                                : theme.rift)
                                          : entry.edge.isContradicts
                                          ? theme.rift
                                          : theme.terracotta,
                                    ),
                                  ),
                                ],
                                const SizedBox(width: 5),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 110,
                                  ),
                                  child: Text(
                                    entry.node.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: VelaTypography.ui(
                                      fontSize: 11,
                                      color: theme.ink,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (overflowCount > 0)
                        Container(
                          key: const Key('vela_star_map_neighbor_more'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3.5,
                          ),
                          decoration: BoxDecoration(
                            color: theme.surfaceAlt,
                            borderRadius: VelaRadius.pillAll,
                            border: Border.all(color: theme.border),
                          ),
                          child: Text(
                            '+$overflowCount',
                            style: VelaTypography.tabular(
                              fontSize: 11,
                              color: theme.inkSoft,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (showBeliefActions) ...<Widget>[
                  const SizedBox(height: 8),
                  Divider(height: 1, thickness: 0.7, color: theme.border),
                  const SizedBox(height: 8),
                  if (isHistorySlice)
                    Wrap(
                      key: const Key('vela_star_map_history_belief_hint'),
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        _BeliefQuickChip(
                          key: const Key(
                            'vela_star_map_back_to_latest_for_belief',
                          ),
                          label: '回到最新层纠偏',
                          accent: theme.teaGold,
                          disabled: onBackToLatestFloor == null,
                          onTap: () => onBackToLatestFloor?.call(),
                        ),
                      ],
                    )
                  else
                    Wrap(
                      key: const Key('vela_star_map_belief_actions'),
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        if (onReviseEntityBelief != null) ...<Widget>[
                          _BeliefQuickChip(
                            key: const Key('vela_star_map_belief_accept'),
                            label: VelaL10n.memory.beliefAccept,
                            accent: theme.entity,
                            disabled: beliefActionsDisabled,
                            onTap: () => onReviseEntityBelief!(
                              activeViewerId,
                              node.id,
                              StarMapBeliefAttitude.accepts,
                            ),
                          ),
                          _BeliefQuickChip(
                            key: const Key('vela_star_map_belief_doubt'),
                            label: VelaL10n.memory.beliefDoubt,
                            accent: theme.loop,
                            disabled: beliefActionsDisabled,
                            onTap: () => onReviseEntityBelief!(
                              activeViewerId,
                              node.id,
                              StarMapBeliefAttitude.doubts,
                            ),
                          ),
                          _BeliefQuickChip(
                            key: const Key('vela_star_map_belief_reject'),
                            label: VelaL10n.memory.beliefReject,
                            accent: theme.rift,
                            disabled: beliefActionsDisabled,
                            onTap: () => onReviseEntityBelief!(
                              activeViewerId,
                              node.id,
                              StarMapBeliefAttitude.rejects,
                            ),
                          ),
                        ],
                        if (onForgetClaimForEntity != null)
                          _BeliefQuickChip(
                            key: const Key('vela_star_map_belief_forget'),
                            label: VelaL10n.memory.beliefForget,
                            accent: theme.inkSoft,
                            disabled: beliefActionsDisabled,
                            onTap: () => onForgetClaimForEntity!(
                              activeViewerId,
                              node.id,
                            ),
                          ),
                      ],
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BeliefQuickChip extends StatelessWidget {
  const _BeliefQuickChip({
    super.key,
    required this.label,
    required this.accent,
    required this.disabled,
    required this.onTap,
  });

  final String label;
  final Color accent;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: Material(
        color: accent.withValues(alpha: theme.isDark ? 0.14 : 0.08),
        borderRadius: VelaRadius.pillAll,
        child: InkWell(
          borderRadius: VelaRadius.pillAll,
          onTap: disabled ? null : onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: VelaRadius.pillAll,
              border: Border.all(
                color: accent.withValues(alpha: theme.isDark ? 0.40 : 0.30),
              ),
            ),
            child: Text(
              label,
              style: VelaTypography.ui(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                height: 1.2,
                color: accent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MapToolIconButton extends StatelessWidget {
  const _MapToolIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: VelaRadius.pillAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: 16, color: color ?? theme.inkSoft),
        ),
      ),
    );
  }
}

class _MemoryStarMapPainter extends CustomPainter {
  _MemoryStarMapPainter({
    required this.sim,
    required this.simRevision,
    required this.nodes,
    required this.edges,
    required this.camera,
    required this.selectedNodeId,
    required this.recallWave,
    required this.ripplePlan,
    required this.rippleAnimation,
    required this.reducedMotion,
    required this.actorFogEnabled,
    required this.theme,
    required this.labelCache,
  }) : super(repaint: rippleAnimation);

  final StarMapForceSimulation sim;
  final int simRevision;
  final List<StarMapNode> nodes;
  final List<StarMapEdge> edges;
  final StarMapCamera camera;
  final String? selectedNodeId;
  final StarMapRecallWave? recallWave;
  final StarMapRecallRipplePlan ripplePlan;
  final Animation<double> rippleAnimation;
  final bool reducedMotion;
  final bool actorFogEnabled;
  final VelaTheme theme;
  final Map<String, TextPainter> labelCache;

  Color _colorForKind(StarMapNodeKind kind) => switch (kind) {
    StarMapNodeKind.entity => theme.entity,
    StarMapNodeKind.event => theme.event,
    StarMapNodeKind.loop => theme.loop,
    StarMapNodeKind.rift => theme.rift,
  };

  Color _fillForKind(StarMapNodeKind kind) => switch (kind) {
    StarMapNodeKind.entity => theme.entityFill,
    StarMapNodeKind.event => theme.eventFill,
    StarMapNodeKind.loop => Color.alphaBlend(
      theme.loop.withValues(alpha: theme.isDark ? 0.24 : 0.16),
      theme.surface,
    ),
    StarMapNodeKind.rift => Color.alphaBlend(
      theme.rift.withValues(alpha: theme.isDark ? 0.26 : 0.16),
      theme.surface,
    ),
  };

  TextPainter _cachedLabel(String text, TextStyle style, double maxWidth) {
    final key = '${style.color?.toARGB32()}:${style.fontSize}:$text';
    final existing = labelCache[key];
    if (existing != null) return existing;
    if (labelCache.length > 260) {
      labelCache.remove(labelCache.keys.first)?.dispose();
    }
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    labelCache[key] = tp;
    return tp;
  }

  @override
  void paint(Canvas canvas, Size size) {
    _paintDotGridAndVignette(canvas, size);

    final nodeById = <String, StarMapNode>{for (final n in nodes) n.id: n};
    final elapsedMs = rippleAnimation.isAnimating
        ? rippleAnimation.value * VelaMotion.recallRippleMs
        : -1.0;

    // 1. 绘制边（曲线 + 召回星光彗星 + LOD 边标签上限 12）
    var drawnEdgeLabels = 0;
    for (final edge in edges) {
      final p0 = sim.positionOf(edge.sourceId);
      final p1 = sim.positionOf(edge.targetId);
      if (p0 == null || p1 == null) continue;
      final s0 = camera.worldToScreen(p0);
      final s1 = camera.worldToScreen(p1);

      final srcNode = nodeById[edge.sourceId];
      final dstNode = nodeById[edge.targetId];
      final fogged =
          actorFogEnabled &&
          (!(srcNode?.isKnownToActor ?? true) ||
              !(dstNode?.isKnownToActor ?? true));

      final isRecallEdge =
          !edge.isInvalid &&
          (recallWave?.activeEdgeIds.contains(edge.id) ?? false);
      final isSelectedAdj =
          selectedNodeId != null &&
          (edge.sourceId == selectedNodeId || edge.targetId == selectedNodeId);

      final baseColor = edge.isInvalid
          ? theme.inkFaint.withValues(alpha: 0.42)
          : isRecallEdge
          ? theme.teaGold
          : edge.isConceals
          ? theme.loop.withValues(alpha: theme.isDark ? 0.84 : 0.76)
          : edge.isMisbelieves
          ? theme.rift.withValues(alpha: theme.isDark ? 0.86 : 0.78)
          : edge.isUnawareOf
          ? Color.lerp(
              theme.rift,
              theme.inkSoft,
              0.42,
            )!.withValues(alpha: theme.isDark ? 0.72 : 0.62)
          : (edge.isCognitiveRift || edge.isContradicts)
          ? theme.rift.withValues(alpha: theme.isDark ? 0.86 : 0.78)
          : edge.isStrongCausal
          ? theme.terracotta.withValues(alpha: theme.isDark ? 0.82 : 0.72)
          : edge.isCausalRelation
          ? theme.event.withValues(alpha: theme.isDark ? 0.64 : 0.56)
          : theme.inkSoft.withValues(
              alpha: edge.isParticipation ? 0.24 : 0.40,
            );
      final alphaMul = fogged
          ? 0.24
          : (isSelectedAdj ||
                isRecallEdge ||
                edge.isStrongCausal ||
                edge.isMentalRelation
            ? 1.0
            : 0.78);

      final mid = Offset((s0.dx + s1.dx) * 0.5, (s0.dy + s1.dy) * 0.5);
      final delta = s1 - s0;
      final len = math.max(1.0, delta.distance);
      final normal = Offset(-delta.dy / len, delta.dx / len);
      final curveBias = edge.isMentalRelation
          ? -22.0
          : (edge.isCognitiveRift || edge.isContradicts)
          ? 22.0
          : edge.isStrongCausal
          ? 16.0
          : 12.0;
      final ctrl = mid + normal * curveBias;

      final weightFactor = edge.weight.isFinite
          ? (0.85 + 0.18 * edge.weight.clamp(0.5, 2.0))
          : 1.0;
      final baseStroke = isSelectedAdj || isRecallEdge
          ? 1.9
          : (edge.isStrongCausal || edge.isMentalRelation) && !edge.isInvalid
          ? 1.55
          : 1.15;
      final paint = Paint()
        ..color = baseColor.withValues(
          alpha: (baseColor.a * alphaMul).clamp(0.0, 1.0),
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = (baseStroke * weightFactor).clamp(0.95, 2.6)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      final path = Path()
        ..moveTo(s0.dx, s0.dy)
        ..quadraticBezierTo(ctrl.dx, ctrl.dy, s1.dx, s1.dy);

      if (edge.isInvalid || edge.isMentalRelation) {
        _drawDashedQuad(
          canvas,
          s0,
          ctrl,
          s1,
          paint,
          segments: edge.isUnawareOf ? 16 : 12,
        );
      } else {
        canvas.drawPath(path, paint);
      }

      // 因果关系边绘制柔和方向箭头（停在目标节点外缘，不遮挡节点）
      if (edge.isCausalRelation && dstNode != null) {
        final targetR =
            (StarMapForceSimulation.nodeRadius(dstNode) * camera.scale)
                .clamp(6.0, 32.0);
        if (len > targetR + 12.0) {
          _drawQuadArrowHead(
            canvas,
            s0,
            ctrl,
            s1,
            targetRadius: targetR,
            paint: paint,
            emphasized: isSelectedAdj || isRecallEdge,
          );
        }
      }

      // 召回星光彗星拖尾
      final edgePlan = ripplePlan.edgePlans[edge.id];
      if (elapsedMs >= 0 && edgePlan != null && !fogged) {
        final sample = sampleStarEdgeRipple(elapsedMs, edgePlan);
        if (sample != null && sample.alpha > 0.02) {
          final from = edgePlan.reversed ? s1 : s0;
          final to = edgePlan.reversed ? s0 : s1;
          _drawEdgeComet(
            canvas,
            from,
            ctrl,
            to,
            sample.tTail,
            sample.tHead,
            sample.alpha,
          );
        }
      }

      // 边标签（LOD: 缩放 >= 0.55 且上限 12）
      if (edge.label != null &&
          edge.label!.isNotEmpty &&
          camera.scale >= kStarMapLodLabelThreshold &&
          drawnEdgeLabels < kStarMapMaxEdgeLabels &&
          !fogged &&
          (isSelectedAdj ||
              isRecallEdge ||
              edge.isStrongCausal ||
              edge.isMentalRelation ||
              !edge.isParticipation)) {
        final labelPos = _quadAt(s0, ctrl, s1, 0.5);
        if (_inViewport(labelPos, size)) {
          final labelColor = edge.isInvalid
              ? theme.inkFaint
              : isRecallEdge
              ? theme.teaGold
              : edge.isConceals
              ? theme.loop
              : (edge.isMentalRelation || edge.isContradicts)
              ? theme.rift
              : edge.isStrongCausal
              ? theme.terracotta
              : theme.inkFaint;
          final tp = _cachedLabel(
            edge.label!,
            VelaTypography.ui(
              fontSize: 10.5,
              fontWeight: (edge.isStrongCausal || edge.isMentalRelation)
                  ? FontWeight.w500
                  : FontWeight.w400,
              color: labelColor,
            ),
            92,
          );
          tp.paint(
            canvas,
            Offset(labelPos.dx - tp.width * 0.5, labelPos.dy - tp.height * 0.5),
          );
          drawnEdgeLabels += 1;
        }
      }
    }

    // 2. 绘制节点与星光涟漪
    final labelCandidates = <({StarMapNode node, Offset screen, double r, int priority})>[];

    for (final node in nodes) {
      final world = sim.positionOf(node.id);
      if (world == null) continue;
      final screen = camera.worldToScreen(world);
      final r = (StarMapForceSimulation.nodeRadius(node) * camera.scale)
          .clamp(6.0, 32.0);
      final fogged = actorFogEnabled && !node.isKnownToActor;
      final isSelected = !fogged && node.id == selectedNodeId;
      final isSeed = !fogged && (recallWave?.seedNodeIds.contains(node.id) ?? false);
      final isRecallActive =
          isSeed || (!fogged && (recallWave?.activeNodeIds.contains(node.id) ?? false));
      final nodeOpacity = fogged ? 0.24 : 1.0;

      // 静态召回光环（减动效或波纹结束后常驻微光）
      if (isRecallActive && !fogged) {
        canvas.drawCircle(
          screen,
          r + 5.5,
          Paint()
            ..color = theme.teaGold.withValues(alpha: isSeed ? 0.26 : 0.16)
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSeed ? 2.0 : 1.3,
        );
      }

      // 活跃三波星光涟漪
      final hop = ripplePlan.nodeHops[node.id];
      if (elapsedMs >= 0 && hop != null && !fogged) {
        final sample = sampleStarNodeRipple(elapsedMs, hop);
        if (sample != null) {
          canvas.drawCircle(
            screen,
            r + sample.primaryRadiusDelta * camera.scale.clamp(0.6, 1.4),
            Paint()
              ..color = theme.teaGoldBright.withValues(
                alpha: sample.primaryAlpha,
              )
              ..style = PaintingStyle.stroke
              ..strokeWidth = hop == 0 ? 2.2 : 1.6,
          );
          if (sample.secondaryAlpha > 0.02) {
            canvas.drawCircle(
              screen,
              r + sample.secondaryRadiusDelta * camera.scale.clamp(0.6, 1.4),
              Paint()
                ..color = theme.teaGold.withValues(alpha: sample.secondaryAlpha)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.4,
            );
          }
        }
      }

      final pigment = _colorForKind(node.kind).withValues(alpha: nodeOpacity);
      final fill = _fillForKind(node.kind).withValues(alpha: nodeOpacity);

      if (node.kind == StarMapNodeKind.event ||
          node.kind == StarMapNodeKind.rift) {
        final diamond = _roundedDiamondPath(screen, r);
        canvas.drawPath(diamond, Paint()..color = fill);
        canvas.drawPath(
          diamond,
          Paint()
            ..color = pigment
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSelected ? 2.4 : 1.65,
        );
      } else {
        canvas.drawCircle(screen, r, Paint()..color = fill);
        canvas.drawCircle(
          screen,
          r,
          Paint()
            ..color = pigment
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSelected ? 2.4 : 1.65,
        );
        if (node.kind == StarMapNodeKind.loop || node.hasOpenLoop) {
          canvas.drawCircle(
            screen,
            r + 3.5,
            Paint()
              ..color = theme.loop.withValues(alpha: 0.65 * nodeOpacity)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.1,
          );
        }
      }

      // 节点中心星点
      canvas.drawCircle(screen, (r * 0.24).clamp(1.8, 4.5), Paint()..color = pigment);

      // 选中外光环
      if (isSelected) {
        canvas.drawCircle(
          screen,
          r + 5.5,
          Paint()
            ..color = theme.ink.withValues(alpha: 0.78)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }

      // 收集标签候选（根据 LOD 策略过滤与排序）
      if (_inViewport(screen, size)) {
        final important = isSelected || isSeed || isRecallActive;
        if (camera.scale >= kStarMapLodLabelThreshold || important) {
          final priority =
              (isSelected ? 1000 : 0) +
              (isSeed ? 600 : 0) +
              (isRecallActive ? 300 : 0) +
              (node.importance * 20).round() -
              (fogged ? 500 : 0);
          labelCandidates.add((
            node: node,
            screen: screen,
            r: r,
            priority: priority,
          ));
        }
      }
    }

    // 3. 绘制节点标签（上限 32；严格视角迷雾节点绝不泄露真实标签）
    labelCandidates.sort((a, b) => b.priority.compareTo(a.priority));
    final limit = math.min(kStarMapMaxNodeLabels, labelCandidates.length);
    for (var i = 0; i < limit; i++) {
      final item = labelCandidates[i];
      final fogged = actorFogEnabled && !item.node.isKnownToActor;
      final isSelected = !fogged && item.node.id == selectedNodeId;
      final displayLabel = fogged ? '未知记忆' : item.node.label;
      final tp = _cachedLabel(
        displayLabel,
        VelaTypography.ui(
          fontSize: isSelected ? 12.5 : 11.5,
          fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
          color: (isSelected ? theme.ink : theme.inkSoft).withValues(
            alpha: fogged ? 0.32 : 0.95,
          ),
        ),
        118,
      );
      tp.paint(
        canvas,
        Offset(item.screen.dx - tp.width * 0.5, item.screen.dy + item.r + 5),
      );
    }
  }

  void _paintDotGridAndVignette(Canvas canvas, Size size) {
    final spacing = (28.0 * camera.scale).clamp(16.0, 48.0);
    final offsetX = camera.offset.dx % spacing;
    final offsetY = camera.offset.dy % spacing;
    final dotPaint = Paint()..color = theme.dotGrid;

    for (var x = offsetX; x < size.width; x += spacing) {
      for (var y = offsetY; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), 1.05, dotPaint);
      }
    }

    final vignetteRect = Offset.zero & size;
    canvas.drawRect(
      vignetteRect,
      Paint()
        ..shader = RadialGradient(
          radius: 0.92,
          colors: <Color>[Colors.transparent, theme.vignette],
          stops: const <double>[0.58, 1.0],
        ).createShader(vignetteRect),
    );
  }

  void _drawDashedQuad(
    Canvas canvas,
    Offset s0,
    Offset ctrl,
    Offset s1,
    Paint paint, {
    int segments = 12,
  }) {
    for (var i = 0; i < segments; i += 2) {
      final a = _quadAt(s0, ctrl, s1, i / segments);
      final b = _quadAt(s0, ctrl, s1, math.min(1.0, (i + 1) / segments));
      canvas.drawLine(a, b, paint);
    }
  }

  void _drawQuadArrowHead(
    Canvas canvas,
    Offset s0,
    Offset ctrl,
    Offset s1, {
    required double targetRadius,
    required Paint paint,
    required bool emphasized,
  }) {
    final chordLen = (s1 - s0).distance;
    if (chordLen <= targetRadius + 8.0) return;
    final tTip = (1.0 - (targetRadius + 4.5) / chordLen).clamp(0.55, 0.94);
    final tip = _quadAt(s0, ctrl, s1, tTip);
    final tx = 2 * (1 - tTip) * (ctrl.dx - s0.dx) + 2 * tTip * (s1.dx - ctrl.dx);
    final ty = 2 * (1 - tTip) * (ctrl.dy - s0.dy) + 2 * tTip * (s1.dy - ctrl.dy);
    final tLen = math.sqrt(tx * tx + ty * ty);
    if (tLen < 1e-4) return;
    final dir = Offset(tx / tLen, ty / tLen);
    final perp = Offset(-dir.dy, dir.dx);
    final arrowLen = emphasized ? 7.2 : 6.0;
    final halfWidth = emphasized ? 3.6 : 3.0;
    final left = tip - dir * arrowLen + perp * halfWidth;
    final right = tip - dir * arrowLen - perp * halfWidth;
    final arrowPath = Path()
      ..moveTo(left.dx, left.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(right.dx, right.dy);
    canvas.drawPath(arrowPath, paint);
  }

  void _drawEdgeComet(
    Canvas canvas,
    Offset s0,
    Offset ctrl,
    Offset s1,
    double tTail,
    double tHead,
    double alpha,
  ) {
    final head = _quadAt(s0, ctrl, s1, tHead);
    if (tHead > tTail + 0.005) {
      final path = Path();
      const steps = 6;
      for (var i = 0; i <= steps; i++) {
        final t = tTail + (tHead - tTail) * (i / steps);
        final pt = _quadAt(s0, ctrl, s1, t);
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = theme.teaGoldBright.withValues(alpha: alpha * 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.drawCircle(
      head,
      3.0,
      Paint()..color = theme.teaGoldBright.withValues(alpha: alpha),
    );
  }

  static Offset _quadAt(Offset p0, Offset c, Offset p1, double t) {
    final mt = 1.0 - t;
    return Offset(
      mt * mt * p0.dx + 2 * mt * t * c.dx + t * t * p1.dx,
      mt * mt * p0.dy + 2 * mt * t * c.dy + t * t * p1.dy,
    );
  }

  static Path _roundedDiamondPath(Offset c, double r) {
    final corner = r * 0.28;
    return Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx + corner, c.dy - corner, c.dx + r, c.dy)
      ..quadraticBezierTo(c.dx + corner, c.dy + corner, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx - corner, c.dy + corner, c.dx - r, c.dy)
      ..quadraticBezierTo(c.dx - corner, c.dy - corner, c.dx, c.dy - r)
      ..close();
  }

  static bool _inViewport(Offset pt, Size size) =>
      pt.dx >= -40 &&
      pt.dx <= size.width + 40 &&
      pt.dy >= -40 &&
      pt.dy <= size.height + 40;

  @override
  bool shouldRepaint(_MemoryStarMapPainter oldDelegate) =>
      simRevision != oldDelegate.simRevision ||
      camera != oldDelegate.camera ||
      selectedNodeId != oldDelegate.selectedNodeId ||
      actorFogEnabled != oldDelegate.actorFogEnabled ||
      reducedMotion != oldDelegate.reducedMotion ||
      recallWave != oldDelegate.recallWave ||
      theme != oldDelegate.theme ||
      nodes != oldDelegate.nodes ||
      edges != oldDelegate.edges;
}

/// 楼层历史切片滑块与节点语义图例。
class MemoryTimeScrubber extends StatefulWidget {
  const MemoryTimeScrubber({
    super.key,
    required this.minFloor,
    required this.maxFloor,
    required this.selectedFloor,
    required this.onFloorChanged,
    this.storyClockLabel,
    this.entityCount = 0,
    this.eventCount = 0,
    this.factCount = 0,
    this.threadCount = 0,
    this.riftCount = 0,
    this.secretCount = 0,
    this.activeEdgeCount = 0,
    this.invalidEdgeCount = 0,
    this.farZoneCount = 0,
    this.bridgeZoneCount = 0,
    this.activeZoneCount = 0,
    this.isLoading = false,
    this.hasError = false,
    this.isPendingSlice = false,
    this.hasSliceError = false,
    this.contextKey,
  });

  final int minFloor;
  final int maxFloor;

  /// 为 null 表示处于最新楼层（`maxFloor`）。
  final int? selectedFloor;
  final ValueChanged<int?> onFloorChanged;
  final String? storyClockLabel;
  final int entityCount;
  final int eventCount;
  final int factCount;
  final int threadCount;
  final int riftCount;
  final int secretCount;
  final int activeEdgeCount;
  final int invalidEdgeCount;
  final int farZoneCount;
  final int bridgeZoneCount;
  final int activeZoneCount;
  final bool isLoading;
  final bool hasError;
  final bool isPendingSlice;
  final bool hasSliceError;
  final String? contextKey;

  bool get hasZoneStats =>
      farZoneCount + bridgeZoneCount + activeZoneCount > 0;

  @override
  State<MemoryTimeScrubber> createState() => _MemoryTimeScrubberState();
}

class _MemoryTimeScrubberState extends State<MemoryTimeScrubber> {
  Timer? _playTimer;
  bool _playing = false;

  int get _currentFloor => (widget.selectedFloor ?? widget.maxFloor).clamp(
    widget.minFloor,
    math.max(widget.minFloor, widget.maxFloor),
  );

  bool get _isScrubbingHistory =>
      widget.selectedFloor != null && widget.selectedFloor! < widget.maxFloor;

  @override
  void didUpdateWidget(MemoryTimeScrubber oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_playing) return;
    final contextChanged = oldWidget.contextKey != widget.contextKey;
    final externallyResetToLatest =
        oldWidget.selectedFloor != null && widget.selectedFloor == null;
    if (contextChanged ||
        externallyResetToLatest ||
        widget.hasError ||
        widget.hasSliceError ||
        widget.maxFloor <= widget.minFloor) {
      _stopPlayback();
    }
  }

  @override
  void dispose() {
    _playTimer?.cancel();
    _playTimer = null;
    _playing = false;
    super.dispose();
  }

  void _stopPlayback() {
    _playTimer?.cancel();
    _playTimer = null;
    if (_playing && mounted) {
      setState(() => _playing = false);
    } else {
      _playing = false;
    }
  }

  void _togglePlay() {
    if (_playing) {
      _stopPlayback();
      return;
    }
    if (widget.isLoading ||
        widget.hasError ||
        widget.maxFloor <= widget.minFloor) {
      return;
    }
    if (widget.selectedFloor == null ||
        widget.selectedFloor! >= widget.maxFloor) {
      widget.onFloorChanged(widget.minFloor);
    }
    setState(() => _playing = true);
    _playTimer = Timer.periodic(const Duration(milliseconds: 850), (_) {
      if (!mounted) {
        _stopPlayback();
        return;
      }
      final cur = widget.selectedFloor;
      if (cur == null || cur + 1 >= widget.maxFloor) {
        _stopPlayback();
        if (cur != null) {
          widget.onFloorChanged(null);
        }
        return;
      }
      widget.onFloorChanged(cur + 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final blocked = widget.isLoading || widget.hasError;
    final canSlide = !blocked && widget.maxFloor > widget.minFloor;

    return VelaPaperCard(
      key: const Key('vela_memory_time_scrubber'),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      borderRadius: VelaRadius.md,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              IconButton(
                key: const Key('vela_scrubber_play'),
                tooltip: _playing ? VelaL10n.audio.pause : VelaL10n.audio.play,
                onPressed: canSlide ? _togglePlay : null,
                icon: Icon(
                  _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 18,
                  color: canSlide ? theme.teaGold : theme.inkFaint,
                ),
                style: IconButton.styleFrom(
                  minimumSize: const Size(32, 32),
                  padding: EdgeInsets.zero,
                  backgroundColor: theme.surfaceAlt,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: blocked
                    ? Text(
                        widget.isLoading
                            ? VelaL10n.memory.loadingStarMap
                            : VelaL10n.memory.starMapLoadFailed,
                        style: VelaTypography.ui(
                          fontSize: 12,
                          color: theme.inkSoft,
                        ),
                      )
                    : widget.isPendingSlice
                    ? Text(
                        '正在投影第 $_currentFloor / ${widget.maxFloor} 层…',
                        style: VelaTypography.tabular(
                          fontSize: 12,
                          color: theme.teaGold,
                        ),
                      )
                    : Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          Text(
                            VelaL10n.memory.floorSlice(
                              _currentFloor,
                              widget.maxFloor,
                            ),
                            style: VelaTypography.tabular(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: theme.ink,
                            ),
                          ),
                          if (widget.storyClockLabel != null)
                            VelaStatusBadge(
                              label: widget.storyClockLabel!,
                              tone: VelaBadgeTone.gold,
                            ),
                          if (_isScrubbingHistory)
                            VelaStatusBadge(
                              label: VelaL10n.memory.historyScrubbing,
                              tone: VelaBadgeTone.loop,
                            ),
                          Text(
                            VelaL10n.memory.semanticStatsSummary(
                              entities: widget.entityCount,
                              events: widget.eventCount,
                              facts: widget.factCount,
                              threads: widget.threadCount,
                              rifts: widget.riftCount,
                              secrets: widget.secretCount,
                              edges: widget.activeEdgeCount,
                              invalidEdges: widget.invalidEdgeCount,
                            ),
                            style: VelaTypography.tabular(
                              fontSize: 11.5,
                              color: theme.inkSoft,
                            ),
                          ),
                        ],
                      ),
              ),
              if (!blocked && _isScrubbingHistory)
                VelaPillButton(
                  key: const Key('vela_scrubber_reset'),
                  label: VelaL10n.stage.backToLatest,
                  variant: VelaButtonVariant.gold,
                  size: VelaButtonSize.sm,
                  onPressed: () {
                    _stopPlayback();
                    widget.onFloorChanged(null);
                  },
                ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: theme.teaGold,
              inactiveTrackColor: theme.surfaceAlt,
              thumbColor: theme.teaGoldBright,
              overlayColor: theme.teaGoldSoft,
              trackHeight: 2.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
            ),
            child: Slider(
              key: const Key('vela_scrubber_slider'),
              min: widget.minFloor.toDouble(),
              max: math.max(widget.minFloor + 1, widget.maxFloor).toDouble(),
              divisions: canSlide ? widget.maxFloor - widget.minFloor : 1,
              value: _currentFloor.toDouble(),
              onChanged: canSlide
                  ? (v) {
                      _stopPlayback();
                      final floor = v.round();
                      widget.onFloorChanged(
                        floor >= widget.maxFloor ? null : floor,
                      );
                    }
                  : null,
            ),
          ),
          if (!blocked && widget.hasZoneStats) ...<Widget>[
            _MemoryZoneSummaryBar(
              far: widget.farZoneCount,
              bridge: widget.bridgeZoneCount,
              active: widget.activeZoneCount,
            ),
            const SizedBox(height: 6),
          ],
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: <Widget>[
              _ZoneLegendDot(
                color: theme.entity,
                label: VelaL10n.memory.kindEntity,
              ),
              _ZoneLegendDot(
                color: theme.event,
                label: VelaL10n.memory.kindFact,
              ),
              _ZoneLegendDot(
                color: theme.loop,
                label: VelaL10n.memory.kindLoop,
              ),
              _ZoneLegendDot(
                color: theme.rift,
                label: VelaL10n.memory.kindRift,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MemoryZoneSummaryBar extends StatelessWidget {
  const _MemoryZoneSummaryBar({
    required this.far,
    required this.bridge,
    required this.active,
  });

  final int far;
  final int bridge;
  final int active;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final total = far + bridge + active;
    if (total <= 0) return const SizedBox.shrink();

    return Column(
      key: const Key('vela_scrubber_zone_bar'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ClipRRect(
          borderRadius: VelaRadius.pillAll,
          child: SizedBox(
            height: 4,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (far > 0)
                  Expanded(
                    flex: far,
                    child: ColoredBox(
                      key: const Key('vela_scrubber_zone_far'),
                      color: theme.inkFaint.withValues(alpha: 0.45),
                    ),
                  ),
                if (bridge > 0)
                  Expanded(
                    flex: bridge,
                    child: ColoredBox(
                      key: const Key('vela_scrubber_zone_bridge'),
                      color: theme.teaGold,
                    ),
                  ),
                if (active > 0)
                  Expanded(
                    flex: active,
                    child: ColoredBox(
                      key: const Key('vela_scrubber_zone_active'),
                      color: theme.terracotta,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 10,
          runSpacing: 2,
          children: <Widget>[
            Text(
              '${VelaL10n.memory.zoneFar} $far',
              style: VelaTypography.tabular(
                fontSize: 10.5,
                color: theme.inkFaint,
              ),
            ),
            Text(
              '${VelaL10n.memory.zoneBridge} $bridge',
              style: VelaTypography.tabular(
                fontSize: 10.5,
                color: theme.teaGold,
              ),
            ),
            Text(
              '${VelaL10n.memory.zoneActive} $active',
              style: VelaTypography.tabular(
                fontSize: 10.5,
                color: theme.terracotta,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ZoneLegendDot extends StatelessWidget {
  const _ZoneLegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: VelaTypography.ui(fontSize: 11, color: theme.inkSoft),
        ),
      ],
    );
  }
}
