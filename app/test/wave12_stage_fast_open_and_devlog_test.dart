import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/design/design.dart';
import 'package:velaria/pages/settings/dev_diagnostics_sheet.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

class _Wave12FastOpenGateway extends DemoVelariaGateway {
  Completer<void>? loadSessionGate;
  Completer<void>? listSessionsGate;
  final List<Completer<List<SessionSummaryVm>>> listSessionsQueue =
      <Completer<List<SessionSummaryVm>>>[];
  final Map<String, Completer<StarMapProjectionVm>> starMapGates =
      <String, Completer<StarMapProjectionVm>>{};
  final List<String> starMapRequestedSessions = <String>[];
  final Map<String, Completer<(StarMapProjectionVm, RecallXRayVm)>>
  recallGates = <String, Completer<(StarMapProjectionVm, RecallXRayVm)>>{};
  final List<String> recallRequestedSessions = <String>[];
  bool failStarMap = false;
  bool failRecall = false;
  int sendCount = 0;

  @override
  Future<List<SessionSummaryVm>> listSessions() async {
    if (listSessionsQueue.isNotEmpty) {
      return listSessionsQueue.removeAt(0).future;
    }
    final gate = listSessionsGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    return super.listSessions();
  }

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    final gate = loadSessionGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    final base = await super.loadSession(sessionId);
    // 模拟 NativeVelariaGateway.loadSession：毫秒级只读本地 SQLite，返回空星图与召回透视
    return base.copyWith(
      starMap: StarMapProjectionVm(
        nodes: const <StarMapNode>[],
        edges: const <StarMapEdge>[],
        minFloor: 1,
        maxFloor: 1,
        clockLabel: base.session.clockLabel,
      ),
      recallXRay: const RecallXRayVm(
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
  Future<StarMapProjectionVm> queryStarMap(
    String sessionId, {
    required bool strict,
    int? maxDepth,
    String? viewerEntityId,
  }) async {
    starMapRequestedSessions.add(sessionId);
    if (failStarMap) {
      throw StateError('模拟本地星图投影失败');
    }
    final gate = starMapGates[sessionId];
    if (gate != null) {
      return gate.future;
    }
    return super.queryStarMap(
      sessionId,
      strict: strict,
      maxDepth: maxDepth,
      viewerEntityId: viewerEntityId,
    );
  }

  @override
  Future<(StarMapProjectionVm, RecallXRayVm)> queryRecallXRay(
    String sessionId, {
    required bool strict,
    String query = '',
  }) async {
    recallRequestedSessions.add(sessionId);
    if (failRecall) {
      throw StateError('模拟远端重排超时 504');
    }
    final gate = recallGates[sessionId];
    if (gate != null) {
      return gate.future;
    }
    return super.queryRecallXRay(sessionId, strict: strict, query: query);
  }

  @override
  Future<StageStateVm> sendMessage(
    String sessionId,
    String content, {
    StageStreamCallback? onStream,
    CognitivePatch? prePatch,
    List<KvPatchItem> scenarioKvPatch = const <KvPatchItem>[],
    String? outcomeBrief,
    bool skipReply = false,
    String? directorPreviewId,
    DirectorBriefPatch? directorBriefOverride,
  }) {
    sendCount += 1;
    return super.sendMessage(
      sessionId,
      content,
      onStream: onStream,
      prePatch: prePatch,
      outcomeBrief: outcomeBrief,
      skipReply: skipReply,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
    );
  }
}

class _Wave12DevLogGateway extends DemoVelariaGateway {
  _Wave12DevLogGateway(this.entries);

  List<DevLogEntryVm> entries;
  int? lastLimit;
  Completer<List<DevLogEntryVm>>? listLogsGate;
  Completer<DiagnosticsSnapshot>? snapshotGate;
  bool failListLogs = false;
  int snapshotCallCount = 0;

  @override
  Future<List<DevLogEntryVm>> listDevLogs({
    DevLogCategoryVm? category,
    DevLogLevelVm? level,
    String? traceId,
    String? search,
    int? limit,
  }) async {
    lastLimit = limit;
    if (failListLogs) {
      throw StateError('模拟诊断日志查询失败');
    }
    final gate = listLogsGate;
    if (gate != null && !gate.isCompleted) {
      return gate.future;
    }
    final q = search?.trim().toLowerCase() ?? '';
    final tid = traceId?.trim() ?? '';
    return entries
        .where((entry) {
          if (category != null && entry.category != category) return false;
          if (level != null && entry.level != level) return false;
          if (tid.isNotEmpty && entry.traceId != tid) return false;
          if (q.isNotEmpty) {
            final hay =
                '${entry.summary} ${entry.details ?? ''} ${entry.traceId}'
                    .toLowerCase();
            if (!hay.contains(q)) return false;
          }
          return true;
        })
        .toList(growable: false);
  }

  @override
  Future<DiagnosticsSnapshot> diagnosticsSnapshot() {
    snapshotCallCount += 1;
    final gate = snapshotGate;
    if (gate != null && !gate.isCompleted) {
      return gate.future;
    }
    return super.diagnosticsSnapshot();
  }

  @override
  Future<void> clearDevLogs() async {
    entries = const <DevLogEntryVm>[];
  }
}

StarMapProjectionVm _fakeStarMap(String nodeId, String label) =>
    StarMapProjectionVm(
      nodes: <StarMapNode>[
        StarMapNode(
          id: nodeId,
          label: label,
          kind: StarMapNodeKind.event,
          floor: 2,
          exactFloor: 2,
          isKnownToActor: true,
        ),
      ],
      edges: const <StarMapEdge>[],
      minFloor: 1,
      maxFloor: 2,
      clockLabel: '第 2 日',
    );

RecallXRayVm _fakeRecallXRay(String recallId, String nodeId, String excerpt) =>
    RecallXRayVm(
      recallId: recallId,
      tokenBudget: 1200,
      tokenUsed: 180,
      seedNodeIds: <String>{nodeId},
      activeNodeIds: <String>{nodeId},
      activeEdgeIds: const <String>{},
      candidates: <RecallCandidateVm>[
        RecallCandidateVm(
          id: 'cand_$nodeId',
          label: excerpt,
          kind: StarMapNodeKind.event,
          score: 0.92,
          included: true,
          reason: '来源：rerank',
          nodeId: nodeId,
          floor: 2,
          excerpt: excerpt,
        ),
      ],
    );

void main() {
  group('Wave 12B · 进局不阻塞与幕后异步回填', () {
    test('慢 queryRecallXRay 不阻塞 openSession，完成后回填，切局迟到结果防串局', () async {
      final gw = _Wave12FastOpenGateway();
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

      final wugangMapGate = Completer<StarMapProjectionVm>();
      final wugangGate = Completer<(StarMapProjectionVm, RecallXRayVm)>();
      gw.starMapGates['sess_wugang_1'] = wugangMapGate;
      gw.recallGates['sess_wugang_1'] = wugangGate;

      // 1. openSession 必须立刻返回，绝不等 wugangMapGate 或 wugangGate
      await stage.openSession('sess_wugang_1');
      expect(stage.isSwitchingSession, isFalse);
      expect(stage.loading, isFalse);
      expect(stage.activeStage, isNotNull);
      expect(stage.activeStage!.session.id, 'sess_wugang_1');
      expect(stage.activeStage!.passages, isNotEmpty);
      expect(stage.activeStage!.starMap.nodes, isEmpty);
      expect(stage.starMapLoading, isTrue);
      expect(stage.activeStage!.recallXRay.candidates, isEmpty);
      expect(gw.starMapRequestedSessions, contains('sess_wugang_1'));
      expect(gw.recallRequestedSessions, contains('sess_wugang_1'));

      // 2. 快星图独立先回填，绝不等待慢 recallXRay
      wugangMapGate.complete(_fakeStarMap('node_wugang', '雾港灯塔'));
      await Future<void>.delayed(Duration.zero);
      expect(stage.starMapLoading, isFalse);
      expect(stage.activeStage!.starMap.nodes.single.id, 'node_wugang');
      expect(stage.activeStage!.recallXRay.candidates, isEmpty);

      // 2b. 慢 recallXRay 完成后独立回填召回透视，不覆盖星图
      wugangGate.complete((
        _fakeStarMap('node_ignored', '不应覆盖星图'),
        _fakeRecallXRay('rec_wugang', 'node_wugang', '灯塔在雨夜亮起'),
      ));
      await Future<void>.delayed(Duration.zero);
      expect(stage.activeStage!.starMap.nodes.single.id, 'node_wugang');
      expect(
        stage.activeStage!.recallXRay.candidates.single.excerpt,
        '灯塔在雨夜亮起',
      );
      expect(stage.activeRecallWave?.recallId, 'rec_wugang');

      // 3. 切局后旧会话迟到结果绝不串局覆盖新会话
      final staleWugangMapGate = Completer<StarMapProjectionVm>();
      final staleWugangGate = Completer<(StarMapProjectionVm, RecallXRayVm)>();
      final bailuMapGate = Completer<StarMapProjectionVm>();
      final bailuGate = Completer<(StarMapProjectionVm, RecallXRayVm)>();
      gw.starMapGates['sess_wugang_1'] = staleWugangMapGate;
      gw.recallGates['sess_wugang_1'] = staleWugangGate;
      gw.starMapGates['sess_bailu_1'] = bailuMapGate;
      gw.recallGates['sess_bailu_1'] = bailuGate;

      await stage.refreshActiveStageIfOpen();
      await stage.openSession('sess_bailu_1');
      expect(stage.activeStage!.session.id, 'sess_bailu_1');
      expect(stage.activeStage!.starMap.nodes, isEmpty);

      staleWugangMapGate.complete(_fakeStarMap('node_stale', '过期雾港节点'));
      staleWugangGate.complete((
        _fakeStarMap('node_stale', '过期雾港节点'),
        _fakeRecallXRay('rec_stale', 'node_stale', '绝不应写入白鹿书院'),
      ));
      await Future<void>.delayed(Duration.zero);
      expect(stage.activeStage!.session.id, 'sess_bailu_1');
      expect(stage.activeStage!.starMap.nodes, isEmpty);
      expect(stage.activeStage!.recallXRay.candidates, isEmpty);

      bailuMapGate.complete(_fakeStarMap('node_bailu', '白鹿古松'));
      bailuGate.complete((
        _fakeStarMap('node_bailu', '白鹿古松'),
        _fakeRecallXRay('rec_bailu', 'node_bailu', '古松霜雪'),
      ));
      await Future<void>.delayed(Duration.zero);
      expect(stage.activeStage!.starMap.nodes.single.id, 'node_bailu');
      expect(
        stage.activeStage!.recallXRay.candidates.single.excerpt,
        '古松霜雪',
      );
    });

    test('后台自动刷新 recall 失败时不弹破坏心流的报错 toast', () async {
      final gw = _Wave12FastOpenGateway()..failRecall = true;
      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      addTearDown(() async {
        stage.dispose();
        shell.dispose();
        await gw.dispose();
      });

      stage.syncNarrativePolicy(
        const NarrativePolicyVm(enableRerank: true),
      );
      await stage.openSession('sess_wugang_1');
      await Future<void>.delayed(Duration.zero);

      expect(stage.activeStage?.session.id, 'sess_wugang_1');
      expect(shell.statusToast, isNull);
    });

    test(
      '[H3 竞态] 启动 loadSessions() 挂起期间创建新剧目，迟到旧列表绝不退回首页或覆盖新剧目摘要',
      () async {
        final gw = _Wave12FastOpenGateway();
        final shell = AppShellController(gateway: gw);
        final stage = StageSessionController(gateway: gw, shell: shell);
        addTearDown(() async {
          stage.dispose();
          shell.dispose();
          await gw.dispose();
        });

        final oldSessions = await gw.listSessions();
        expect(oldSessions, isNotEmpty);

        // 1. 启动 loadSessions() 挂起在 Completer 上
        final staleStartupList = Completer<List<SessionSummaryVm>>();
        gw.listSessionsQueue.add(staleStartupList);
        final startupFuture = stage.loadSessions();
        expect(stage.loading, isTrue);

        // 2. 挂起期间用户创建并进入新剧目
        await stage.startNewSession(
          characterId: 'char_shen',
          playerName: '竞态验证旅人',
        );
        final created = stage.activeStage?.session;
        expect(created, isNotNull);
        expect(oldSessions.any((s) => s.id == created!.id), isFalse);
        expect(stage.sessions.any((s) => s.id == created!.id), isTrue);

        // 3. 旧 listSessions() 迟到返回不含新剧目的旧快照 -> 绝不退回首页、绝不覆盖新剧目摘要
        staleStartupList.complete(oldSessions);
        await startupFuture;
        expect(stage.activeStage?.session.id, created!.id);
        expect(stage.sessions.any((s) => s.id == created.id), isTrue);
        expect(stage.loading, isFalse);

        // 4. 再验证挂起 loadSessions() 期间重命名，迟到空列表既不退回首页也不覆盖新标题且不卡 loading
        final staleEmptyList = Completer<List<SessionSummaryVm>>();
        gw.listSessionsQueue.add(staleEmptyList);
        final secondLoad = stage.loadSessions();
        expect(stage.loading, isTrue);

        await stage.renameSession(created.id, '竞态重命名剧目');
        staleEmptyList.complete(const <SessionSummaryVm>[]);
        await secondLoad;
        expect(stage.activeStage?.session.id, created.id);
        expect(stage.activeStage?.session.title, '竞态重命名剧目');
        expect(
          stage.sessions.firstWhere((s) => s.id == created.id).title,
          '竞态重命名剧目',
        );
        expect(stage.loading, isFalse);
      },
    );

    testWidgets(
      '首页点击卡片立即显示顶部进度条，且 _switchStage 不等待慢 listSessions() 即可立即交互',
      (tester) async {
        tester.view.physicalSize = const Size(390, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Wave12FastOpenGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: false));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);
        expect(find.byKey(const Key('vela_landing_loading_bar')), findsNothing);

        // 挂起 loadSession 与 listSessions，验证点击卡片立刻出现进度条
        final loadGate = Completer<void>();
        final listGate = Completer<void>();
        gw.loadSessionGate = loadGate;
        gw.listSessionsGate = listGate;

        await tester.tap(
          find.byKey(const Key('vela_recent_session_sess_wugang_1')),
        );
        await tester.pump();
        expect(
          find.byKey(const Key('vela_landing_loading_bar')),
          findsOneWidget,
        );

        // loadSession 完成而 listSessions 依然卡住 -> 必须立即进舞台并释放交互锁
        loadGate.complete();
        gw.loadSessionGate = null;
        await tester.pump();
        await tester.pump();

        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        expect(stagePage.stageController.isSwitchingSession, isFalse);
        expect(stagePage.stageController.loading, isFalse);
        expect(find.byKey(const Key('vela_stage_input_field')), findsOneWidget);

        // listSessions 仍未返回，但用户可立刻输入并发送消息
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '进局即刻交互测试',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        expect(gw.sendCount, 1);

        listGate.complete();
        gw.listSessionsGate = null;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Wave 12B · 开发者诊断排障导出与单条复制', () {
    test('formatDevLogsForExport 完整输出 endpoint、HTTP 400、request_id 与长 JSON', () {
      final largePayload = jsonEncode(<String, Object?>{
        'endpoint': 'https://api.example.com/v1/chat/completions',
        'request_id': 'req_9876543210',
        'status': 400,
        'error': {'message': 'invalid max_tokens', 'type': 'invalid_request'},
        'body_padding': List<String>.filled(400, 'payload_segment_value'),
      });
      final entries = <DevLogEntryVm>[
        const DevLogEntryVm(
          id: 1,
          timestampMs: 1700000001000,
          category: DevLogCategoryVm.system,
          level: DevLogLevelVm.info,
          traceId: 'trace-old',
          summary: '较早的系统事件',
        ),
        DevLogEntryVm(
          id: 2,
          timestampMs: 1700000002000,
          category: DevLogCategoryVm.llm,
          level: DevLogLevelVm.error,
          traceId: 'trace-400',
          durationMs: 1068,
          summary: 'LLM 请求失败 HTTP 400',
          details: largePayload,
        ),
      ];
      const snapshot = DiagnosticsSnapshot(
        schemaVersion: 4,
        safeMode: false,
        activeTasks: <sdk.ActiveTask>[],
        providerSummary: <sdk.ProviderSummary>[],
        recentLogs: <sdk.DevLogEntry>[],
        lastCrashLog: null,
      );

      final text = formatDevLogsForExport(
        entries,
        snapshot: snapshot,
        categoryFilter: DevLogCategoryVm.llm,
        levelFilter: DevLogLevelVm.error,
      );

      expect(text, contains('schemaVersion=4'));
      expect(text, contains('safeMode=false'));
      expect(text, contains('activeTasks=none'));
      expect(text, contains('hasCrash=false'));
      expect(text, contains('filter=category=llm level=error'));
      expect(text, contains('LLM 请求失败 HTTP 400'));
      expect(text, contains('#trace-400'));
      expect(text, contains('(1068ms)'));
      expect(text, contains('https://api.example.com/v1/chat/completions'));
      expect(text, contains('req_9876543210'));
      expect(text, contains(largePayload));
      expect(text, isNot(contains('[已隐藏]')));
      // 时间倒序：新日志在前，旧日志在后
      expect(text.indexOf('#trace-400'), lessThan(text.indexOf('#trace-old')));
    });

    testWidgets(
      '390x780 窄屏零溢出：一键复制完整排障日志、单条复制、展开 20KB 详情滚动与空态回退',
      (tester) async {
        tester.view.physicalSize = const Size(390, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        String? copiedClipboard;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                final args = call.arguments as Map<Object?, Object?>;
                copiedClipboard = args['text'] as String?;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final bigDetails = List<String>.generate(
          260,
          (i) =>
              'line_$i: {"endpoint":"https://api.example.com/v1/chat/completions","request_id":"req_400_id","status":400}',
        ).join('\n');
        expect(bigDetails.length, greaterThan(20000));

        final gw = _Wave12DevLogGateway(<DevLogEntryVm>[
          DevLogEntryVm(
            id: 11,
            timestampMs: 1700000005000,
            category: DevLogCategoryVm.llm,
            level: DevLogLevelVm.error,
            traceId: 'trace-http400',
            durationMs: 1068,
            summary: '上游返回 HTTP 400',
            details: bigDetails,
          ),
          const DevLogEntryVm(
            id: 10,
            timestampMs: 1700000001000,
            category: DevLogCategoryVm.cognition,
            level: DevLogLevelVm.warn,
            traceId: 'trace-recall',
            durationMs: 42,
            summary: '重排端点连接失败',
            details: 'POST https://rerank.example.com/v1/rerank -> timeout',
          ),
        ]);
        final shell = AppShellController(gateway: gw);
        final settings = SettingsController(gateway: gw, shell: shell);
        addTearDown(() async {
          settings.dispose();
          shell.dispose();
          await gw.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildVelaThemeData(VelaTheme.stageLight),
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  key: const Key('open_devlog_narrow_btn'),
                  onPressed: () => showDevDiagnosticsSheet(
                    context,
                    settingsController: settings,
                  ),
                  child: const Text('打开诊断'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_devlog_narrow_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('复制排障日志'), findsOneWidget);

        // 展开 20KB 详情不溢出，并拖动验证内部滚动视图正常滚动
        await tester.tap(find.byKey(const Key('vela_devlog_item_11')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final detailScrollFinder = find.byKey(
          const Key('vela_devlog_detail_scroll_11'),
        );
        expect(detailScrollFinder, findsOneWidget);
        final detailScrollable = tester.state<ScrollableState>(
          find
              .descendant(
                of: detailScrollFinder,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(detailScrollable.position.pixels, 0.0);
        expect(detailScrollable.position.maxScrollExtent, greaterThan(0));
        await tester.drag(detailScrollFinder, const Offset(0, -240));
        await tester.pumpAndSettle();
        expect(detailScrollable.position.pixels, greaterThan(0));
        expect(tester.takeException(), isNull);

        // 单条一键复制：完整保留 URL、HTTP 400 与 20KB 详情
        await tester.tap(find.byKey(const Key('vela_devlog_copy_item_11')));
        await tester.pumpAndSettle();
        expect(copiedClipboard, isNotNull);
        expect(copiedClipboard, contains('上游返回 HTTP 400'));
        expect(copiedClipboard, contains('#trace-http400'));
        expect(copiedClipboard, contains('(1068ms)'));
        expect(
          copiedClipboard,
          contains('https://api.example.com/v1/chat/completions'),
        );
        expect(copiedClipboard, contains('req_400_id'));
        expect(copiedClipboard, contains('line_259:'));
        expect(shell.statusToast, '已复制该条日志');

        // 底部「复制排障日志」：复制完整列表 + 环境头
        copiedClipboard = null;
        await tester.tap(find.byKey(const Key('vela_devlog_copy_btn')));
        await tester.pumpAndSettle();
        expect(copiedClipboard, isNotNull);
        expect(copiedClipboard, contains('schemaVersion=9'));
        expect(copiedClipboard, contains('上游返回 HTTP 400'));
        expect(copiedClipboard, contains('重排端点连接失败'));
        expect(
          copiedClipboard,
          contains('https://rerank.example.com/v1/rerank'),
        );
        expect(copiedClipboard, contains('line_259:'));
        expect(shell.statusToast, '已复制排障日志（2 条）');

        // 清空后点击复制回退到 diagnosticSummary JSON
        await tester.tap(find.byKey(const Key('vela_devlog_clear_btn')));
        await tester.pumpAndSettle();
        copiedClipboard = null;
        await tester.tap(find.byKey(const Key('vela_devlog_copy_btn')));
        await tester.pumpAndSettle();
        expect(copiedClipboard, isNotNull);
        final fallback = jsonDecode(copiedClipboard!) as Map<String, dynamic>;
        expect(fallback['schemaVersion'], 9);
        expect(fallback.containsKey('recentLogs'), isTrue);
        expect(shell.statusToast, '已复制脱敏诊断摘要');
        expect(tester.takeException(), isNull);

        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets(
      '诊断复制快照一致性：limit=500、加载中禁用复制、异步 snapshot 期间切筛选仍复制点击瞬间同源快照',
      (tester) async {
        tester.view.physicalSize = const Size(390, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        String? copiedClipboard;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                final args = call.arguments as Map<Object?, Object?>;
                copiedClipboard = args['text'] as String?;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final allEntries = <DevLogEntryVm>[
          const DevLogEntryVm(
            id: 21,
            timestampMs: 1700000010000,
            category: DevLogCategoryVm.llm,
            level: DevLogLevelVm.error,
            traceId: 'trace-llm-429',
            durationMs: 880,
            summary: 'LLM 限流 HTTP 429',
            details: 'POST https://llm.example.com/v1/chat -> 429',
          ),
          const DevLogEntryVm(
            id: 22,
            timestampMs: 1700000009000,
            category: DevLogCategoryVm.media,
            level: DevLogLevelVm.warn,
            traceId: 'trace-media-tts',
            durationMs: 320,
            summary: 'TTS 合成超时',
            details: 'POST https://tts.example.com/v1/speech -> timeout',
          ),
        ];

        final gw = _Wave12DevLogGateway(allEntries)
          ..listLogsGate = Completer<List<DevLogEntryVm>>();
        final shell = AppShellController(gateway: gw);
        final settings = SettingsController(gateway: gw, shell: shell);
        addTearDown(() async {
          settings.dispose();
          shell.dispose();
          await gw.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildVelaThemeData(VelaTheme.stageLight),
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  key: const Key('open_devlog_snapshot_btn'),
                  onPressed: () => showDevDiagnosticsSheet(
                    context,
                    settingsController: settings,
                  ),
                  child: const Text('打开诊断'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_devlog_snapshot_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // 1. 加载态禁用「复制排障日志」按钮且请求 limit == 500
        expect(gw.lastLimit, 500);
        final loadingCopyBtn = tester.widget<VelaPillButton>(
          find.byKey(const Key('vela_devlog_copy_btn')),
        );
        expect(loadingCopyBtn.onPressed, isNull);
        await tester.tap(find.byKey(const Key('vela_devlog_copy_btn')));
        await tester.pump();
        expect(gw.snapshotCallCount, 0);
        expect(copiedClipboard, isNull);

        // 2. 完成首次加载，切换到 LLM 分类（仅 1 条）
        gw.listLogsGate!.complete(allEntries);
        gw.listLogsGate = null;
        await tester.pumpAndSettle();

        final readyCopyBtn = tester.widget<VelaPillButton>(
          find.byKey(const Key('vela_devlog_copy_btn')),
        );
        expect(readyCopyBtn.onPressed, isNotNull);

        await tester.tap(find.byKey(const Key('vela_devlog_cat_llm')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_devlog_item_21')), findsOneWidget);
        expect(find.byKey(const Key('vela_devlog_item_22')), findsNothing);

        // 3. 挂起 diagnosticsSnapshot，点击复制后立即切换筛选到 media
        final snapshotGate = Completer<DiagnosticsSnapshot>();
        gw.snapshotGate = snapshotGate;

        await tester.tap(find.byKey(const Key('vela_devlog_copy_btn')));
        await tester.pump();
        expect(gw.snapshotCallCount, 1);

        await tester.tap(find.byKey(const Key('vela_devlog_cat_media')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_devlog_item_21')), findsNothing);
        expect(find.byKey(const Key('vela_devlog_item_22')), findsOneWidget);

        // 4. diagnosticsSnapshot 返回后，剪贴板内容仍必须是点击瞬间的 LLM 同源快照
        snapshotGate.complete(
          const DiagnosticsSnapshot(
            schemaVersion: 4,
            safeMode: false,
            activeTasks: <sdk.ActiveTask>[],
            providerSummary: <sdk.ProviderSummary>[],
            recentLogs: <sdk.DevLogEntry>[],
            lastCrashLog: null,
          ),
        );
        gw.snapshotGate = null;
        await tester.pumpAndSettle();

        expect(copiedClipboard, isNotNull);
        expect(copiedClipboard, contains('filter=category=llm'));
        expect(copiedClipboard, isNot(contains('category=media')));
        expect(copiedClipboard, contains('count=1'));
        expect(copiedClipboard, contains('LLM 限流 HTTP 429'));
        expect(copiedClipboard, contains('#trace-llm-429'));
        expect(copiedClipboard, isNot(contains('TTS 合成超时')));
        expect(copiedClipboard, isNot(contains('#trace-media-tts')));
        expect(shell.statusToast, '已复制排障日志（1 条）');
        expect(tester.takeException(), isNull);

        // 5. 切换筛选查询失败后禁用复制，绝不把旧条目误标为失败筛选范围
        copiedClipboard = null;
        gw.failListLogs = true;
        await tester.tap(find.byKey(const Key('vela_devlog_cat_llm')));
        await tester.pumpAndSettle();
        final errCopyBtn = tester.widget<VelaPillButton>(
          find.byKey(const Key('vela_devlog_copy_btn')),
        );
        expect(errCopyBtn.onPressed, isNull);
        await tester.tap(find.byKey(const Key('vela_devlog_copy_btn')));
        await tester.pump();
        expect(copiedClipboard, isNull);
        gw.failListLogs = false;

        await tester.pump(const Duration(seconds: 4));
      },
    );

    test(
      '切局等待期间与主动退出时立即作废旧列表请求，不会被迟到列表退回首页或重开剧目',
      () async {
        final gw = _Wave12FastOpenGateway();
        final shell = AppShellController(gateway: gw);
        final stage = StageSessionController(gateway: gw, shell: shell);
        addTearDown(() async {
          stage.dispose();
          shell.dispose();
          await gw.dispose();
        });

        final existing = await gw.listSessions();
        expect(existing, isNotEmpty);
        final firstId = existing.first.id;
        final secondId = existing.length > 1 ? existing[1].id : firstId;

        // 先进入一个活跃剧目，确保旧空列表如果不被作废就会命中 _activeStage != null 并触发退回首页
        await stage.openSession(firstId);
        expect(stage.activeStage?.session.id, firstId);

        // 场景 A：loadSessions() 挂起期间开始 openSession（挂起 loadSession），旧空列表返回不能取消当前切局
        final staleEmpty = Completer<List<SessionSummaryVm>>();
        gw.listSessionsQueue.add(staleEmpty);
        final loadFuture = stage.loadSessions();
        await Future<void>.delayed(Duration.zero);

        final openGate = Completer<void>();
        gw.loadSessionGate = openGate;
        final openFuture = stage.openSession(secondId);
        await Future<void>.delayed(Duration.zero);
        expect(stage.isSwitchingSession, isTrue);

        staleEmpty.complete(const <SessionSummaryVm>[]);
        await loadFuture;
        expect(stage.isSwitchingSession, isTrue);
        expect(stage.activeStage?.session.id, firstId);

        openGate.complete();
        gw.loadSessionGate = null;
        await openFuture;
        expect(stage.activeStage?.session.id, secondId);

        // 场景 B：loadSessions(openLatest: true) 挂起期间用户主动退出，迟到列表不能重新打开剧目
        final staleLatest = Completer<List<SessionSummaryVm>>();
        gw.listSessionsQueue.add(staleLatest);
        final reopenFuture = stage.loadSessions(openLatest: true);
        await Future<void>.delayed(Duration.zero);

        stage.leaveStage();
        expect(stage.activeStage, isNull);

        staleLatest.complete(existing);
        await reopenFuture;
        expect(stage.activeStage, isNull);
      },
    );
  });
}
