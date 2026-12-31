import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'design/test_helpers.dart';

class _ControllableFaultGateway extends DemoVelariaGateway {
  Completer<void>? sendGate;
  Completer<void>? stopGate;
  Completer<void>? editGate;
  Completer<void>? deleteGate;
  Object? nextDeleteFailure;
  final Map<String, Object> failSendByText = <String, Object>{};
  int sendCalls = 0;
  int stopCalls = 0;
  int nextTurnCalls = 0;
  final List<bool> nextTurnRetryFlags = <bool>[];
  final List<(String passageId, String content)> edits =
      <(String, String)>[];
  final List<String> deletedFrom = <String>[];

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
    final gate = sendGate;
    if (gate != null) {
      sendGate = null;
      await gate.future;
    }
    final targetedFailure = failSendByText.remove(text);
    if (targetedFailure != null) {
      nextSendFailure = targetedFailure;
    }
    return super.sendMessage(
      sessionId,
      text,
      prePatch: prePatch,
      outcomeBrief: outcomeBrief,
      skipReply: skipReply,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      onStream: onStream,
    );
  }

  @override
  Future<bool> stopGeneration(String sessionId) async {
    stopCalls += 1;
    final gate = stopGate;
    if (gate != null) {
      stopGate = null;
      await gate.future;
    }
    return super.stopGeneration(sessionId);
  }

  @override
  Future<StageStateVm> nextTurn(
    String sessionId, {
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    bool retryPendingUser = false,
    StageStreamCallback? onStream,
  }) {
    nextTurnCalls += 1;
    nextTurnRetryFlags.add(retryPendingUser);
    return super.nextTurn(
      sessionId,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      retryPendingUser: retryPendingUser,
      onStream: onStream,
    );
  }

  @override
  Future<StageStateVm> editPassage(
    String sessionId,
    String passageId,
    String content,
  ) async {
    edits.add((passageId, content));
    final gate = editGate;
    if (gate != null) {
      editGate = null;
      await gate.future;
    }
    return super.editPassage(sessionId, passageId, content);
  }

  @override
  Future<StageStateVm> deleteFromPassage(
    String sessionId,
    String passageId,
  ) async {
    deletedFrom.add(passageId);
    final gate = deleteGate;
    if (gate != null) {
      deleteGate = null;
      await gate.future;
    }
    final failure = nextDeleteFailure;
    if (failure != null) {
      nextDeleteFailure = null;
      if (failure is PassageDeletedReloadFailure) {
        await super.deleteFromPassage(sessionId, passageId);
      }
      throw failure;
    }
    return super.deleteFromPassage(sessionId, passageId);
  }
}

