import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/design/design.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'design/test_helpers.dart';

class _Pack1TestGateway extends DemoVelariaGateway {
  _Pack1TestGateway({
    this.chronicleStatusByPassage = const <String, String>{},
    this.chronicleErrorByPassage = const <String, String>{},
    this.tailFinishReason,
    this.initialAutoExtractMemory = true,
  });

  final Map<String, String> chronicleStatusByPassage;
  final Map<String, String> chronicleErrorByPassage;
  final FinishReasonKind? tailFinishReason;
  final bool initialAutoExtractMemory;

  final StreamController<GatewayBackgroundEvent> customEvents =
      StreamController<GatewayBackgroundEvent>.broadcast();

  final List<({String sessionId, bool retryPendingUser, String? previewId})>
  nextTurnCalls =
      <({String sessionId, bool retryPendingUser, String? previewId})>[];
  final List<
    ({
      String sessionId,
      String text,
      String? outcomeBrief,
      String? previewId,
      sdk.DirectorBriefPatch? briefOverride,
      bool hasScenarioMutation,
    })
  >
  sendCalls =
      <
        ({
          String sessionId,
          String text,
          String? outcomeBrief,
          String? previewId,
          sdk.DirectorBriefPatch? briefOverride,
          bool hasScenarioMutation,
        })
      >[];
  final List<({String sessionId, String? guidance})> regenerateCalls =
      <({String sessionId, String? guidance})>[];
  final List<({String sessionId, String nodeId, bool force})> backfillCalls =
      <({String sessionId, String nodeId, bool force})>[];
  final List<
    ({
      String? content,
      String? guidance,
      bool regenerate,
      bool retryPendingUser,
      String? avoidSummary,
    })
  >
  previewCalls =
      <
        ({
          String? content,
          String? guidance,
          bool regenerate,
          bool retryPendingUser,
          String? avoidSummary,
        })
      >[];
  final List<({String sessionId, String? previewId})> discardPreviewCalls =
      <({String sessionId, String? previewId})>[];

  int loadSessionCalls = 0;
  int starMapCalls = 0;
  Object? nextPreviewFailure;
  Object? nextBackfillFailure;
  Completer<void>? previewGate;
  Completer<void>? sendGate;
  Completer<sdk.NodeMeta>? backfillGate;
  final Map<String, Completer<sdk.NodeMeta>> backfillGatesByNode =
      <String, Completer<sdk.NodeMeta>>{};
  final Map<String, Object> backfillFailuresByNode = <String, Object>{};
  final Map<String, String> persistedStatusOverride = <String, String>{};
  final Map<String, String?> persistedErrorOverride = <String, String?>{};
  List<sdk.ActiveTask> activeTasksOverride = const <sdk.ActiveTask>[];

  @override
  Stream<GatewayBackgroundEvent> get backgroundEvents => customEvents.stream;

  @override
  Future<List<sdk.ActiveTask>> listActiveTasks() async => activeTasksOverride;

