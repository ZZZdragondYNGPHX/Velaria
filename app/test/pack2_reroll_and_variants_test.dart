import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'design/test_helpers.dart';

class _Pack2TestGateway extends DemoVelariaGateway {
  _Pack2TestGateway({this.tailFinishReason});

  final FinishReasonKind? tailFinishReason;
  final List<({String sessionId, String? guidance})> regenerateCalls =
      <({String sessionId, String? guidance})>[];
  final List<({String sessionId, String nodeId})> selectVariantCalls =
      <({String sessionId, String nodeId})>[];
  final List<({String sessionId, String text, String? outcomeBrief})>
  sendMessageCalls =
      <({String sessionId, String text, String? outcomeBrief})>[];
  final List<({String sessionId, String passageId, String content})>
  editPassageCalls =
      <({String sessionId, String passageId, String content})>[];
  final List<({String sessionId, String passageId})> deletePassageCalls =
      <({String sessionId, String passageId})>[];
  final List<String> listVariantCalls = <String>[];
  final List<String> loadSessionCalls = <String>[];
  final List<String> directorStateCalls = <String>[];

  Completer<StageStateVm>? regenerateGate;
  Completer<StageStateVm>? selectVariantGate;
  Completer<StageStateVm>? editPassageGate;
  Completer<sdk.DirectorPreviewResult>? previewDirectorGate;
  Completer<ReplyVariantsVm>? listVariantsGate;
  String? gatedListVariantsSessionId;
  Object? selectVariantError;
  bool selectVariantCommitThenReloadFail = false;
  Object? loadSessionError;
  int loadSessionFailRemaining = 0;
  final Map<String, ReplyVariantsVm> overrideReplyVariants =
      <String, ReplyVariantsVm>{};
  final Map<String, StageStateVm> overrideLoadedSessions =
      <String, StageStateVm>{};
  final Map<String, Completer<sdk.NodeMeta>> backfillGates =
      <String, Completer<sdk.NodeMeta>>{};

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    loadSessionCalls.add(sessionId);
    if (loadSessionFailRemaining > 0) {
      loadSessionFailRemaining -= 1;
      throw loadSessionError ?? StateError('simulated loadSession failure');
    }
    if (loadSessionError != null) {
      throw loadSessionError!;
    }
    final overridden = overrideLoadedSessions[sessionId];
    if (overridden != null) {
      return overridden;
    }
    final base = await super.loadSession(sessionId);
    if (tailFinishReason != null &&
        base.passages.isNotEmpty &&
        base.passages.last.id == 'p_4') {
      final updatedPassages = List<PassageVm>.from(base.passages);
      updatedPassages[updatedPassages.length - 1] = updatedPassages.last
          .copyWith(finishReason: tailFinishReason);
      return base.copyWith(passages: updatedPassages);
    }
    return base;
  }

  @override
  Future<StageStateVm> sendMessage(
    String sessionId,
    String text, {
    String? outcomeBrief,
    sdk.CognitivePatch? prePatch,
    List<KvPatchItem> scenarioKvPatch = const <KvPatchItem>[],
    bool skipReply = false,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    sendMessageCalls.add((
      sessionId: sessionId,
      text: text,
      outcomeBrief: outcomeBrief,
    ));
    return super.sendMessage(
      sessionId,
      text,
      outcomeBrief: outcomeBrief,
      prePatch: prePatch,
      scenarioKvPatch: scenarioKvPatch,
      skipReply: skipReply,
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
    bool regenerate = false,
    bool retryPendingUser = false,
    String? avoidSummary,
    String? profileId,
  }) async {
    final gate = previewDirectorGate;
    if (gate != null && !gate.isCompleted) {
      return gate.future;
    }
    return super.previewDirector(
      sessionId,
      content: content,
      guidance: guidance,
      regenerate: regenerate,
      retryPendingUser: retryPendingUser,
      avoidSummary: avoidSummary,
      profileId: profileId,
    );
  }

  @override
  Future<StageStateVm> editPassage(
    String sessionId,
    String passageId,
    String content,
  ) async {
    editPassageCalls.add((
      sessionId: sessionId,
      passageId: passageId,
      content: content,
    ));
    final gate = editPassageGate;
    if (gate != null && !gate.isCompleted) {
      return gate.future;
    }
    return super.editPassage(sessionId, passageId, content);
  }

  @override
  Future<StageStateVm> deleteFromPassage(
    String sessionId,
    String passageId,
  ) async {
    deletePassageCalls.add((sessionId: sessionId, passageId: passageId));
    return super.deleteFromPassage(sessionId, passageId);
  }

  @override
  Future<StageStateVm> regenerateLast(
    String sessionId, {
    String? guidance,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    regenerateCalls.add((sessionId: sessionId, guidance: guidance));
    final gate = regenerateGate;
    if (gate != null && !gate.isCompleted) {
      onStream?.call(accepted: true);
      return gate.future;
    }
    return super.regenerateLast(
      sessionId,
      guidance: guidance,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      onStream: onStream,
    );
  }

  @override
  Future<ReplyVariantsVm> listReplyVariants(String sessionId) async {
    listVariantCalls.add(sessionId);
    final overridden = overrideReplyVariants[sessionId];
    if (overridden != null) {
      return overridden;
    }
    final gate = listVariantsGate;
    if (gate != null &&
        !gate.isCompleted &&
        (gatedListVariantsSessionId == null ||
            gatedListVariantsSessionId == sessionId)) {
      return gate.future;
    }
    return super.listReplyVariants(sessionId);
  }

  @override
  Future<StageStateVm> selectReplyVariant(
    String sessionId,
    String nodeId,
  ) async {
    selectVariantCalls.add((sessionId: sessionId, nodeId: nodeId));
    final gate = selectVariantGate;
    if (gate != null && !gate.isCompleted) {
      return gate.future;
    }
    final err = selectVariantError;
    if (err != null) {
      throw err;
    }
    final switched = await super.selectReplyVariant(sessionId, nodeId);
    if (selectVariantCommitThenReloadFail) {
      selectVariantCommitThenReloadFail = false;
      throw ReplyVariantSwitchedReloadFailure(
        StateError('simulated reload failed after commit'),
      );
    }
    return switched;
  }

  @override
  Future<sdk.DirectorStateView> directorState(String sessionId) {
    directorStateCalls.add(sessionId);
    return super.directorState(sessionId);
  }

  @override
  Future<sdk.NodeMeta> backfillChronicle(
    String sessionId,
    String nodeId, {
    bool force = false,
  }) async {
    final gate = backfillGates[nodeId];
    if (gate != null && !gate.isCompleted) {
      return gate.future;
    }
    return super.backfillChronicle(sessionId, nodeId, force: force);
  }
}

void main() {
  group('包 2 前端：一键无弹窗重刷（长按/旁钮带指导）与末楼 < 2/3 > 候选切换', () {
    testWidgets(
      '1. 主点击「重刷」直接无弹窗触发 regenerateLast(guidance: null)，开预审时直进预审卡，残缺末楼内联重刷亦无弹窗',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway(
          tailFinishReason: FinishReasonKind.cancelled,
        );
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        final sc = stagePage.stageController;

        // 1A. 展开末楼操作栏，点击「重刷」直接无弹窗触发 regenerateLast(guidance: null)
        final streamScroll = find
            .descendant(
              of: find.byKey(const Key('vela_stage_reading_stream')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_passage_dialogue_p_4')),
          260,
          scrollable: streamScroll,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_action_reroll_p_4')), findsOneWidget);
        expect(
          find.byKey(const Key('vela_action_reroll_guided_p_4')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('vela_action_reroll_p_4')));
        await tester.pumpAndSettle();

        // 无「重写末楼」弹窗，直接完成重刷
        expect(find.text('重写末楼'), findsNothing);
        expect(gw.regenerateCalls, hasLength(1));
        expect(gw.regenerateCalls.single.guidance, isNull);
        final afterFirstRerollId = sc.activeStage!.passages.last.id;
        expect(afterFirstRerollId, isNot('p_4'));

        // 1B. 开启导演预审后，主点击「重刷」也不弹指导框，而是直接进入导演预审卡片
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableDirector: true),
        );
        sc.syncNarrativePolicy(const NarrativePolicyVm(enableDirector: true));
        await sc.updateToggles(enableDirector: true, directorPreview: true);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(Key('vela_passage_dialogue_$afterFirstRerollId')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(Key('vela_action_reroll_$afterFirstRerollId')),
        );
        await tester.pumpAndSettle();

        expect(find.text('重写末楼'), findsNothing);
        expect(sc.pendingDirectorPreview, isNotNull);
        expect(
          sc.pendingDirectorPreview!.action,
          DirectorPreviewActionKind.regenerateLast,
        );
        expect(sc.pendingDirectorPreview!.guidance, isNull);
        await sc.discardDirectorPreview();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '2. 长按「重刷」与点击旁钮共用「重写末楼」指导弹窗并携带 guidance 触发重刷，生成/补抽/切换中禁用两按钮',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final sc = tester
            .widget<StagePage>(find.byType(StagePage))
            .stageController;

        final streamScroll = find
            .descendant(
              of: find.byKey(const Key('vela_stage_reading_stream')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_passage_dialogue_p_4')),
          260,
          scrollable: streamScroll,
        );
        await tester.pumpAndSettle();

        // 展开末楼操作栏并核对 tooltip 文案
        await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
        await tester.pumpAndSettle();

        final rerollTooltip = tester.widget<Tooltip>(
          find
              .descendant(
                of: find.byKey(const Key('vela_action_reroll_p_4')),
                matching: find.byType(Tooltip),
              )
              .first,
        );
        expect(rerollTooltip.message, VelaL10n.stage.rerollHint);

        final guidedTooltip = tester.widget<Tooltip>(
          find
              .descendant(
                of: find.byKey(const Key('vela_action_reroll_guided_p_4')),
                matching: find.byType(Tooltip),
              )
              .first,
        );
        expect(guidedTooltip.message, VelaL10n.stage.rerollWithGuidance);

        // 2A. 长按「重刷」弹出指导弹窗并输入指导
        await tester.longPress(find.byKey(const Key('vela_action_reroll_p_4')));
        await tester.pumpAndSettle();
        expect(find.text('重写末楼'), findsOneWidget);

        await tester.enterText(find.byType(TextField).last, '语气更冷淡克制');
        await tester.tap(find.text('重写'));
        await tester.pumpAndSettle();

        expect(gw.regenerateCalls, hasLength(1));
        expect(gw.regenerateCalls.last.guidance, '语气更冷淡克制');
        expect(sc.activeStage!.passages.last.content, contains('语气更冷淡克制'));

        // 2B. 点击紧邻旁钮同样弹出指导弹窗并携带 guidance 重刷
        final secondId = sc.activeStage!.passages.last.id;
        await tester.tap(find.byKey(Key('vela_passage_dialogue_$secondId')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(Key('vela_action_reroll_guided_$secondId')),
        );
        await tester.pumpAndSettle();
        expect(find.text('重写末楼'), findsOneWidget);

        await tester.enterText(find.byType(TextField).last, '加快节奏直接进里屋');
        await tester.tap(find.text('重写'));
        await tester.pumpAndSettle();

        expect(gw.regenerateCalls, hasLength(2));
        expect(gw.regenerateCalls.last.guidance, '加快节奏直接进里屋');

        // 2C. 正在流式重刷生成时，重刷与带指导重刷按钮均禁用
        final thirdId = sc.activeStage!.passages.last.id;
        await tester.tap(find.byKey(Key('vela_passage_dialogue_$thirdId')));
        await tester.pumpAndSettle();

        final regenGate = Completer<StageStateVm>();
        gw.regenerateGate = regenGate;
        unawaited(sc.regenerateLast());
        await tester.pump();
        expect(sc.isGenerating, isTrue);

        final disabledRerollInk = tester.widget<InkWell>(
          find
              .descendant(
                of: find.byKey(Key('vela_action_reroll_$thirdId')),
                matching: find.byType(InkWell),
              )
              .first,
        );
        final disabledGuidedInk = tester.widget<InkWell>(
          find
              .descendant(
                of: find.byKey(Key('vela_action_reroll_guided_$thirdId')),
                matching: find.byType(InkWell),
              )
              .first,
        );
        expect(disabledRerollInk.onTap, isNull);
        expect(disabledRerollInk.onLongPress, isNull);
        expect(disabledGuidedInk.onTap, isNull);

        regenGate.complete(sc.activeStage!);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '3. 末楼 <= 1 候选时切换器 0 占位隐藏，> 1 时常驻显示 < 3/3 >，点击 < / > 正确切换并同步状态、加载态与报错恢复',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final sc = tester
            .widget<StagePage>(find.byType(StagePage))
            .stageController;
        final shell = tester
            .widget<StagePage>(find.byType(StagePage))
            .shellController;

        // 3A. 初始只有 1 个候选：切换器 0 占位完全隐藏
        expect(sc.replyVariants.variants.length, 1);
        expect(
          find.byKey(const Key('vela_reply_variant_switcher')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_reply_variant_counter')),
          findsNothing,
        );

        final v1Id = sc.activeStage!.passages.last.id;
        final v1Content = sc.activeStage!.passages.last.content;

        // 连续重刷两次形成 3 个候选
        await sc.regenerateLast();
        final v2Id = sc.activeStage!.passages.last.id;
        final v2Content = sc.activeStage!.passages.last.content;
        await sc.regenerateLast();
        final v3Id = sc.activeStage!.passages.last.id;
        final v3Content = sc.activeStage!.passages.last.content;
        await tester.pumpAndSettle();

        expect(v2Id, isNot(v1Id));
        expect(v3Id, isNot(v2Id));
        expect(sc.replyVariants.variants.length, 3);
        expect(sc.replyVariants.activeIndex, 2);

        // 3B. 不悬停也不展开操作栏，末楼下方常驻显示 < 3/3 >
        final streamScroll = find
            .descendant(
              of: find.byKey(const Key('vela_stage_reading_stream')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_reply_variant_switcher')),
          260,
          scrollable: streamScroll,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_reply_variant_switcher')),
          findsOneWidget,
        );
        expect(find.text('3/3'), findsOneWidget);
        // 末项时禁用 >，启用 <
        InkWell stepInk(String key) => tester.widget<InkWell>(
          find
              .descendant(
                of: find.byKey(Key(key)),
                matching: find.byType(InkWell),
              )
              .first,
        );
        expect(stepInk('vela_reply_variant_prev').onTap, isNotNull);
        expect(stepInk('vela_reply_variant_next').onTap, isNull);

        // 3C. 切换进行中展示轻加载态并禁用左右箭头与并发二次切换
        final switchGate = Completer<StageStateVm>();
        gw.selectVariantGate = switchGate;
        await tester.tap(find.byKey(const Key('vela_reply_variant_prev')));
        await tester.pump();
        expect(sc.isSwitchingReplyVariant, isTrue);
        expect(
          find.byKey(const Key('vela_reply_variant_loading')),
          findsOneWidget,
        );
        expect(stepInk('vela_reply_variant_prev').onTap, isNull);
        expect(stepInk('vela_reply_variant_next').onTap, isNull);

        // 切换中再次调用被温和拦截，不重入网关
        expect(await sc.stepReplyVariant(-1), isFalse);
        expect(gw.selectVariantCalls, hasLength(1));

        // 放行切换到第 2 版
        gw.selectVariantGate = null;
        switchGate.complete(
          await DemoVelariaGateway().loadSession('sess_wugang_1').then((_) async {
            // 直接复用当前网关完成真实切换
            final res = await gw.selectReplyVariant('sess_wugang_1', v2Id);
            return res;
          }),
        );
        await tester.pumpAndSettle();

        expect(sc.isSwitchingReplyVariant, isFalse);
        expect(sc.activeStage!.passages.last.id, v2Id);
        expect(sc.activeStage!.passages.last.content, v2Content);
        expect(sc.replyVariants.activeIndex, 1);
        expect(find.text('2/3'), findsOneWidget);
        expect(stepInk('vela_reply_variant_prev').onTap, isNotNull);
        expect(stepInk('vela_reply_variant_next').onTap, isNotNull);

        // 3D. 点 < 切回第 1 版：正文回到 v1，禁用 <，启用 >
        await tester.ensureVisible(
          find.byKey(const Key('vela_reply_variant_prev')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_reply_variant_prev')));
        await tester.pumpAndSettle();
        expect(sc.activeStage!.passages.last.id, v1Id);
        expect(sc.activeStage!.passages.last.content, v1Content);
        expect(sc.replyVariants.activeIndex, 0);
        expect(find.text('1/3'), findsOneWidget);
        expect(stepInk('vela_reply_variant_prev').onTap, isNull);
        expect(stepInk('vela_reply_variant_next').onTap, isNotNull);

        // 3E. 点 > 切回第 2 版再切回第 3 版（v1 较长，先滚至切换器可见再点）
        await tester.ensureVisible(
          find.byKey(const Key('vela_reply_variant_next')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_reply_variant_next')));
        await tester.pumpAndSettle();
        expect(sc.activeStage!.passages.last.id, v2Id);
        expect(find.text('2/3'), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('vela_reply_variant_next')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_reply_variant_next')));
        await tester.pumpAndSettle();
        expect(sc.activeStage!.passages.last.id, v3Id);
        expect(sc.activeStage!.passages.last.content, v3Content);
        expect(find.text('3/3'), findsOneWidget);

        // 3F. 切换报错时清晰提示并恢复非切换态不卡死
        gw.selectVariantError = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'provider.uncertain',
            httpStatus: 503,
            message: 'temporarily unavailable',
          ),
        );
        await tester.ensureVisible(
          find.byKey(const Key('vela_reply_variant_prev')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_reply_variant_prev')));
        await tester.pumpAndSettle();
        expect(sc.isSwitchingReplyVariant, isFalse);
        expect(shell.statusToast, contains('503'));
        gw.selectVariantError = null;
      },
    );

    testWidgets(
      '4. 生成中/史官补抽中互斥拦截切换候选；会话切换立刻清空防串台且丢弃旧回包；玩家楼/开场白不误显重刷按钮',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        final shell = AppShellController(gateway: gw);
        final stage = StageSessionController(gateway: gw, shell: shell);

        await stage.openSession('sess_wugang_1');
        await stage.refreshReplyVariants();
        final v1Id = stage.activeStage!.passages.last.id;
        await stage.regenerateLast();
        expect(stage.replyVariants.variants.length, 2);

        // 4A. 生成中尝试切换候选 -> 温和拦截，不调 selectReplyVariant
        final regenGate = Completer<StageStateVm>();
        gw.regenerateGate = regenGate;
        unawaited(stage.regenerateLast());
        await tester.pump();
        expect(stage.isGenerating, isTrue);
        expect(await stage.selectReplyVariant(v1Id), isFalse);
        expect(await stage.stepReplyVariant(-1), isFalse);
        expect(gw.selectVariantCalls, isEmpty);
        expect(shell.statusToast, contains('正在演绎中'));
        gw.regenerateGate = null;
        regenGate.complete(stage.activeStage!);
        await tester.pump();

        // 4B. 史官补抽中尝试切换候选 -> 温和拦截，不调 selectReplyVariant
        final activeId = stage.activeStage!.passages.last.id;
        final bfGate = Completer<sdk.NodeMeta>();
        gw.backfillGates[activeId] = bfGate;
        unawaited(stage.backfillChronicle(activeId, force: true));
        await tester.pump();
        expect(stage.isAnyBackfillRunning, isTrue);
        expect(await stage.stepReplyVariant(-1), isFalse);
        expect(await stage.selectReplyVariant(v1Id), isFalse);
        expect(gw.selectVariantCalls, isEmpty);
        expect(shell.statusToast, contains('史官补抽中'));
        bfGate.complete(const sdk.NodeMeta());
        await tester.pump();

        // 4C. 会话切换立刻清空 replyVariants，且旧会话迟到回包被丢弃防串台
        final staleGate = Completer<ReplyVariantsVm>();
        gw.listVariantsGate = staleGate;
        gw.gatedListVariantsSessionId = 'sess_wugang_1';
        unawaited(stage.refreshReplyVariants());
        await tester.pump();

        final chars = await gw.listCharacters();
        final second = await gw.startSession(characterId: chars.first.id);
        gw.listVariantsGate = null;
        await stage.openSession(second.session.id);
        expect(stage.replyVariants.variants, isEmpty);

        // 旧会话迟到回包到达，绝不覆盖新会话状态
        staleGate.complete(
          ReplyVariantsVm(
            parentCommitId: 'c_old',
            activeNodeId: v1Id,
            activeIndex: 0,
            variants: <ReplyVariantVm>[
              ReplyVariantVm(
                nodeId: v1Id,
                commitId: 'c_1',
                createdAt: 1,
                preview: '旧会话候选1',
              ),
              const ReplyVariantVm(
                nodeId: 'p_old_2',
                commitId: 'c_2',
                createdAt: 2,
                preview: '旧会话候选2',
              ),
            ],
          ),
        );
        await tester.pump();
        expect(stage.activeStage!.session.id, second.session.id);
        expect(stage.replyVariants.variants, isEmpty);

        // 及时释放独立控制器，避免壳层轻提示计时器残留
        stage.dispose();
        shell.dispose();

        // 4D. 舞台 UI：仅含开场白（1 楼）时不显示重刷与带指导重刷按钮
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: false));
        await tester.pumpAndSettle();
        final stageUi = tester
            .widget<StagePage>(find.byType(StagePage))
            .stageController;
        await stageUi.openSession(second.session.id);
        await tester.pumpAndSettle();

        final openingId = stageUi.activeStage!.passages.single.id;
        await tester.tap(
          find.byKey(Key('vela_stage_passage_$openingId')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(Key('vela_action_reroll_$openingId')),
          findsNothing,
        );
        expect(
          find.byKey(Key('vela_action_reroll_guided_$openingId')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_reply_variant_switcher')),
          findsNothing,
        );

        // 4E. 末楼为玩家楼时同样不显示重刷、带指导重刷与候选切换器
        await stageUi.sendMessage('我推门走进来。', skipReply: true);
        await tester.pumpAndSettle();
        final playerLast = stageUi.activeStage!.passages.last;
        expect(playerLast.isUser, isTrue);

        await tester.tap(
          find.byKey(Key('vela_passage_annotatable_${playerLast.id}')),
        );
        await tester.pumpAndSettle();
        // 操作栏已展开（可见复制按钮），但重刷、带指导重刷与切换器均绝不显示
        expect(
          find.byKey(Key('vela_action_copy_${playerLast.id}')),
          findsOneWidget,
        );
        expect(
          find.byKey(Key('vela_action_reroll_${playerLast.id}')),
          findsNothing,
        );
        expect(
          find.byKey(Key('vela_action_reroll_guided_${playerLast.id}')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_reply_variant_switcher')),
          findsNothing,
        );
      },
    );

    testWidgets(
      '5. StoryPassageTile 360px 窄屏含 < 2/3 > 切换器与带指导旁钮零溢出，玩家楼强制隐藏重刷与切换器',
      (tester) async {
        tester.view.physicalSize = const Size(360, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          wrapVelaTestApp(
            mediaSize: const Size(360, 760),
            Scaffold(
              body: ListView(
                children: <Widget>[
                  StoryPassageTile(
                    id: 'p_player_last',
                    kind: StoryPassageKind.player,
                    speakerName: '我',
                    content: '我推开了木门。',
                    isLastPassage: true,
                    alwaysShowActions: true,
                    onCopy: () {},
                    onReroll: () {},
                    onRerollWithGuidance: () {},
                    replyVariantIndex: 1,
                    replyVariantCount: 3,
                    onPrevReplyVariant: () {},
                    onNextReplyVariant: () {},
                  ),
                  StoryPassageTile(
                    id: 'p_ai_last',
                    kind: StoryPassageKind.dialogue,
                    speakerName: '沈清梧',
                    content: '“既然来了，就坐下喝口热茶吧。”',
                    isLastPassage: true,
                    alwaysShowActions: true,
                    onCopy: () {},
                    onSpeak: () {},
                    onIllustrate: () {},
                    onReroll: () {},
                    onRerollWithGuidance: () {},
                    onBranch: () {},
                    onEdit: () {},
                    onDelete: () {},
                    replyVariantIndex: 1,
                    replyVariantCount: 3,
                    onPrevReplyVariant: () {},
                    onNextReplyVariant: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(
          find.byKey(const Key('vela_action_reroll_p_player_last')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_action_reroll_guided_p_player_last')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_action_reroll_p_ai_last')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_action_reroll_guided_p_ai_last')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_reply_variant_switcher')),
          findsOneWidget,
        );
        expect(find.text('2/3'), findsOneWidget);
      },
    );

    testWidgets(
      '6. [H1] 切换候选期间点发送与按 Enter 温和拦截，完整保留输入草稿与幕后指导',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        final sc = stagePage.stageController;
        final shell = stagePage.shellController;

        final v1Id = sc.activeStage!.passages.last.id;
        await sc.regenerateLast();
        await tester.pumpAndSettle();
        expect(sc.replyVariants.variants.length, 2);

        // 输入正文草稿并展开填写幕后导向
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '我把信封递回柜台，低声问起旧港旧事。',
        );
        await tester.tap(find.byTooltip('幕后导向'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_outcome_brief')),
          '保持警惕，引出新线索',
        );
        await tester.pumpAndSettle();

        // 挂起候选切换
        final switchGate = Completer<StageStateVm>();
        gw.selectVariantGate = switchGate;
        unawaited(sc.selectReplyVariant(v1Id));
        await tester.pump();
        expect(sc.isSwitchingReplyVariant, isTrue);

        // 切换期间点击发送按钮 -> 温和拦截，绝不清空草稿与幕后导向，也不调用 sendMessage
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        expect(gw.sendMessageCalls, isEmpty);
        expect(shell.statusToast, contains('正在切换回复版本'));
        final inputAfterTap = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        final briefAfterTap = tester.widget<TextField>(
          find.byKey(const Key('vela_outcome_brief')),
        );
        expect(inputAfterTap.controller!.text, '我把信封递回柜台，低声问起旧港旧事。');
        expect(briefAfterTap.controller!.text, '保持警惕，引出新线索');

        // 切换期间聚焦输入框按 Enter -> 同样拦截，保草稿与指导
        await tester.tap(find.byKey(const Key('vela_stage_input_field')));
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(gw.sendMessageCalls, isEmpty);
        expect(inputAfterTap.controller!.text, '我把信封递回柜台，低声问起旧港旧事。');
        expect(briefAfterTap.controller!.text, '保持警惕，引出新线索');

        // 放行切换，草稿与幕后导向仍完好
        gw.selectVariantGate = null;
        final switched = await gw.selectReplyVariant('sess_wugang_1', v1Id);
        switchGate.complete(switched);
        await tester.pumpAndSettle();
        expect(sc.isSwitchingReplyVariant, isFalse);
        expect(sc.activeStage!.passages.last.id, v1Id);
        expect(inputAfterTap.controller!.text, '我把信封递回柜台，低声问起旧港旧事。');
        expect(briefAfterTap.controller!.text, '保持警惕，引出新线索');
      },
    );

    testWidgets(
      '7. [H3] 候选切换已落库但舞台重载失败：自动重拉恢复；重拉亦失败时标待同步并阻断旧正文发送直至重拉对齐',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        final sc = stagePage.stageController;
        final shell = stagePage.shellController;

        final v1Id = sc.activeStage!.passages.last.id;
        await sc.regenerateLast();
        final v2Id = sc.activeStage!.passages.last.id;
        await tester.pumpAndSettle();
        expect(sc.activeStage!.passages.last.id, v2Id);

        // 7A. 后端已切到 v1，首次 reload 抛出 ReplyVariantSwitchedReloadFailure，自动重拉 loadSession 成功自愈
        gw.selectVariantCommitThenReloadFail = true;
        final loadCountBefore = gw.loadSessionCalls.length;
        final autoRecovered = await sc.selectReplyVariant(v1Id);
        await tester.pumpAndSettle();
        expect(autoRecovered, isTrue);
        expect(gw.loadSessionCalls.length, greaterThan(loadCountBefore));
        expect(sc.activeStage!.passages.last.id, v1Id);
        expect(sc.replyVariants.activeIndex, 0);
        expect(sc.needsStageResync, isFalse);

        // 7B. 后端已切回 v2，但首次 reload 与自动重拉均失败 -> 标记待同步、展示同步条并阻断基于旧 v1 的发送且保草稿
        gw.selectVariantCommitThenReloadFail = true;
        gw.loadSessionError = StateError('network down');
        final failedSwitch = await sc.selectReplyVariant(v2Id);
        await tester.pumpAndSettle();
        expect(failedSwitch, isFalse);
        expect(sc.isSwitchingReplyVariant, isFalse);
        expect(sc.needsStageResync, isTrue);
        expect(sc.activeStage!.passages.last.id, v1Id);
        expect(shell.statusToast, contains('重新同步'));
        expect(find.byKey(const Key('vela_stage_resync_bar')), findsOneWidget);

        // 此时尝试输入草稿并点发送 -> 拦截不发给后端、不清空草稿
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '基于旧画面误发的话',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();
        expect(gw.sendMessageCalls, isEmpty);
        final inputField = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(inputField.controller!.text, '基于旧画面误发的话');
        expect(
          await sc.sendMessage('直接调用也不放行'),
          SendMessageOutcome.cancelledOrStale,
        );
        expect(gw.sendMessageCalls, isEmpty);

        // 恢复网络后点击「重新同步」-> 画面切到最新 v2、同步条消失、恢复正常发送
        gw.loadSessionError = null;
        await tester.tap(find.byKey(const Key('vela_stage_resync_btn')));
        await tester.pumpAndSettle();
        expect(sc.needsStageResync, isFalse);
        expect(sc.activeStage!.passages.last.id, v2Id);
        expect(sc.replyVariants.activeIndex, 1);
        expect(find.byKey(const Key('vela_stage_resync_bar')), findsNothing);
        expect(inputField.controller!.text, '基于旧画面误发的话');

        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();
        expect(gw.sendMessageCalls, hasLength(1));
        expect(gw.sendMessageCalls.single.text, '基于旧画面误发的话');
      },
    );

    testWidgets(
      '8. [L1] 预审加载中禁止切换候选且不误清预审；预审已就绪允许切换并在切换成功后清理旧预审',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final sc = tester
            .widget<StagePage>(find.byType(StagePage))
            .stageController;

        final v1Id = sc.activeStage!.passages.last.id;
        await sc.regenerateLast();
        await tester.pumpAndSettle();

        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableDirector: true),
        );
        sc.syncNarrativePolicy(const NarrativePolicyVm(enableDirector: true));
        await sc.updateToggles(enableDirector: true, directorPreview: true);
        await tester.pumpAndSettle();

        final streamScroll = find
            .descendant(
              of: find.byKey(const Key('vela_stage_reading_stream')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_reply_variant_switcher')),
          260,
          scrollable: streamScroll,
        );
        await tester.pumpAndSettle();

        InkWell stepInk(String key) => tester.widget<InkWell>(
          find
              .descendant(
                of: find.byKey(Key(key)),
                matching: find.byType(InkWell),
              )
              .first,
        );

        // 8A. 预审加载中 -> 切换按钮禁用，直接调 selectReplyVariant / stepReplyVariant 被温和拦截且不误清预审
        final previewGate = Completer<sdk.DirectorPreviewResult>();
        gw.previewDirectorGate = previewGate;
        unawaited(
          sc.requestDirectorPreview(
            action: DirectorPreviewActionKind.sendMessage,
            content: '我推门望向码头',
            source: DirectorPreviewSource.composer,
          ),
        );
        await tester.pump();
        expect(sc.pendingDirectorPreview?.isLoading, isTrue);
        expect(stepInk('vela_reply_variant_prev').onTap, isNull);
        expect(stepInk('vela_reply_variant_next').onTap, isNull);
        expect(await sc.selectReplyVariant(v1Id), isFalse);
        expect(await sc.stepReplyVariant(-1), isFalse);
        expect(gw.selectVariantCalls, isEmpty);
        expect(sc.pendingDirectorPreview?.isLoading, isTrue);

        // 8B. 预审已就绪 -> 切换按钮重新启用
        gw.previewDirectorGate = null;
        final previewResult = await gw.previewDirector(
          'sess_wugang_1',
          content: '我推门望向码头',
        );
        previewGate.complete(previewResult);
        await tester.pumpAndSettle();
        expect(sc.pendingDirectorPreview?.isLoading, isFalse);
        expect(sc.pendingDirectorPreview?.result, isNotNull);
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_reply_variant_switcher')),
          260,
          scrollable: streamScroll,
        );
        await tester.pumpAndSettle();
        expect(stepInk('vela_reply_variant_prev').onTap, isNotNull);

        // 若后端切换命令报错失败，不提前销毁已就绪预审
        gw.selectVariantError = StateError('temporary switch failure');
        expect(await sc.selectReplyVariant(v1Id), isFalse);
        expect(sc.pendingDirectorPreview?.result, isNotNull);
        gw.selectVariantError = null;

        // 切换成功后清理旧预审
        await tester.ensureVisible(
          find.byKey(const Key('vela_reply_variant_prev')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_reply_variant_prev')));
        await tester.pumpAndSettle();
        expect(sc.activeStage!.passages.last.id, v1Id);
        expect(sc.pendingDirectorPreview, isNull);
      },
    );

    testWidgets(
      '9. [L2] 编辑保存与候选切换短时互斥、切换中禁单楼编辑/删除按钮，且 DemoVelariaGateway 编辑末楼遵循后端对称规则',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final sc = tester
            .widget<StagePage>(find.byType(StagePage))
            .stageController;

        final v1Id = sc.activeStage!.passages.last.id;
        await sc.regenerateLast();
        final v2Id = sc.activeStage!.passages.last.id;
        await tester.pumpAndSettle();

        final streamScroll = find
            .descendant(
              of: find.byKey(const Key('vela_stage_reading_stream')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(Key('vela_passage_dialogue_$v2Id')),
          260,
          scrollable: streamScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_passage_dialogue_$v2Id')));
        await tester.pumpAndSettle();

        InkWell actionInk(String key) => tester.widget<InkWell>(
          find
              .descendant(
                of: find.byKey(Key(key)),
                matching: find.byType(InkWell),
              )
              .first,
        );

        // 9A. 切换候选进行中 -> 禁用单楼编辑与删除按钮，且 editPassage / deleteFromPassage 被互斥拦截
        final switchGate = Completer<StageStateVm>();
        gw.selectVariantGate = switchGate;
        unawaited(sc.selectReplyVariant(v1Id));
        await tester.pump();
        expect(sc.isSwitchingReplyVariant, isTrue);
        expect(actionInk('vela_action_edit_$v2Id').onTap, isNull);
        expect(actionInk('vela_action_delete_$v2Id').onTap, isNull);
        expect(await sc.editPassage(v2Id, '并发修改'), isFalse);
        expect(await sc.deleteFromPassage(v2Id), isFalse);
        expect(gw.editPassageCalls, isEmpty);
        expect(gw.deletePassageCalls, isEmpty);

        gw.selectVariantGate = null;
        switchGate.complete(await gw.selectReplyVariant('sess_wugang_1', v1Id));
        await tester.pumpAndSettle();
        expect(sc.activeStage!.passages.last.id, v1Id);

        // 切回 v2 准备测试编辑在途互斥切换
        await sc.selectReplyVariant(v2Id);
        await tester.pumpAndSettle();
        expect(sc.activeStage!.passages.last.id, v2Id);

        // 9B. 编辑保存仍在途 -> 拦截候选切换与切换器按钮，防止迟到快照覆盖
        final editGate = Completer<StageStateVm>();
        gw.editPassageGate = editGate;
        unawaited(sc.editPassage(v2Id, '我手动润色了这一段末楼正文。'));
        await tester.pump();
        expect(sc.isMutatingPassage, isTrue);
        expect(actionInk('vela_reply_variant_prev').onTap, isNull);
        final selectCountBefore = gw.selectVariantCalls.length;
        expect(await sc.selectReplyVariant(v1Id), isFalse);
        expect(await sc.stepReplyVariant(-1), isFalse);
        expect(gw.selectVariantCalls.length, selectCountBefore);

        gw.editPassageGate = null;
        editGate.complete(
          await gw.editPassage('sess_wugang_1', v2Id, '我手动润色了这一段末楼正文。'),
        );
        await tester.pumpAndSettle();
        expect(sc.isMutatingPassage, isFalse);

        // 9C. DemoVelariaGateway 对称编辑规则：编辑后的末楼不再形成单向候选切换
        expect(sc.activeStage!.passages.last.content, '我手动润色了这一段末楼正文。');
        expect(sc.replyVariants.variants, hasLength(1));
        expect(sc.replyVariants.activeNodeId, v2Id);
        expect(
          find.byKey(const Key('vela_reply_variant_switcher')),
          findsNothing,
        );
        await expectLater(
          gw.selectReplyVariant('sess_wugang_1', v1Id),
          throwsA(
            isA<sdk.ApiFailure>().having(
              (e) => e.error.code,
              'code',
              'input.invalid',
            ),
          ),
        );

        // 在已编辑末楼上再重刷生成 v3，旧编辑稿 v2 不再混入候选池
        await sc.regenerateLast();
        await tester.pumpAndSettle();
        final v3Id = sc.activeStage!.passages.last.id;
        expect(
          sc.replyVariants.variants.map((v) => v.nodeId),
          isNot(contains(v2Id)),
        );
        expect(
          sc.replyVariants.variants.map((v) => v.nodeId),
          containsAll(<String>[v1Id, v3Id]),
        );
      },
    );

    testWidgets(
      '10. [L3] 统一末楼重刷资格判定：无开场白剧本首条模型回复下原生舞台与 StoryFrame.canReroll 均为 true，开场白均为 false',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: false));
        await tester.pumpAndSettle();

        final sc = tester
            .widget<StagePage>(find.byType(StagePage))
            .stageController;

        // 构造带微前端的剧本会话（先作为仅 1 条开场白的对照，再模拟无开场白首条模型回复）
        await gw.setSafeMode(false);
        final htmlId = await gw.uploadAsset(
          Uint8List.fromList(utf8.encode('<html><body>story</body></html>')),
          'text/html',
        );
        final baseStage = await gw.createSession(
          inlineScenario: Scenario(
            title: '无开场白直推剧目',
            openings: const <String>['序幕开场白。'],
            uiBundleAssetId: htmlId,
          ),
        );
        final sid = baseStage.session.id;

        // 10A. 仅含 1 条开场白且后端 listReplyVariants 返回空：原生舞台与 StoryFrame 均不可重刷
        final openingPassage = baseStage.passages.single;
        gw.overrideLoadedSessions[sid] = baseStage;
        gw.overrideReplyVariants[sid] = ReplyVariantsVm.empty;

        await sc.openSession(sid);
        await tester.pumpAndSettle();
        expect(sc.activeStage!.hasMicroFrontend, isTrue);
        expect(sc.activeStage!.passages, hasLength(1));
        expect(sc.canRerollLastPassage, isFalse);
        expect(sc.cardBridge.story?.snapshot?['canReroll'], isFalse);
        expect(
          find.byKey(Key('vela_action_reroll_${openingPassage.id}')),
          findsNothing,
        );

        // 10B. 无开场白剧本首条模型回复（1 楼且非玩家，后端 listReplyVariants 认定 activeNodeId == last.id）
        final firstModelReply = PassageVm(
          id: 'p_no_opening_reply_1',
          floor: 1,
          kind: StoryPassageKind.dialogue,
          speakerName: '沈清梧',
          content: '“没有序幕，便直接开戏吧。”',
          finishReason: FinishReasonKind.stop,
        );
        gw.overrideLoadedSessions[sid] = baseStage.copyWith(
          passages: <PassageVm>[firstModelReply],
          session: baseStage.session.copyWith(
            floorCount: 1,
            lastExcerpt: firstModelReply.content,
          ),
        );
        gw.overrideReplyVariants[sid] = const ReplyVariantsVm(
          parentCommitId: 'c_root',
          activeNodeId: 'p_no_opening_reply_1',
          activeIndex: 0,
          variants: <ReplyVariantVm>[
            ReplyVariantVm(
              nodeId: 'p_no_opening_reply_1',
              commitId: 'c_first_reply',
              createdAt: 1,
              preview: '“没有序幕，便直接开戏吧。”',
              finishReason: FinishReasonKind.stop,
            ),
          ],
        );

        await sc.openSession(sid);
        await tester.pumpAndSettle();

        expect(sc.activeStage!.passages, hasLength(1));
        expect(sc.canRerollLastPassage, isTrue);
        expect(sc.cardBridge.story?.snapshot?['canReroll'], isTrue);

        // 原生舞台展开该首条模型回复的操作栏，确认重刷与带指导重刷按钮可见
        await tester.tap(
          find.byKey(const Key('vela_passage_dialogue_p_no_opening_reply_1')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_action_reroll_p_no_opening_reply_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const Key('vela_action_reroll_guided_p_no_opening_reply_1'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '11. [H3 回归] 切换会话/分支失败时不提前清除 _stageSyncPending，旧舞台持续阻断发送直到成功切台或重拉',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final sc = tester
            .widget<StagePage>(find.byType(StagePage))
            .stageController;

        final v1Id = sc.activeStage!.passages.last.id;
        await sc.regenerateLast();
        await tester.pumpAndSettle();

        // 触发候选切换已落库但舞台重载失败 -> 进入待同步态
        gw.selectVariantCommitThenReloadFail = true;
        gw.loadSessionError = StateError('reload down');
        expect(await sc.selectReplyVariant(v1Id), isFalse);
        await tester.pumpAndSettle();
        expect(sc.needsStageResync, isTrue);
        expect(find.byKey(const Key('vela_stage_resync_bar')), findsOneWidget);

        final otherSessionId = (await gw.listSessions())
            .firstWhere((s) => s.id != 'sess_wugang_1')
            .id;

        // 尝试切往另一会话但加载失败 -> 停留在原舞台且绝不能提前清除 _stageSyncPending
        await sc.openSession(otherSessionId);
        await tester.pumpAndSettle();
        expect(sc.activeStage!.session.id, 'sess_wugang_1');
        expect(sc.needsStageResync, isTrue);
        expect(find.byKey(const Key('vela_stage_resync_bar')), findsOneWidget);
        expect(
          await sc.sendMessage('切换失败后不应恢复旧舞台发送权限'),
          SendMessageOutcome.cancelledOrStale,
        );
        expect(gw.sendMessageCalls, isEmpty);

        // 网络恢复并成功切到新会话 -> 新舞台快照生效后才清除 _stageSyncPending
        gw.loadSessionError = null;
        await sc.openSession(otherSessionId);
        await tester.pumpAndSettle();
        expect(sc.activeStage!.session.id, otherSessionId);
        expect(sc.needsStageResync, isFalse);
        expect(find.byKey(const Key('vela_stage_resync_bar')), findsNothing);
      },
    );

    testWidgets(
      '12. [H2 回归] 删除书签时即使 refreshBackstage=false 仍显式刷新回复候选并恢复切换器',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final sc = tester
            .widget<StagePage>(find.byType(StagePage))
            .stageController;

        final v1Id = sc.activeStage!.passages.last.id;
        await sc.regenerateLast();
        final v2Id = sc.activeStage!.passages.last.id;
        await tester.pumpAndSettle();
        expect(sc.replyVariants.variants, hasLength(2));

        // 模拟存在保留后续正文的书签导致当前 listReplyVariants 返回空
        await sc.createBookmark('后续书签');
        await tester.pumpAndSettle();
        final bookmark = sc.activeStage!.branches.firstWhere(
          (b) => b.isBookmark && b.name == '后续书签',
        );
        gw.overrideReplyVariants['sess_wugang_1'] = ReplyVariantsVm.empty;
        await sc.refreshReplyVariants();
        await tester.pumpAndSettle();
        expect(sc.replyVariants.variants, isEmpty);
        expect(
          find.byKey(const Key('vela_reply_variant_switcher')),
          findsNothing,
        );

        // 移除模拟阻断并删除书签：应立即触发 listReplyVariants 刷新并恢复 < 2/2 >
        gw.overrideReplyVariants.remove('sess_wugang_1');
        final listCallsBefore = gw.listVariantCalls.length;
        await sc.deleteBookmark(bookmark.id);
        await tester.pumpAndSettle();

        expect(gw.listVariantCalls.length, greaterThan(listCallsBefore));
        expect(sc.replyVariants.variants.map((v) => v.nodeId), <String>[
          v1Id,
          v2Id,
        ]);
        expect(sc.replyVariants.activeIndex, 1);

        final streamScroll = find
            .descendant(
              of: find.byKey(const Key('vela_stage_reading_stream')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_reply_variant_switcher')),
          260,
          scrollable: streamScroll,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_reply_variant_switcher')),
          findsOneWidget,
        );
        expect(find.text('2/2'), findsOneWidget);
      },
    );

    testWidgets(
      '13. [L3 回归] 无开场白首条 AI 回复即使 listReplyVariants 为空仍具备重刷资格（不依赖 activeNodeId）',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: false));
        await tester.pumpAndSettle();

        final sc = tester
            .widget<StagePage>(find.byType(StagePage))
            .stageController;

        await gw.setSafeMode(false);
        final htmlId = await gw.uploadAsset(
          Uint8List.fromList(utf8.encode('<html><body>story</body></html>')),
          'text/html',
        );
        final baseStage = await gw.createSession(
          inlineScenario: Scenario(
            title: '无开场白书签续写剧目',
            openings: const <String>[],
            uiBundleAssetId: htmlId,
          ),
        );
        final sid = baseStage.session.id;

        // 1 楼为非玩家 AI 回复，但后端 listReplyVariants 因书签保留后续正文返回空
        const firstAiReply = PassageVm(
          id: 'p_no_opening_bookmarked_1',
          floor: 1,
          kind: StoryPassageKind.dialogue,
          speakerName: '沈清梧',
          content: '“这是无开场白剧本的首条 AI 回复。”',
          modelName: 'mock-chat',
          finishReason: FinishReasonKind.stop,
          isOpening: false,
        );
        gw.overrideLoadedSessions[sid] = baseStage.copyWith(
          passages: const <PassageVm>[firstAiReply],
          session: baseStage.session.copyWith(
            floorCount: 1,
            lastExcerpt: firstAiReply.content,
          ),
        );
        gw.overrideReplyVariants[sid] = ReplyVariantsVm.empty;

        await sc.openSession(sid);
        await tester.pumpAndSettle();

        expect(sc.replyVariants.activeNodeId, isNull);
        expect(sc.replyVariants.variants, isEmpty);
        expect(sc.canRerollLastPassage, isTrue);
        expect(sc.cardBridge.story?.snapshot?['canReroll'], isTrue);

        await tester.tap(
          find.byKey(
            const Key('vela_passage_dialogue_p_no_opening_bookmarked_1'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_action_reroll_p_no_opening_bookmarked_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const Key('vela_action_reroll_guided_p_no_opening_bookmarked_1'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '14. [包 3 L1+L2 回归] 单楼开场白补抽后 isOpening 仍禁重刷；编辑过的无开场白单楼 AI 首楼仍可重刷',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack2TestGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: false));
        await tester.pumpAndSettle();

        final sc = tester
            .widget<StagePage>(find.byType(StagePage))
            .stageController;

        final baseStage = await gw.createSession(
          inlineScenario: const Scenario(
            title: 'isOpening 单一真相源验证',
            openings: <String>['雨落青石阶，雾港的铜钟刚敲过三响。'],
          ),
        );
        final sid = baseStage.session.id;

        // 14A. 单楼开场白即使补抽过史官（chronicleStatus == done + evolution），只要 isOpening == true 就不可重刷
        const backfilledOpening = PassageVm(
          id: 'p_opening_backfilled',
          floor: 1,
          kind: StoryPassageKind.narration,
          content: '雨落青石阶，雾港的铜钟刚敲过三响。',
          isOpening: true,
          chronicleStatus: 'done',
          evolution: EvolutionSummaryVm(
            worldChangesCount: 2,
            changeHighlights: <String>['归档 2 条世界事实变化'],
            chronicleStatus: 'done',
          ),
        );
        gw.overrideLoadedSessions[sid] = baseStage.copyWith(
          passages: const <PassageVm>[backfilledOpening],
          session: baseStage.session.copyWith(floorCount: 1),
        );
        gw.overrideReplyVariants[sid] = ReplyVariantsVm.empty;

        await sc.openSession(sid);
        await tester.pumpAndSettle();
        expect(sc.activeStage!.passages.single.isOpening, isTrue);
        expect(sc.canRerollLastPassage, isFalse);

        // 14B. 编辑过的无开场白单楼 AI 首楼（清空 modelName / finishReason / directorBrief / chronicleStatus），因 isOpening == false 仍可重刷
        const editedFirstAiReply = PassageVm(
          id: 'p_edited_first_ai',
          floor: 1,
          kind: StoryPassageKind.dialogue,
          speakerName: '沈清梧',
          content: '（已手动编辑的首条 AI 回复）',
          modelName: null,
          finishReason: null,
          directorBrief: null,
          chronicleStatus: null,
          isOpening: false,
        );
        gw.overrideLoadedSessions[sid] = baseStage.copyWith(
          passages: const <PassageVm>[editedFirstAiReply],
          session: baseStage.session.copyWith(floorCount: 1),
        );

        await sc.openSession(sid);
        await tester.pumpAndSettle();
        expect(sc.activeStage!.passages.single.isOpening, isFalse);
        expect(sc.canRerollLastPassage, isTrue);
      },
    );
  });
}