void main() {
  group('发送容错方案 A+B 与楼层删除按钮', () {
    testWidgets(
      '1. 0 字失败 userReverted 自动撤销孤立用户楼并回填原话，且绝不覆盖用户新草稿',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _ControllableFaultGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final initialPassages = (await gw.loadSession('sess_wugang_1')).passages;
        final initialCount = initialPassages.length;

        // 场景 A1：输入框为空时，0 字失败回滚自动把原话退回输入框，孤立用户楼不落盘
        gw.nextSendFailure = StateError('网络超时');
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '我把黄铜钥匙放到柜台边。',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();

        final afterFail1 = await gw.loadSession('sess_wugang_1');
        expect(afterFail1.passages.length, initialCount);
        expect(
          afterFail1.passages.any((p) => p.content == '我把黄铜钥匙放到柜台边。'),
          isFalse,
        );
        final field1 = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(field1.controller?.text, '我把黄铜钥匙放到柜台边。');
        expect(
          find.text('回复未完成，原内容已退回输入框，可直接修改或重发'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('vela_stage_pending_user_bar')), findsNothing);

        // 场景 A2：发送期间用户已经开始打新草稿，0 字失败回滚绝不覆盖新草稿
        final gate = Completer<void>();
        gw.sendGate = gate;
        gw.nextSendFailure = StateError('连接断开');
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '第一次发出的旧内容',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();

        // 趁生成中用户输入新草稿
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '我已经在写的新草稿',
        );
        await tester.pump();

        gate.complete();
        await tester.pumpAndSettle();

        final afterFail2 = await gw.loadSession('sess_wugang_1');
        expect(afterFail2.passages.length, initialCount);
        final field2 = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(field2.controller?.text, '我已经在写的新草稿');

        // 场景 A3：0 字取消且后端回滚（userReverted == true）同样退回原话
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '还没出字就被取消的一句',
        );
        await tester.pump();
        gw.nextSendCancelRevert = true;
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();

        final afterCancel = await gw.loadSession('sess_wugang_1');
        expect(afterCancel.passages.length, initialCount);
        final field3 = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(field3.controller?.text, '还没出字就被取消的一句');
        expect(
          find.text('回复未完成，原内容已退回输入框，可直接修改或重发'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '2. 末楼为用户楼时在 360px 窄屏无溢出展示「上一条尚未回复」条，支持让 AI 回复 / 合并发送 / 退回输入框',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _ControllableFaultGateway();
        addTearDown(gw.dispose);

        // 先用未回滚失败留下一条孤立用户楼，模拟方案 B 的真实场景
        await gw.sendMessage('sess_wugang_1', '先敲了三下门。', skipReply: true);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 提示条显示，输入为空时不显示「合并发送」
        expect(
          find.byKey(const Key('vela_stage_pending_user_bar')),
          findsOneWidget,
        );
        expect(find.text('上一条尚未回复'), findsOneWidget);
        expect(
          find.byKey(const Key('vela_stage_retry_reply_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_stage_recall_user_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_stage_merge_send_btn')),
          findsNothing,
        );

        // 输入内容后立即显示「合并发送」，无溢出
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '又压低声音喊了她的名字。',
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('vela_stage_merge_send_btn')),
          findsOneWidget,
        );

        // 点击「退回输入框」：先删除末楼用户消息，并与已有草稿拼接保留，绝不丢字
        final lastBeforeRecall =
            (await gw.loadSession('sess_wugang_1')).passages.last;
        await tester.tap(find.byKey(const Key('vela_stage_recall_user_btn')));
        await tester.pumpAndSettle();

        expect(gw.deletedFrom, contains(lastBeforeRecall.id));
        expect(
          find.byKey(const Key('vela_stage_pending_user_bar')),
          findsNothing,
        );
        final recalledField = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(
          recalledField.controller?.text,
          '先敲了三下门。\n又压低声音喊了她的名字。',
        );

        // 再次制造末楼用户消息（未回滚失败）并测试「合并发送」
        gw.revertOnSendFailure = false;
        gw.nextSendFailure = StateError('偶发故障');
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '我先留在门廊外。',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_stage_pending_user_bar')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '顺手把雨伞收起来。',
        );
        await tester.pumpAndSettle();

        final prevNextTurn = gw.nextTurnCalls;
        final pendingUserBeforeMerge =
            (await gw.loadSession('sess_wugang_1')).passages.last;
        await tester.tap(find.byKey(const Key('vela_stage_merge_send_btn')));
        await tester.pumpAndSettle();

        expect(
          gw.edits.last,
          (pendingUserBeforeMerge.id, '我先留在门廊外。\n顺手把雨伞收起来。'),
        );
        expect(gw.nextTurnCalls, prevNextTurn + 1);
        final afterMerge = await gw.loadSession('sess_wugang_1');
        expect(afterMerge.passages.last.isUser, isFalse);
        expect(
          find.byKey(const Key('vela_stage_pending_user_bar')),
          findsNothing,
        );
        final fieldAfterMerge = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(fieldAfterMerge.controller?.text, isEmpty);

        // 再留一条孤立用户楼，测试「让 AI 回复」直接续演
        gw.nextSendFailure = StateError('再次偶发故障');
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '这次我直接推门进去。',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_stage_pending_user_bar')),
          findsOneWidget,
        );

        final beforeRetry = gw.nextTurnCalls;
        await tester.tap(find.byKey(const Key('vela_stage_retry_reply_btn')));
        await tester.pumpAndSettle();
        expect(gw.nextTurnCalls, beforeRetry + 1);
        expect(
          find.byKey(const Key('vela_stage_pending_user_bar')),
          findsNothing,
        );

        // 开启导演试戏预审时，「让 AI 回复」走试戏预审且预审展开期间隐藏待回复条
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableDirector: true),
        );
        await gw.updateStageToggles(
          'sess_wugang_1',
          enableDirector: true,
          directorPreview: true,
        );
        await gw.sendMessage('sess_wugang_1', '试戏前的一句。', skipReply: true);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_stage_pending_user_bar')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('vela_stage_retry_reply_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_stage_pending_user_bar')),
          findsNothing,
        );
        expect(find.byKey(const Key('vela_director_preview_card')), findsOneWidget);
      },
    );

    testWidgets(
      '3. 非 0 楼显示删除按钮，确认弹窗区分末楼与中间楼并正确调用 deleteFromPassage，0 楼不可删',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _ControllableFaultGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final stage = await gw.loadSession('sess_wugang_1');
        expect(stage.passages.length, greaterThanOrEqualTo(3));
        final firstOpening = stage.passages.first;
        final middlePassage = stage.passages[1];
        final lastPassage = stage.passages.last;
        final totalCount = stage.passages.length;

        // 1) 开场白（第 0 索引）展开操作条不应出现删除按钮
        final openingTile = find.byKey(
          Key('vela_stage_passage_${firstOpening.id}'),
        );
        await tester.scrollUntilVisible(
          openingTile,
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(openingTile);
        await tester.pumpAndSettle();
        expect(
          find.byKey(Key('vela_action_copy_${firstOpening.id}')),
          findsOneWidget,
        );
        expect(
          find.byKey(Key('vela_action_delete_${firstOpening.id}')),
          findsNothing,
        );

        // 2) 中间楼层点击删除 -> 弹出区间删除确认框（点取消不删除）
        final middleTile = find.byKey(
          Key('vela_stage_passage_${middlePassage.id}'),
        );
        await tester.scrollUntilVisible(
          middleTile,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(middleTile);
        await tester.pumpAndSettle();
        final middleDeleteBtn = find.byKey(
          Key('vela_action_delete_${middlePassage.id}'),
        );
        expect(middleDeleteBtn, findsOneWidget);
        await tester.tap(middleDeleteBtn);
        await tester.pumpAndSettle();

        final expectedRemaining = totalCount - 1;
        expect(
          find.text('从此层起删除共 $expectedRemaining 层记录？'),
          findsOneWidget,
        );
        expect(
          find.text(
            '将移除第 ${middlePassage.floor} 层及之后的全部内容，当前分支与世界状态同步回退。',
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(gw.deletedFrom, isEmpty);

        // 3) 末楼点击删除 -> 弹出单层确认框 -> 确认后调用 deleteFromPassage
        final lastTile = find.byKey(
          Key('vela_stage_passage_${lastPassage.id}'),
        );
        await tester.scrollUntilVisible(
          lastTile,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(lastTile);
        await tester.pumpAndSettle();
        final lastDeleteBtn = find.byKey(
          Key('vela_action_delete_${lastPassage.id}'),
        );
        expect(lastDeleteBtn, findsOneWidget);
        await tester.tap(lastDeleteBtn);
        await tester.pumpAndSettle();

        expect(find.text('删除此层消息？'), findsOneWidget);
        expect(find.text('将移除该条消息，世界状态同步回退。'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();

        expect(gw.deletedFrom, [lastPassage.id]);
        final afterLastDelete = await gw.loadSession('sess_wugang_1');
        expect(afterLastDelete.passages.length, totalCount - 1);

        // 4) 中间楼层确认删除 -> 截断至该层之前
        await tester.scrollUntilVisible(
          middleTile,
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(middleTile);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(Key('vela_action_delete_${middlePassage.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();

        expect(gw.deletedFrom, [lastPassage.id, middlePassage.id]);
        final afterMidDelete = await gw.loadSession('sess_wugang_1');
        expect(afterMidDelete.passages.length, 1);
      },
    );

    testWidgets(
      '4. 用户气泡在 360px 窄屏下 复制 / 编辑 / 删除 排在前列直接可见，AI 楼层保持 编辑 后接 删除',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var userDeleted = 0;
        var aiDeleted = 0;

        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: ListView(
                children: <Widget>[
                  StoryPassageTile(
                    id: 'u1',
                    kind: StoryPassageKind.player,
                    speakerName: '我',
                    content: '我提着马灯走上石阶。',
                    alwaysShowActions: true,
                    onCopy: () {},
                    onSpeak: () {},
                    onIllustrate: () {},
                    onBranch: () {},
                    onEdit: () {},
                    onDelete: () => userDeleted += 1,
                  ),
                  StoryPassageTile(
                    id: 'a1',
                    kind: StoryPassageKind.dialogue,
                    speakerName: '沈清梧',
                    content: '“今夜潮位比往常高半尺。”',
                    isLastPassage: true,
                    alwaysShowActions: true,
                    onCopy: () {},
                    onSpeak: () {},
                    onIllustrate: () {},
                    onReroll: () {},
                    onBranch: () {},
                    onEdit: () {},
                    onDelete: () => aiDeleted += 1,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 用户气泡按钮顺序：复制 → 编辑 → 删除 → 分叉，且前三个在 360px 内直接可见无需横滑
        final uCopy = tester.getRect(find.byKey(const Key('vela_action_copy_u1')));
        final uEdit = tester.getRect(find.byKey(const Key('vela_action_edit_u1')));
        final uDelete = tester.getRect(
          find.byKey(const Key('vela_action_delete_u1')),
        );
        final uBranch = tester.getRect(
          find.byKey(const Key('vela_action_branch_u1')),
        );

        expect(uCopy.left, lessThan(uEdit.left));
        expect(uEdit.left, lessThan(uDelete.left));
        expect(uDelete.left, lessThan(uBranch.left));
        expect(uCopy.left, greaterThanOrEqualTo(0));
        expect(uDelete.right, lessThanOrEqualTo(360.0));

        await tester.tap(find.byKey(const Key('vela_action_delete_u1')));
        await tester.pump();
        expect(userDeleted, 1);

        // AI 正文楼层：保持原顺序并在「编辑」后紧跟「删除」
        final aCopy = tester.getRect(find.byKey(const Key('vela_action_copy_a1')));
        final aSpeak = tester.getRect(
          find.byKey(const Key('vela_action_speak_a1')),
        );
        final aEdit = tester.getRect(find.byKey(const Key('vela_action_edit_a1')));
        final aDelete = tester.getRect(
          find.byKey(const Key('vela_action_delete_a1')),
        );
        expect(aCopy.left, lessThan(aSpeak.left));
        expect(aSpeak.left, lessThan(aEdit.left));
        expect(aEdit.left, lessThan(aDelete.left));

        // 确认 AI 删除回调有效（先滚入可见）
        await tester.ensureVisible(
          find.byKey(const Key('vela_action_delete_a1')),
        );
        await tester.tap(find.byKey(const Key('vela_action_delete_a1')));
        await tester.pump();
        expect(aiDeleted, 1);
      },
    );

    testWidgets(
      '5. H1：真实点击停止按钮触发 0 字回滚且 stopGeneration 尚未结束时，输入框仍自动恢复原稿并提示',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _ControllableFaultGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final initialCount =
            (await gw.loadSession('sess_wugang_1')).passages.length;
        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        final sc = stagePage.stageController;

        final sendGate = Completer<void>();
        final stopGate = Completer<void>();
        gw.sendGate = sendGate;
        gw.stopGate = stopGate;
        gw.nextSendCancelRevert = true;

        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '趁潮水未涨前把信塞进门缝。',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        // 越过 700ms 停止防误触锁
        await tester.pump(const Duration(milliseconds: 750));

        expect(find.byKey(const Key('vela_stage_stop_btn')), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_stage_stop_btn')));
        await tester.pump();

        expect(gw.stopCalls, 1);
        expect(sc.isSwitchingSession, isTrue);
        expect(sc.isSessionTransitioning, isFalse);

        // stopGeneration 尚未完成时，流式先以 userReverted=true 返回
        sendGate.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final fieldWhileStopping = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(fieldWhileStopping.controller?.text, '趁潮水未涨前把信塞进门缝。');
        expect(
          find.text('回复未完成，原内容已退回输入框，可直接修改或重发'),
          findsOneWidget,
        );

        stopGate.complete();
        await tester.pumpAndSettle();

        final afterStop = await gw.loadSession('sess_wugang_1');
        expect(afterStop.passages.length, initialCount);
        final fieldAfterStop = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(fieldAfterStop.controller?.text, '趁潮水未涨前把信塞进门缝。');
      },
    );

    testWidgets(
      '6. H2：合并发送 editPassage 挂起期间阻止并发普通发送与续一轮，不产生重复用户楼',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _ControllableFaultGateway();
        addTearDown(gw.dispose);

        await gw.sendMessage('sess_wugang_1', '先敲了三下门。', skipReply: true);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '顺手把灯提起来。',
        );
        await tester.pumpAndSettle();

        final editGate = Completer<void>();
        gw.editGate = editGate;
        final prevSendCalls = gw.sendCalls;
        final prevNextTurnCalls = gw.nextTurnCalls;

        await tester.tap(find.byKey(const Key('vela_stage_merge_send_btn')));
        await tester.pump();

        // editPassage 尚在途，尝试并发点击普通发送与续一轮均应被拦截
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        final nextTurnFinder = find.byKey(
          const Key('vela_stage_next_turn_btn'),
        );
        expect(nextTurnFinder, findsWidgets);
        await tester.tap(nextTurnFinder.first);
        await tester.pump();

        expect(gw.sendCalls, prevSendCalls);
        expect(gw.nextTurnCalls, prevNextTurnCalls);

        editGate.complete();
        await tester.pumpAndSettle();

        expect(gw.sendCalls, prevSendCalls);
        expect(gw.nextTurnCalls, prevNextTurnCalls + 1);
        final afterMerge = await gw.loadSession('sess_wugang_1');
        final userPassages = afterMerge.passages
            .where((p) => p.content.contains('先敲了三下门。') || p.content.contains('顺手把灯提起来。'))
            .toList();
        expect(userPassages.length, 1);
        expect(userPassages.single.content, '先敲了三下门。\n顺手把灯提起来。');
      },
    );

    testWidgets(
      '7. H3：退回输入框在删楼后刷新失败或等待期间切换会话时均不丢稿',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _ControllableFaultGateway();
        addTearDown(gw.dispose);

        await gw.sendMessage('sess_wugang_1', '别让这段话丢掉。', skipReply: true);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 场景 A：删楼成功但 reload 抛出 PassageDeletedReloadFailure，仍恢复原稿不丢字
        gw.nextDeleteFailure = PassageDeletedReloadFailure(
          StateError('快照刷新超时'),
        );
        await tester.tap(find.byKey(const Key('vela_stage_recall_user_btn')));
        await tester.pumpAndSettle();

        expect(
          find.text('已删除楼层，但刷新舞台失败，请稍后重试'),
          findsOneWidget,
        );
        final fieldAfterReloadFail = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(fieldAfterReloadFail.controller?.text, '别让这段话丢掉。');
        expect(
          (await gw.loadSession('sess_wugang_1')).passages.any(
            (p) => p.content == '别让这段话丢掉。',
          ),
          isFalse,
        );

        // 场景 B：退回输入框挂起期间切到另一会话，被撤回文本落入原会话草稿并在切回后自动显示
        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        final sc = stagePage.stageController;
        await gw.sendMessage(
          'sess_wugang_1',
          '切会话也不该丢的草稿。',
          skipReply: true,
        );
        await sc.openSession('sess_wugang_1');
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '已写一半的新内容',
        );
        await tester.pumpAndSettle();

        final deleteGate = Completer<void>();
        gw.deleteGate = deleteGate;
        await tester.tap(find.byKey(const Key('vela_stage_recall_user_btn')));
        await tester.pump();

        // 等待删楼完成前切去白露会话
        unawaited(sc.openSession('sess_bailu_1'));
        await tester.pumpAndSettle();
        expect(sc.activeStage?.session.id, 'sess_bailu_1');

        deleteGate.complete();
        await tester.pumpAndSettle();

        // 不污染白露会话输入框
        final bailuField = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(bailuField.controller?.text, isEmpty);

        // 切回雾港会话后自动恢复「撤回原稿 + 原草稿」
        await sc.openSession('sess_wugang_1');
        await tester.pumpAndSettle();
        final restoredWugangField = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(
          restoredWugangField.controller?.text,
          '切会话也不该丢的草稿。\n已写一半的新内容',
        );
      },
    );

    testWidgets(
      '8. L1+L3：不同 userReverted 去向提示准确，且无开场白首条用户楼允许删除',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _ControllableFaultGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // L1-a：输入框已有新草稿时，reverted 不覆盖并提示保留当前草稿
        final draftGate = Completer<void>();
        gw.sendGate = draftGate;
        gw.nextSendFailure = StateError('网络中断');
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '将被撤销的旧句',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();

        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '用户已开始写的新草稿',
        );
        await tester.pump();
        draftGate.complete();
        await tester.pumpAndSettle();

        final keptField = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(keptField.controller?.text, '用户已开始写的新草稿');
        expect(
          find.text('回复未完成，原消息已撤销，已保留当前草稿'),
          findsOneWidget,
        );

        // L1-b：待发队列出队触发 reverted 时放回待发队列并提示放回待发队列
        final firstSendGate = Completer<void>();
        gw.sendGate = firstSendGate;
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '先发第一条正常推进',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();

        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '队列里的第二条消息',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_queue_btn')));
        await tester.pump();
        expect(find.text('待发 · 队列里的第二条消息'), findsOneWidget);

        gw.failSendByText['队列里的第二条消息'] = StateError('队列发送 0 字失败');
        firstSendGate.complete();
        await tester.pumpAndSettle();

        final afterQueueRevert = await gw.loadSession('sess_wugang_1');
        expect(
          afterQueueRevert.passages.any((p) => p.content == '先发第一条正常推进'),
          isTrue,
        );
        expect(
          afterQueueRevert.passages.any((p) => p.content == '队列里的第二条消息'),
          isFalse,
        );
        expect(find.text('暂挂 · 队列里的第二条消息'), findsOneWidget);
        expect(
          find.text('回复未完成，原内容已放回待发队列'),
          findsOneWidget,
        );

        // L3：无开场白剧目且首条（idx == 0）为用户楼时展示删除按钮并可删除
        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        final sc = stagePage.stageController;
        final beforeClear = await gw.loadSession('sess_wugang_1');
        await gw.deleteFromPassage('sess_wugang_1', beforeClear.passages.first.id);
        await gw.sendMessage('sess_wugang_1', '无开场白的首条用户消息');
        await sc.openSession('sess_wugang_1');
        await tester.pumpAndSettle();

        final noOpeningStage = await gw.loadSession('sess_wugang_1');
        final firstUser = noOpeningStage.passages.first;
        expect(firstUser.isUser, isTrue);
        expect(firstUser.floor, 1);

        final firstUserTile = find.byKey(
          Key('vela_stage_passage_${firstUser.id}'),
        );
        await tester.scrollUntilVisible(
          firstUserTile,
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(firstUserTile);
        await tester.pumpAndSettle();

        final deleteBtn = find.byKey(Key('vela_action_delete_${firstUser.id}'));
        expect(deleteBtn, findsOneWidget);
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();

        expect(gw.deletedFrom, contains(firstUser.id));
        expect((await gw.loadSession('sess_wugang_1')).passages, isEmpty);
      },
    );
  });
}