  @override
  Future<void> dispose() async {
    await customEvents.close();
    await super.dispose();
  }

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    loadSessionCalls += 1;
    final base = await super.loadSession(sessionId);
    final passages = base.passages
        .asMap()
        .entries
        .map((entry) {
          final idx = entry.key;
          var p = entry.value;
          final status =
              persistedStatusOverride[p.id] ?? chronicleStatusByPassage[p.id];
          final hasErrOverride = persistedErrorOverride.containsKey(p.id);
          final err = hasErrOverride
              ? persistedErrorOverride[p.id]
              : chronicleErrorByPassage[p.id];
          if (status != null || err != null) {
            final baseEvo = p.evolution ?? const EvolutionSummaryVm();
            p = p.copyWith(
              chronicleStatus: status ?? p.chronicleStatus,
              evolution: baseEvo.copyWith(
                chronicleStatus: status ?? baseEvo.chronicleStatus,
                chronicleError: err,
                clearChronicleError: err == null,
              ),
            );
          }
          if (tailFinishReason != null && idx == base.passages.length - 1) {
            p = p.copyWith(finishReason: tailFinishReason);
          }
          return p;
        })
        .toList(growable: false);
    return base.copyWith(
      autoExtractMemory: initialAutoExtractMemory,
      passages: passages,
    );
  }

  @override
  Future<StarMapProjectionVm> queryStarMap(
    String sessionId, {
    required bool strict,
    int? maxDepth,
    String? viewerEntityId,
  }) {
    starMapCalls += 1;
    return super.queryStarMap(
      sessionId,
      strict: strict,
      maxDepth: maxDepth,
      viewerEntityId: viewerEntityId,
    );
  }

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
    sendCalls.add((
      sessionId: sessionId,
      text: text,
      outcomeBrief: outcomeBrief,
      previewId: directorPreviewId,
      briefOverride: directorBriefOverride,
      hasScenarioMutation:
          prePatch != null || scenarioKvPatch.isNotEmpty || skipReply,
    ));
    final gate = sendGate;
    sendGate = null;
    if (gate != null) {
      await gate.future;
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

  @override
  Future<StageStateVm> nextTurn(
    String sessionId, {
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    bool retryPendingUser = false,
    StageStreamCallback? onStream,
  }) {
    nextTurnCalls.add((
      sessionId: sessionId,
      retryPendingUser: retryPendingUser,
      previewId: directorPreviewId,
    ));
    return super.nextTurn(
      sessionId,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      retryPendingUser: retryPendingUser,
      onStream: onStream,
    );
  }

  @override
  Future<StageStateVm> regenerateLast(
    String sessionId, {
    String? guidance,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) {
    regenerateCalls.add((sessionId: sessionId, guidance: guidance));
    return super.regenerateLast(
      sessionId,
      guidance: guidance,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      onStream: onStream,
    );
  }

  @override
  Future<sdk.DirectorPreviewResult> previewDirector(
    String sessionId, {
    String? content,
    String? guidance,
    String? profileId,
    bool regenerate = false,
    bool retryPendingUser = false,
    String? avoidSummary,
  }) async {
    previewCalls.add((
      content: content,
      guidance: guidance,
      regenerate: regenerate,
      retryPendingUser: retryPendingUser,
      avoidSummary: avoidSummary,
    ));
    final gate = previewGate;
    previewGate = null;
    if (gate != null) {
      await gate.future;
    }
    final err = nextPreviewFailure;
    if (err != null) {
      nextPreviewFailure = null;
      throw err;
    }
    return super.previewDirector(
      sessionId,
      content: content,
      guidance: guidance,
      profileId: profileId,
      regenerate: regenerate,
      retryPendingUser: retryPendingUser,
      avoidSummary: avoidSummary,
    );
  }

  @override
  Future<bool> discardDirectorPreview(
    String sessionId, {
    String? previewId,
  }) {
    discardPreviewCalls.add((sessionId: sessionId, previewId: previewId));
    return super.discardDirectorPreview(sessionId, previewId: previewId);
  }

  @override
  Future<sdk.NodeMeta> backfillChronicle(
    String sessionId,
    String nodeId, {
    bool force = false,
  }) async {
    backfillCalls.add((sessionId: sessionId, nodeId: nodeId, force: force));
    final nodeErr = backfillFailuresByNode.remove(nodeId);
    if (nodeErr != null) {
      throw nodeErr;
    }
    final err = nextBackfillFailure;
    if (err != null) {
      nextBackfillFailure = null;
      throw err;
    }
    final nodeGate = backfillGatesByNode.remove(nodeId);
    if (nodeGate != null) {
      final meta = await nodeGate.future;
      persistedStatusOverride[nodeId] = meta.chronicleStatus ?? 'done';
      persistedErrorOverride[nodeId] = meta.chronicleError;
      return meta;
    }
    final gate = backfillGate;
    if (gate != null) {
      backfillGate = null;
      final meta = await gate.future;
      persistedStatusOverride[nodeId] = meta.chronicleStatus ?? 'done';
      persistedErrorOverride[nodeId] = meta.chronicleError;
      return meta;
    }
    persistedStatusOverride[nodeId] = 'done';
    persistedErrorOverride[nodeId] = null;
    return super.backfillChronicle(sessionId, nodeId, force: force);
  }
}

void main() {
  group('包 1 前端：报错格式化、失败恢复、残缺重刷、导演预审保稿与史官闭环', () {
    test('formatVelariaError 完整消费结构化 ApiError 字段并输出简洁中文', () {
      expect(
        formatVelariaError(
          const sdk.ApiFailure(
            sdk.ApiError(
              code: 'provider.rate_limit',
              httpStatus: 429,
              retryAfterMs: 4200,
              message: 'Too many requests from upstream',
            ),
          ),
        ),
        '请求受限 (429) · 约 5 秒后重试',
      );
      expect(
        formatVelariaError(
          const AcceptedMessageFailure(
            sdk.ApiFailure(
              sdk.ApiError(
                code: 'provider.uncertain',
                httpStatus: 503,
                message: 'Service Unavailable',
              ),
            ),
            userReverted: true,
          ),
        ),
        '服务暂不可用 (503)',
      );
      expect(
        formatVelariaError(
          const sdk.ApiFailure(
            sdk.ApiError(
              code: 'provider.quota',
              message: 'insufficient_quota',
            ),
          ),
        ),
        '额度不足',
      );
      expect(
        formatVelariaError(
          const sdk.ApiFailure(
            sdk.ApiError(
              code: 'provider.auth',
              httpStatus: 401,
              message: 'Invalid API key',
            ),
          ),
        ),
        '鉴权失败 (401)',
      );
      expect(
        formatVelariaError(
          const sdk.ApiFailure(
            sdk.ApiError(
              code: 'provider.content_filter',
              message: 'blocked',
            ),
          ),
        ),
        '服务商拦截',
      );
      expect(
        formatVelariaError(
          const sdk.ApiFailure(
            sdk.ApiError(
              code: 'provider.uncertain',
              message: '模型服务暂时没有响应。',
            ),
          ),
        ),
        '响应超时',
      );
    });

    testWidgets(
      '1. userReverted 不吞真实报错：原稿退回输入框 + 持久失败轻条展示并支持原地重试与关闭',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack1TestGateway();
        addTearDown(gw.dispose);
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        gw.nextSendFailure = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'provider.rate_limit',
            httpStatus: 429,
            retryAfterMs: 5000,
            message: '模型服务请求过于频繁，请稍后重试。',
          ),
        );

        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '我把账本推到灯光下。',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();

        // 原文退回输入框，且输入舱上方保留真实错误轻条（绝不吞掉 429）
        final field = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(field.controller?.text, '我把账本推到灯光下。');
        expect(
          find.byKey(const Key('vela_stage_turn_failure_bar')),
          findsOneWidget,
        );
        expect(
          find.text('请求受限 (429) · 约 5 秒后重试'),
          findsOneWidget,
        );

        // 点击「重试」直接重发输入框内容，失败轻条自动消退
        await tester.tap(find.byKey(const Key('vela_stage_failure_retry_btn')));
        await tester.pumpAndSettle();

        expect(gw.sendCalls.length, 2);
        expect(gw.sendCalls.last.text, '我把账本推到灯光下。');
        expect(
          find.byKey(const Key('vela_stage_turn_failure_bar')),
          findsNothing,
        );

        // 再次触发失败，点击关闭 × 消退轻条
        gw.nextSendFailure = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'provider.uncertain',
            httpStatus: 503,
            message: '模型服务未完成这次请求。',
          ),
        );
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '再次敲门。',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();
        expect(find.text('服务暂不可用 (503)'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('vela_stage_failure_dismiss_btn')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_stage_turn_failure_bar')),
          findsNothing,
        );
      },
    );

    testWidgets(
      '2. 玩家末楼保留失败原因：让 AI 回复与合并发送传 retryPendingUser: true，常规续一轮保持 false',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack1TestGateway()..revertOnSendFailure = false;
        addTearDown(gw.dispose);
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 常规输入舱「续一轮」保持 retryPendingUser: false
        await tester.tap(find.byKey(const Key('vela_stage_next_turn_btn')));
        await tester.pumpAndSettle();
        expect(gw.nextTurnCalls.length, 1);
        expect(gw.nextTurnCalls.last.retryPendingUser, isFalse);

        // 场景 A1：玩家末楼已保留 + 失败原因内联展示 + 点「让 AI 回复」传 retryPendingUser: true
        gw.nextSendFailure = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'provider.uncertain',
            httpStatus: 503,
            message: '模型服务未完成这次请求。',
          ),
        );
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '推开半掩的木门。',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_stage_pending_user_bar')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_stage_pending_user_error')),
          findsOneWidget,
        );
        expect(find.text('服务暂不可用 (503)'), findsOneWidget);

        await tester.tap(find.byKey(const Key('vela_stage_retry_reply_btn')));
        await tester.pumpAndSettle();
        expect(gw.nextTurnCalls.length, 2);
        expect(gw.nextTurnCalls.last.retryPendingUser, isTrue);

        // 场景 A2：玩家末楼保留 + 「合并发送」同样传 retryPendingUser: true
        gw.nextSendFailure = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'provider.rate_limit',
            httpStatus: 429,
            message: '限流',
          ),
        );
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '先环顾四周。',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();
        expect(find.text('请求受限 (429)'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '再低声发问。',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_stage_merge_send_btn')));
        await tester.pumpAndSettle();
        expect(gw.nextTurnCalls.length, 3);
        expect(gw.nextTurnCalls.last.retryPendingUser, isTrue);
      },
    );

    testWidgets(
      '3. 残缺末楼（cancelled / contentFilter / other）展示内联「重刷」动作并直调重刷，非末楼不显示',
      (tester) async {
        var rerolledCancelled = 0;
        var rerolledFilter = 0;
        var rerolledOther = 0;

        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: ListView(
                children: <Widget>[
                  StoryPassageTile(
                    id: 'p_cancel_mid',
                    kind: StoryPassageKind.dialogue,
                    speakerName: '沈清梧',
                    content: '非末楼被停止的段落。',
                    finishReason: FinishReasonKind.cancelled,
                    isLastPassage: false,
                    onReroll: () => rerolledCancelled += 1,
                  ),
                  StoryPassageTile(
                    id: 'p_cancel_last',
                    kind: StoryPassageKind.dialogue,
                    speakerName: '沈清梧',
                    content: '末楼已停止的段落。',
                    finishReason: FinishReasonKind.cancelled,
                    isLastPassage: true,
                    onReroll: () => rerolledCancelled += 1,
                  ),
                  StoryPassageTile(
                    id: 'p_filter_last',
                    kind: StoryPassageKind.narration,
                    content: '末楼被服务商拦截的段落。',
                    finishReason: FinishReasonKind.contentFilter,
                    isLastPassage: true,
                    onReroll: () => rerolledFilter += 1,
                  ),
                  StoryPassageTile(
                    id: 'p_other_last',
                    kind: StoryPassageKind.narration,
                    content: '末楼非正常结束的段落。',
                    finishReason: FinishReasonKind.other,
                    isLastPassage: true,
                    onReroll: () => rerolledOther += 1,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_finish_reroll_p_cancel_mid')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_finish_reroll_p_cancel_last')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_finish_reroll_p_filter_last')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_finish_reroll_p_other_last')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('vela_finish_reroll_p_cancel_last')),
        );
        await tester.tap(
          find.byKey(const Key('vela_finish_reroll_p_filter_last')),
        );
        await tester.tap(
          find.byKey(const Key('vela_finish_reroll_p_other_last')),
        );
        await tester.pump();
        expect(rerolledCancelled, 1);
        expect(rerolledFilter, 1);
        expect(rerolledOther, 1);

        // 全链路舞台：末楼 contentFilter 点内联「重刷」直接触发 regenerateLast
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack1TestGateway(
          tailFinishReason: FinishReasonKind.contentFilter,
        );
        addTearDown(gw.dispose);
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final streamScroll = find
            .descendant(
              of: find.byKey(const Key('vela_stage_reading_stream')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_finish_reroll_p_4')),
          260,
          scrollable: streamScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_finish_reroll_p_4')));
        await tester.pumpAndSettle();
        expect(gw.regenerateCalls.length, 1);
      },
    );

    testWidgets(
      '4. 导演预审首次失败可重试或跳过直拍，「换一版」失败保留旧稿与手改戏眼/裁定草稿并可重试',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack1TestGateway();
        addTearDown(gw.dispose);
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableDirector: true),
        );
        await gw.updateStageToggles(
          'sess_wugang_1',
          enableDirector: true,
          directorPreview: true,
        );
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 4A. 首次预审失败：保留失败态卡片 + 错误原因 + 重试预审 / 跳过预审直接开拍 / 取消
        gw.nextPreviewFailure = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'provider.rate_limit',
            httpStatus: 429,
            retryAfterMs: 3000,
            message: 'Too many requests',
          ),
        );
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '我推开木窗俯瞰码头。',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_director_preview_error')),
          findsOneWidget,
        );
        expect(find.text('请求受限 (429) · 约 3 秒后重试'), findsOneWidget);
        expect(
          find.byKey(const Key('vela_director_preview_retry_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_director_preview_skip_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_director_preview_cancel_error')),
          findsOneWidget,
        );

        // 点击「重试预审」成功加载台本卡
        await tester.tap(
          find.byKey(const Key('vela_director_preview_retry_btn')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_director_preview_card')),
          findsOneWidget,
        );

        // 4B. 玩家手改「戏眼 / 裁定」草稿后点「换一版」失败：旧台本与手改草稿完好保留，底部显示轻红字错误 + 重试
        await tester.enterText(
          find.byKey(const Key('vela_director_preview_focus_input')),
          '我亲手改写的戏眼草稿',
        );
        await tester.enterText(
          find.byKey(const Key('vela_director_preview_adjudication_input')),
          '我亲手改写的裁定草稿',
        );
        await tester.pump();

        gw.nextPreviewFailure = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'provider.uncertain',
            httpStatus: 503,
            message: 'unavailable',
          ),
        );
        await tester.tap(
          find.byKey(const Key('vela_director_preview_reroll_btn')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_director_preview_card')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_director_preview_reroll_error')),
          findsOneWidget,
        );
        expect(find.text('服务暂不可用 (503)'), findsOneWidget);
        expect(
          tester
              .widget<TextField>(
                find.byKey(const Key('vela_director_preview_focus_input')),
              )
              .controller
              ?.text,
          '我亲手改写的戏眼草稿',
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(
                  const Key('vela_director_preview_adjudication_input'),
                ),
              )
              .controller
              ?.text,
          '我亲手改写的裁定草稿',
        );

        // 点击底部「重试」成功换一版
        await tester.tap(
          find.byKey(const Key('vela_director_preview_reroll_retry_btn')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_director_preview_reroll_error')),
          findsNothing,
        );
        expect(find.text('顺势转折'), findsOneWidget);

        // 取消旧预审，再次触发首次预审失败并点击「跳过预审直接开拍」
        await tester.tap(
          find.byKey(const Key('vela_director_preview_cancel_btn')),
        );
        await tester.pumpAndSettle();

        gw.nextPreviewFailure = const sdk.ApiFailure(
          sdk.ApiError(code: 'provider.uncertain', message: '模型服务暂时没有响应。'),
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_director_preview_error')),
          findsOneWidget,
        );
        expect(find.text('响应超时'), findsOneWidget);

        final sendsBeforeSkip = gw.sendCalls.length;
        await tester.tap(
          find.byKey(const Key('vela_director_preview_skip_btn')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_director_preview_error')),
          findsNothing,
        );
        expect(gw.sendCalls.length, sendsBeforeSkip + 1);
        expect(gw.sendCalls.last.previewId, isNull);
        expect(gw.sendCalls.last.text, '我推开木窗俯瞰码头。');
      },
    );

    testWidgets(
      '5. 史官全链路：node_evolving 脉冲态、单楼失败胶囊一键重试、记忆演化常驻重抽(force: true)+保留原记录、幕后抽屉按需全部补抽',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack1TestGateway(
          chronicleStatusByPassage: const <String, String>{
            'p_2': 'stale',
            'p_4': 'failed',
          },
          chronicleErrorByPassage: const <String, String>{
            'p_4': '请求受限 (429)',
          },
          initialAutoExtractMemory: false,
        );
        addTearDown(gw.dispose);
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableSilentHistorian: true),
        );
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        final sc = stagePage.stageController;

        // 5A. node_evolving -> 对应楼层微标呈脉冲运行态；node_evolved 后移除
        gw.customEvents.add(
          const GatewayBackgroundEvent(
            kind: 'node_evolving',
            sessionId: 'sess_wugang_1',
            nodeId: 'p_4',
          ),
        );
        await tester.pump(const Duration(milliseconds: 80));
        expect(sc.isNodeEvolving('p_4'), isTrue);

        final streamScroll = find
            .descendant(
              of: find.byKey(const Key('vela_stage_reading_stream')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_evolution_glyph_p_4')),
          260,
          scrollable: streamScroll,
        );
        await tester.pump(const Duration(milliseconds: 80));
        expect(
          find.byKey(const Key('vela_evolution_evolving_dot')),
          findsOneWidget,
        );

        // 打开侧抽屉期间正在抽取 -> 显示「史官抽取中…」并禁用按钮防连点
        await tester.tap(find.byKey(const Key('vela_evolution_glyph_p_4')));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(VelaL10n.stage.chronicleEvolving), findsWidgets);
        final disabledBtn = tester.widget<VelaPillButton>(
          find.byKey(const Key('vela_backfill_chronicle_p_4')),
        );
        expect(disabledBtn.onPressed, isNull);

        // 关闭侧抽屉，发送 evolution_failed 结束抽取态
        await tester.tapAt(const Offset(40, 40));
        await tester.pump(const Duration(milliseconds: 300));
        gw.customEvents.add(
          const GatewayBackgroundEvent(
            kind: 'evolution_failed',
            sessionId: 'sess_wugang_1',
            nodeId: 'p_4',
            error: sdk.ApiError(
              code: 'provider.rate_limit',
              httpStatus: 429,
              message: '限流',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(sc.isNodeEvolving('p_4'), isFalse);

        // 5B. 单楼失败一眼可见「史官失败 · 重试」胶囊，点击直接触发补抽（force: false）
        final retryPill = find.byKey(
          const Key('vela_chronicle_retry_pill_p_4'),
        );
        expect(retryPill, findsOneWidget);
        expect(find.text('史官失败 · 重试'), findsOneWidget);
        await tester.tap(retryPill);
        await tester.pumpAndSettle();
        expect(gw.backfillCalls.length, 1);
        expect(gw.backfillCalls.last.nodeId, 'p_4');
        expect(gw.backfillCalls.last.force, isFalse);
        expect(retryPill, findsNothing);

        // 5C. 关了自动史官 + done 楼层：打开「记忆演化」侧抽屉常驻「重新抽取」（force: true）
        await tester.tap(find.byKey(const Key('vela_evolution_glyph_p_4')));
        await tester.pumpAndSettle();
        expect(find.text(VelaL10n.stage.chronicleDone), findsOneWidget);
        expect(find.text(VelaL10n.stage.reextractChronicle), findsOneWidget);

        // 重抽失败 -> 保留原 done 状态与记录，同时展示「上次重抽失败：…（已保留原记录）」
        gw.nextBackfillFailure = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'provider.uncertain',
            httpStatus: 503,
            message: 'Service Unavailable',
          ),
        );
        await tester.tap(find.byKey(const Key('vela_backfill_chronicle_p_4')));
        await tester.pumpAndSettle();
        expect(gw.backfillCalls.length, 2);
        expect(gw.backfillCalls.last.nodeId, 'p_4');
        expect(gw.backfillCalls.last.force, isTrue);
        expect(find.text(VelaL10n.stage.chronicleDone), findsOneWidget);
        expect(
          find.text('上次重抽失败：服务暂不可用 (503)（已保留原记录）'),
          findsOneWidget,
        );

        // 关闭侧抽屉，done + chronicleError 同样在单楼旁亮起「史官失败 · 重试」且点击传 force: true
        await tester.tapAt(const Offset(40, 40));
        await tester.pumpAndSettle();
        expect(retryPill, findsOneWidget);
        await tester.tap(retryPill);
        await tester.pumpAndSettle();
        expect(gw.backfillCalls.length, 3);
        expect(gw.backfillCalls.last.nodeId, 'p_4');
        expect(gw.backfillCalls.last.force, isTrue);
        expect(retryPill, findsNothing);

        // 5D. 幕后抽屉「世界与状态」顶部按需汇总条：存在 1 层 stale（p_2）时浮出「1 层待补抽记忆」+「全部补抽」，补完后 0 占位
        await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_backstage_backfill_banner')),
          findsOneWidget,
        );
        expect(find.text('1 层待补抽记忆'), findsOneWidget);

        final p2Gate = Completer<sdk.NodeMeta>();
        gw.backfillGatesByNode['p_2'] = p2Gate;
        await tester.tap(
          find.byKey(const Key('vela_backstage_backfill_all_btn')),
        );
        await tester.pump();
        expect(find.text('补抽中 (0/1)'), findsOneWidget);
        final runningBtn = tester.widget<VelaPillButton>(
          find.byKey(const Key('vela_backstage_backfill_all_btn')),
        );
        expect(runningBtn.onPressed, isNull);

        p2Gate.complete(const sdk.NodeMeta(facts: 1, chronicleStatus: 'done'));
        await tester.pumpAndSettle();
        expect(
          gw.backfillCalls.any((c) => c.nodeId == 'p_2' && !c.force),
          isTrue,
        );
        expect(
          find.byKey(const Key('vela_backstage_backfill_banner')),
          findsNothing,
        );
      },
    );

    test('NativeVelariaGateway.mapNodeMeta 保留 0 变化 done 楼与仅含 chronicleError 楼', () {
      final zeroDone = NativeVelariaGateway.mapNodeMeta(
        const sdk.NodeMeta(chronicleStatus: 'done'),
      );
      expect(zeroDone, isNotNull);
      expect(zeroDone!.chronicleStatus, 'done');
      expect(zeroDone.worldChangesCount, 0);

      final onlyError = NativeVelariaGateway.mapNodeMeta(
        const sdk.NodeMeta(chronicleError: '鉴权失败 (401)'),
      );
      expect(onlyError, isNotNull);
      expect(onlyError!.chronicleError, '鉴权失败 (401)');
      expect(onlyError.hasChronicleFailure, isTrue);
    });

    testWidgets(
      '6. 【阻断 #1 + 高 #7】预审透传 retryPendingUser，「换一版」加载中取消传 previewId: null',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack1TestGateway()..revertOnSendFailure = false;
        addTearDown(gw.dispose);
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableDirector: true),
        );
        await gw.updateStageToggles(
          'sess_wugang_1',
          enableDirector: true,
          directorPreview: false,
        );
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 先制造一条未回复的玩家末楼
        gw.nextSendFailure = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'provider.uncertain',
            httpStatus: 503,
            message: 'unavailable',
          ),
        );
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '推门进屋。',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_stage_pending_user_bar')),
          findsOneWidget,
        );

        // 打开试戏预审，点「让 AI 回复」 -> previewDirector 必须透传 retryPendingUser: true
        await tester.tap(
          find.byKey(const Key('vela_stage_director_preview_toggle')),
        );
        await tester.pumpAndSettle();

        gw.nextPreviewFailure = const sdk.ApiFailure(
          sdk.ApiError(code: 'provider.rate_limit', httpStatus: 429, message: '限流'),
        );
        await tester.tap(find.byKey(const Key('vela_stage_retry_reply_btn')));
        await tester.pumpAndSettle();
        expect(gw.previewCalls.length, 1);
        expect(gw.previewCalls.last.retryPendingUser, isTrue);

        // 失败后点「重试预审」也保持 retryPendingUser: true
        await tester.tap(
          find.byKey(const Key('vela_director_preview_retry_btn')),
        );
        await tester.pumpAndSettle();
        expect(gw.previewCalls.length, 2);
        expect(gw.previewCalls.last.retryPendingUser, isTrue);
        expect(
          find.byKey(const Key('vela_director_preview_card')),
          findsOneWidget,
        );

        // 点「换一版」挂起在途请求，加载期间点「取消」：必须传 previewId: null 按会话取消而非旧 previewId
        final rerollGate = Completer<void>();
        gw.previewGate = rerollGate;
        await tester.tap(
          find.byKey(const Key('vela_director_preview_reroll_btn')),
        );
        await tester.pump();
        expect(gw.previewCalls.length, 3);
        expect(gw.previewCalls.last.retryPendingUser, isTrue);

        gw.discardPreviewCalls.clear();
        await tester.tap(
          find.byKey(const Key('vela_director_preview_cancel_btn')),
        );
        await tester.pump();
        expect(gw.discardPreviewCalls, hasLength(1));
        expect(gw.discardPreviewCalls.single.sessionId, 'sess_wugang_1');
        expect(gw.discardPreviewCalls.single.previewId, isNull);
        rerollGate.complete();
        await tester.pumpAndSettle();

        // 再次通过「合并发送」进入预审并确认开拍：previewDirector 与 nextTurn 均透传 retryPendingUser: true
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '顺手带上门闩。',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_stage_merge_send_btn')));
        await tester.pumpAndSettle();
        expect(gw.previewCalls.last.retryPendingUser, isTrue);

        // 非加载态点「取消」应携带当前 previewId 精准丢弃
        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        final loadedPreviewId =
            stagePage.stageController.pendingDirectorPreview!.result!.previewId;
        gw.discardPreviewCalls.clear();
        await tester.tap(
          find.byKey(const Key('vela_director_preview_cancel_btn')),
        );
        await tester.pumpAndSettle();
        expect(gw.discardPreviewCalls.last.previewId, loadedPreviewId);

        // 再次点「让 AI 回复」并点「开拍」：双方均带 retryPendingUser: true 且带 previewId
        await tester.tap(find.byKey(const Key('vela_stage_retry_reply_btn')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_director_preview_confirm_btn')),
        );
        await tester.pumpAndSettle();
        expect(gw.nextTurnCalls.last.retryPendingUser, isTrue);
        expect(gw.nextTurnCalls.last.previewId, isNotNull);
      },
    );

    test(
      '7. 【高 #8 + 低 #12】补抽串行互斥、生成中拒抽、批次早停与批次末单次刷新',
      () async {
        final gw = _Pack1TestGateway(
          chronicleStatusByPassage: const <String, String>{
            'p_1': 'failed',
            'p_2': 'stale',
            'p_4': 'failed',
          },
          initialAutoExtractMemory: false,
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

        // 7A. 正文生成中不启动单楼或批量补抽，给出简短提示
        final sendGate = Completer<void>();
        gw.sendGate = sendGate;
        final sendFuture = stage.sendMessage('测试正文生成中互斥');
        await Future<void>.delayed(Duration.zero);
        expect(stage.isGenerating, isTrue);

        expect(await stage.backfillChronicle('p_1'), isFalse);
        expect(shell.statusToast, '正文生成中，请稍后补抽');
        await stage.backfillAllPendingChronicles();
        expect(shell.statusToast, '正文生成中，请稍后补抽');
        expect(gw.backfillCalls, isEmpty);

        sendGate.complete();
        await sendFuture;
        await stage.openSession('sess_wugang_1');
        await Future<void>.delayed(Duration.zero);

        // 7B. 批量补抽期间单楼手动补抽被互斥拦住，且批次内不逐楼 loadSession / queryStarMap，仅批次末各刷新一次
        final p1Gate = Completer<sdk.NodeMeta>();
        final p2Gate = Completer<sdk.NodeMeta>();
        final p4Gate = Completer<sdk.NodeMeta>();
        gw.backfillGatesByNode['p_1'] = p1Gate;
        gw.backfillGatesByNode['p_2'] = p2Gate;
        gw.backfillGatesByNode['p_4'] = p4Gate;

        final loadsBefore = gw.loadSessionCalls;
        final mapsBefore = gw.starMapCalls;
        final batchFuture = stage.backfillAllPendingChronicles();
        await Future<void>.delayed(Duration.zero);
        expect(stage.isBatchBackfilling, isTrue);
        expect(gw.backfillCalls.map((c) => c.nodeId).toList(), <String>['p_1']);

        // 并发手动补抽另一楼被互斥拒绝
        expect(await stage.backfillChronicle('p_2'), isFalse);
        expect(gw.backfillCalls.length, 1);

        p1Gate.complete(const sdk.NodeMeta(facts: 1, chronicleStatus: 'done'));
        await Future<void>.delayed(Duration.zero);
        expect(stage.batchBackfillDone, 1);
        expect(gw.loadSessionCalls, loadsBefore);
        expect(gw.starMapCalls, mapsBefore);

        p2Gate.complete(const sdk.NodeMeta(facts: 1, chronicleStatus: 'done'));
        await Future<void>.delayed(Duration.zero);
        expect(stage.batchBackfillDone, 2);
        expect(gw.loadSessionCalls, loadsBefore);
        expect(gw.starMapCalls, mapsBefore);

        p4Gate.complete(const sdk.NodeMeta(facts: 1, chronicleStatus: 'done'));
        await batchFuture;
        await Future<void>.delayed(Duration.zero);

        expect(stage.isBatchBackfilling, isFalse);
        expect(gw.backfillCalls.map((c) => c.nodeId).toList(), <String>[
          'p_1',
          'p_2',
          'p_4',
        ]);
        // 整个 3 楼批次结束后统一刷新一次
        expect(gw.loadSessionCalls, loadsBefore + 1);
        expect(gw.starMapCalls, mapsBefore + 1);

        // 7C. 批次遇到 auth / quota / stale / cancelled / model.missing 立即早停并提示剩余楼层
        for (final entry in <(String, String)>[
          ('provider.auth', '鉴权失败'),
          ('provider.quota', '额度不足'),
          ('generation.stale', '分支状态已变化'),
          ('job.cancelled', '补抽已取消'),
          ('model.missing', '尚未配置可用模型'),
        ]) {
          gw.persistedStatusOverride
            ..['p_1'] = 'failed'
            ..['p_2'] = 'stale'
            ..['p_4'] = 'failed';
          await stage.openSession('sess_wugang_1');
          gw.backfillCalls.clear();
          gw.backfillFailuresByNode['p_1'] = sdk.ApiFailure(
            sdk.ApiError(code: entry.$1, message: entry.$2),
          );
          await stage.backfillAllPendingChronicles();
          expect(
            gw.backfillCalls.map((c) => c.nodeId).toList(),
            <String>['p_1'],
            reason: '${entry.$1} 应立即中止后续楼层',
          );
          expect(shell.statusToast, contains(entry.$2));
          expect(shell.statusToast, contains('2 层'));
        }

        // 7D. 手动补抽期间反向互斥 + evolution_failed 去重 + 全败批次末仍统一刷新一次
        gw.persistedStatusOverride
          ..['p_1'] = 'failed'
          ..['p_2'] = 'stale'
          ..['p_4'] = 'failed';
        await stage.openSession('sess_wugang_1');
        gw.sendCalls.clear();
        gw.nextTurnCalls.clear();
        gw.regenerateCalls.clear();
        gw.previewCalls.clear();
        gw.backfillCalls.clear();

        final failGate1 = Completer<sdk.NodeMeta>();
        final failGate2 = Completer<sdk.NodeMeta>();
        gw.backfillGatesByNode['p_1'] = failGate1;
        gw.backfillGatesByNode['p_2'] = failGate2;
        gw.backfillFailuresByNode['p_4'] = const sdk.ApiFailure(
          sdk.ApiError(code: 'provider.uncertain', httpStatus: 503, message: 'down'),
        );

        final loadsBeforeFailBatch = gw.loadSessionCalls;
        final mapsBeforeFailBatch = gw.starMapCalls;
        final failBatchFuture = stage.backfillAllPendingChronicles();
        await Future<void>.delayed(Duration.zero);
        expect(stage.isAnyBackfillRunning, isTrue);

        // 补抽期间发起正文生成/预审均温和拦截，不触发并发抢 head
        expect(
          await stage.sendMessage('补抽中尝试发送'),
          SendMessageOutcome.cancelledOrStale,
        );
        expect(shell.statusToast, '史官补抽中，请稍后再发送');
        expect(
          await stage.nextTurn(),
          SendMessageOutcome.cancelledOrStale,
        );
        expect(
          await stage.regenerateLast(),
          SendMessageOutcome.cancelledOrStale,
        );
        await stage.requestDirectorPreview(
          action: DirectorPreviewActionKind.sendMessage,
          content: '补抽中预审',
        );
        expect(gw.sendCalls, isEmpty);
        expect(gw.nextTurnCalls, isEmpty);
        expect(gw.regenerateCalls, isEmpty);
        expect(gw.previewCalls, isEmpty);
        expect(stage.pendingDirectorPreview, isNull);

        // p_1 在途时到达伴生 evolution_failed：去重，不弹「后台演化失败」且不触发 loadSession
        gw.customEvents.add(
          const GatewayBackgroundEvent(
            kind: 'evolution_failed',
            sessionId: 'sess_wugang_1',
            nodeId: 'p_1',
            error: sdk.ApiError(
              code: 'provider.uncertain',
              httpStatus: 503,
              message: 'down',
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(gw.loadSessionCalls, loadsBeforeFailBatch);
        expect(shell.statusToast, '史官补抽中，请稍后再发送');

        failGate1.completeError(
          const sdk.ApiFailure(
            sdk.ApiError(code: 'provider.uncertain', httpStatus: 503, message: 'down'),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // p_1 返回后紧跟到达的伴生 evolution_failed 同样去重
        gw.customEvents.add(
          const GatewayBackgroundEvent(
            kind: 'evolution_failed',
            sessionId: 'sess_wugang_1',
            nodeId: 'p_1',
            error: sdk.ApiError(
              code: 'provider.uncertain',
              httpStatus: 503,
              message: 'down',
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(gw.loadSessionCalls, loadsBeforeFailBatch);

        failGate2.completeError(
          const sdk.ApiFailure(
            sdk.ApiError(code: 'provider.uncertain', httpStatus: 503, message: 'down'),
          ),
        );
        await failBatchFuture;
        await Future<void>.delayed(Duration.zero);

        // 即使 3 楼全部失败，只要实际尝试过，批次末仍统一刷新一次会话状态与星图
        expect(gw.backfillCalls.map((c) => c.nodeId).toList(), <String>[
          'p_1',
          'p_2',
          'p_4',
        ]);
        expect(gw.loadSessionCalls, loadsBeforeFailBatch + 1);
        expect(gw.starMapCalls, mapsBeforeFailBatch + 1);
      },
    );

    testWidgets(
      '8. 【低 #9】清空正文/导向不偷发旧快照；换一版失败后清空戏眼/裁定按空值提交',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack1TestGateway();
        addTearDown(gw.dispose);
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableDirector: true),
        );
        await gw.updateStageToggles(
          'sess_wugang_1',
          enableDirector: true,
          directorPreview: true,
        );
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 8A. 输入正文与导向，首次预审失败后清空输入框再点「跳过预审直接开拍」-> 取消发送，不偷发旧快照
        gw.nextPreviewFailure = const sdk.ApiFailure(
          sdk.ApiError(code: 'provider.uncertain', httpStatus: 503, message: 'down'),
        );
        await tester.tap(find.byTooltip('幕后导向'));
        await tester.pump();
        await tester.enterText(
          find.byKey(const Key('vela_outcome_brief')),
          '旧幕后导向',
        );
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '旧正文草稿',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_director_preview_error')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('vela_director_preview_skip_btn')),
        );
        await tester.pumpAndSettle();
        expect(gw.sendCalls, isEmpty);
        expect(
          find.byKey(const Key('vela_director_preview_error')),
          findsNothing,
        );

        // 8B. 再次触发预审失败，保留正文但清空「幕后导向」，点「跳过预审直接开拍」-> outcomeBrief 必须为 null
        gw.nextPreviewFailure = const sdk.ApiFailure(
          sdk.ApiError(code: 'provider.uncertain', httpStatus: 503, message: 'down'),
        );
        await tester.enterText(
          find.byKey(const Key('vela_outcome_brief')),
          '将被清空的导向',
        );
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '新正文内容',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('vela_outcome_brief')), '');
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('vela_director_preview_skip_btn')),
        );
        await tester.pumpAndSettle();
        expect(gw.sendCalls, hasLength(1));
        expect(gw.sendCalls.single.text, '新正文内容');
        expect(gw.sendCalls.single.outcomeBrief, isNull);

        // 8C. 换一版失败（previewInvalidated == true）后清空戏眼与裁定，点「开拍」按空字符串提交而不回退旧值
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '检定暗门锁芯。',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();

        gw.nextPreviewFailure = const sdk.ApiFailure(
          sdk.ApiError(code: 'provider.uncertain', httpStatus: 503, message: 'down'),
        );
        await tester.tap(
          find.byKey(const Key('vela_director_preview_reroll_btn')),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('vela_director_preview_focus_input')),
          '',
        );
        await tester.enterText(
          find.byKey(const Key('vela_director_preview_adjudication_input')),
          '',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('vela_director_preview_confirm_btn')),
        );
        await tester.pumpAndSettle();
        expect(gw.sendCalls.last.previewId, isNull);
        expect(gw.sendCalls.last.briefOverride, isNotNull);
        expect(gw.sendCalls.last.briefOverride!.dramaticFocus, '');
        expect(gw.sendCalls.last.briefOverride!.adjudication, '');

        // 8D. 「换一版」同步遵循实时编辑框与显式清空：
        // - 改写正文并清空幕后导向、清空戏眼/裁定后点「换一版」-> 传新正文、guidance == null、avoidSummary == null（不回退拼接旧稿）
        // - 清空正文后点「换一版」-> 取消预审，不发新 previewDirector
        await tester.tap(find.byTooltip('幕后导向'));
        await tester.pump();
        await tester.enterText(
          find.byKey(const Key('vela_outcome_brief')),
          '初始幕后导向',
        );
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '初始正文草稿',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_director_preview_card')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '改写后的实时正文',
        );
        await tester.enterText(find.byKey(const Key('vela_outcome_brief')), '');
        await tester.enterText(
          find.byKey(const Key('vela_director_preview_focus_input')),
          '',
        );
        await tester.enterText(
          find.byKey(const Key('vela_director_preview_adjudication_input')),
          '',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('vela_director_preview_reroll_btn')),
        );
        await tester.pumpAndSettle();
        expect(gw.previewCalls.last.content, '改写后的实时正文');
        expect(gw.previewCalls.last.guidance, isNull);
        expect(gw.previewCalls.last.avoidSummary, isNull);

        // 清空输入框后点「换一版」直接取消预审
        final previewCallsBeforeClear = gw.previewCalls.length;
        gw.discardPreviewCalls.clear();
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('vela_director_preview_reroll_btn')),
        );
        await tester.pumpAndSettle();
        expect(gw.previewCalls.length, previewCallsBeforeClear);
        expect(gw.discardPreviewCalls, isNotEmpty);
        expect(
          find.byKey(const Key('vela_director_preview_card')),
          findsNothing,
        );
      },
    );

    testWidgets(
      '9. 【低 #10】失败轻条区分来源：剧本行动失败不退化为普通聊天，外部失败重试不误发输入框草稿',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack1TestGateway();
        addTearDown(gw.dispose);
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        final sc = stagePage.stageController;

        // 用户输入框已有正在编辑的无关草稿
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '用户未发出的普通草稿',
        );
        await tester.pump();

        // 9A. 带 scenarioKvPatch 的剧本行动失败（未留孤立用户楼，进入失败轻条）：仅展示失败原因与关闭 ×，绝不显示退化重试按钮
        gw.nextSendFailure = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'provider.rate_limit',
            httpStatus: 429,
            message: '限流',
          ),
        );
        await sc.sendMessage(
          '剧本扣血出招',
          scenarioKvPatch: const <KvPatchItem>[
            KvPatchItem(key: 'hp', value: 80),
          ],
        );
        await tester.pumpAndSettle();

        expect(
          sc.activeTurnFailure?.origin,
          StageTurnFailureOrigin.scenarioAction,
        );
        expect(
          find.byKey(const Key('vela_stage_turn_failure_bar')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_stage_failure_retry_btn')),
          findsNothing,
        );
        expect(find.textContaining('请回原剧本重新操作'), findsOneWidget);
        expect(
          find.byKey(const Key('vela_stage_failure_dismiss_btn')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('vela_stage_failure_dismiss_btn')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_stage_turn_failure_bar')),
          findsNothing,
        );

        // 9B. 外部快捷动作发送失败：点击重试只重发原外部内容，绝不误发输入框草稿
        gw.sendCalls.clear();
        gw.nextSendFailure = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'provider.uncertain',
            httpStatus: 503,
            message: 'down',
          ),
        );
        await sc.sendMessage(
          '检视随身怀表',
          previewSource: DirectorPreviewSource.externalAction,
        );
        await tester.pumpAndSettle();
        expect(
          sc.activeTurnFailure?.origin,
          StageTurnFailureOrigin.externalSend,
        );
        expect(
          find.byKey(const Key('vela_stage_failure_retry_btn')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('vela_stage_failure_retry_btn')));
        await tester.pumpAndSettle();
        expect(gw.sendCalls.last.text, '检视随身怀表');
        expect(
          tester
              .widget<TextField>(
                find.byKey(const Key('vela_stage_input_field')),
              )
              .controller
              ?.text,
          '用户未发出的普通草稿',
        );
      },
    );

    test(
      '10. 【低 #11】ActiveTasksChanged 与切回会话同步校正 evolvingNodeIds',
      () async {
        final gw = _Pack1TestGateway();
        final shell = AppShellController(gateway: gw);
        final stage = StageSessionController(gateway: gw, shell: shell);
        addTearDown(() async {
          stage.dispose();
          shell.dispose();
          await gw.dispose();
        });

        await stage.openSession('sess_wugang_1');

        // 10A. ActiveTasksChanged 按当前会话 chronicle 任务的 subjectId 精准同步（忽略其他会话、非 chronicle、无 subjectId）
        gw.activeTasksOverride = const <sdk.ActiveTask>[
          sdk.ActiveTask(
            taskId: 't_chr_1',
            kind: sdk.TaskKind.chronicle,
            sessionId: 'sess_wugang_1',
            subjectId: 'p_4',
            label: '自动史官',
          ),
          sdk.ActiveTask(
            taskId: 't_chr_other',
            kind: sdk.TaskKind.chronicle,
            sessionId: 'sess_bailu_1',
            subjectId: 'p_9',
            label: '自动史官',
          ),
          sdk.ActiveTask(
            taskId: 't_chat',
            kind: sdk.TaskKind.chat,
            sessionId: 'sess_wugang_1',
            subjectId: 'p_2',
            label: '生成中',
          ),
          sdk.ActiveTask(
            taskId: 't_backstage',
            kind: sdk.TaskKind.chronicle,
            sessionId: 'sess_wugang_1',
            subjectId: null,
            label: '幕后编剧',
          ),
        ];
        gw.customEvents.add(
          GatewayBackgroundEvent(
            kind: 'active_tasks_changed',
            tasks: gw.activeTasksOverride,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(stage.evolvingNodeIds, <String>{'p_4'});
        expect(stage.isNodeEvolving('p_4'), isTrue);

        // 10B. 切去其他会话再切回 sess_wugang_1，脉冲态从 ActiveTask 恢复不丢失
        await stage.openSession('sess_bailu_1');
        expect(stage.evolvingNodeIds, <String>{'p_9'});
        await stage.openSession('sess_wugang_1');
        expect(stage.evolvingNodeIds, <String>{'p_4'});

        // 10C. 即使丢了 node_evolved / evolution_failed，只要 ActiveTasksChanged 清空任务，立即解除 evolving 避免按钮永久禁用
        gw.activeTasksOverride = const <sdk.ActiveTask>[];
        gw.customEvents.add(
          const GatewayBackgroundEvent(
            kind: 'active_tasks_changed',
            tasks: <sdk.ActiveTask>[],
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(stage.evolvingNodeIds, isEmpty);
        expect(stage.isNodeEvolving('p_4'), isFalse);
      },
    );

    testWidgets(
      '11. 【高 #8】补抽期间在舞台点击发送/开拍温和拦截，保留输入框草稿与已有预审卡片',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack1TestGateway(
          chronicleStatusByPassage: const <String, String>{'p_4': 'failed'},
          initialAutoExtractMemory: false,
        );
        addTearDown(gw.dispose);
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(
            enableDirector: true,
            enableSilentHistorian: true,
          ),
        );
        await gw.updateStageToggles(
          'sess_wugang_1',
          enableDirector: true,
          directorPreview: true,
        );
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        final sc = stagePage.stageController;

        // 先生成一张预审卡并保留输入草稿
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '补抽中保留的草稿',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_director_preview_card')),
          findsOneWidget,
        );

        // 启动单楼补抽并挂起
        final p4Gate = Completer<sdk.NodeMeta>();
        gw.backfillGatesByNode['p_4'] = p4Gate;
        final bfFuture = sc.backfillChronicle('p_4');
        await tester.pump();
        expect(sc.isAnyBackfillRunning, isTrue);

        // 补抽期间点「开拍」：温和拦截，预审卡与输入草稿均不丢失，也不触发 sendMessage
        await tester.tap(
          find.byKey(const Key('vela_director_preview_confirm_btn')),
        );
        await tester.pump();
        expect(gw.sendCalls, isEmpty);
        expect(
          find.byKey(const Key('vela_director_preview_card')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const Key('vela_stage_input_field')),
              )
              .controller
              ?.text,
          '补抽中保留的草稿',
        );

        // 补抽期间关闭预审开关直接点发送：同样温和拦截且不清空输入框
        await sc.updateToggles(directorPreview: false);
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        expect(gw.sendCalls, isEmpty);
        expect(
          tester
              .widget<TextField>(
                find.byKey(const Key('vela_stage_input_field')),
              )
              .controller
              ?.text,
          '补抽中保留的草稿',
        );

        p4Gate.complete(const sdk.NodeMeta(facts: 1, chronicleStatus: 'done'));
        await bfFuture;
        await tester.pumpAndSettle();
      },
    );
  });
}
