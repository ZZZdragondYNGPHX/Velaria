import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';

class _DirectorTestGateway extends DemoVelariaGateway {
  Completer<void>? previewGate;
  Completer<void>? sendGate;
  bool forcePreviewStaleOnSend = false;
  bool forceSendFailure = false;
  bool forceDegradedBrief = false;
  int previewCallCount = 0;
  final List<String?> previewContents = <String?>[];
  final List<String?> previewGuidances = <String?>[];
  final List<String?> avoidSummaries = <String?>[];
  final List<String?> discardedPreviewIds = <String?>[];
  String? lastSendPreviewId;
  String? lastSendText;
  String? lastSendOutcomeBrief;
  sdk.DirectorBriefPatch? lastSendOverride;
  final List<sdk.AvoidanceAnchor> injectedAnchors = <sdk.AvoidanceAnchor>[];

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    final base = await super.loadSession(sessionId);
    if (injectedAnchors.isEmpty) return base;
    return base.copyWith(avoidanceAnchors: injectedAnchors);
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
    previewCallCount += 1;
    previewContents.add(content);
    previewGuidances.add(guidance);
    avoidSummaries.add(avoidSummary);
    final gate = previewGate;
    previewGate = null;
    if (gate != null) {
      await gate.future;
    }
    final res = await super.previewDirector(
      sessionId,
      content: content,
      guidance: guidance,
      profileId: profileId,
      regenerate: regenerate,
      retryPendingUser: retryPendingUser,
      avoidSummary: avoidSummary,
    );
    if (!forceDegradedBrief) return res;
    forceDegradedBrief = false;
    final b = res.brief;
    return sdk.DirectorPreviewResult(
      previewId: res.previewId,
      brief: sdk.DirectorBrief(
        beat: b.beat,
        sceneAnchor: b.sceneAnchor,
        dramaticFocus: b.dramaticFocus,
        adjudication: b.adjudication,
        riskGuards: b.riskGuards,
        preloadedSkills: b.preloadedSkills,
        trackerSummary: b.trackerSummary,
        usedModel: b.usedModel,
        elapsedMs: b.elapsedMs,
        degraded: true,
      ),
      dice: res.dice,
      tools: res.tools,
      pendingTrackers: res.pendingTrackers,
      matchedSkills: res.matchedSkills,
    );
  }

  @override
  Future<bool> discardDirectorPreview(
    String sessionId, {
    String? previewId,
  }) async {
    discardedPreviewIds.add(previewId);
    return super.discardDirectorPreview(sessionId, previewId: previewId);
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
    lastSendPreviewId = directorPreviewId;
    lastSendText = text;
    lastSendOutcomeBrief = outcomeBrief;
    lastSendOverride = directorBriefOverride;
    final gate = sendGate;
    sendGate = null;
    if (gate != null) {
      await gate.future;
    }
    if (forceSendFailure) {
      forceSendFailure = false;
      throw StateError('模拟发送失败');
    }
    if (forcePreviewStaleOnSend) {
      forcePreviewStaleOnSend = false;
      throw const sdk.ApiFailure(
        sdk.ApiError(
          code: 'director.preview_stale',
          message: '导演预审已过期或与当前会话状态不符。',
        ),
      );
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
}

void main() {
  group('Phase 1 片场导演全链路前端体验测试', () {
    testWidgets('1. 设置页片场导演槽位、全局避雷便签与旧事实体检彻底移除', (tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _DirectorTestGateway();
      addTearDown(gw.dispose);
      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('vela_settings_tab_extensionsAndScripts')),
      );
      await tester.pumpAndSettle();

      // 旧事实体检与裁决模型已彻底清除
      expect(find.text('事实体检与裁决'), findsNothing);
      expect(find.text('裁决模型'), findsNothing);
      expect(find.byKey(const Key('vela_policy_factcheck')), findsNothing);
      expect(find.byKey(const Key('vela_slot_row_fact_check')), findsNothing);

      // 新片场导演模块与更新后的内置工具文案
      expect(find.text('片场导演'), findsOneWidget);
      expect(find.text('可选导演模型'), findsOneWidget);
      expect(find.textContaining('开启片场导演后由导演代跑工具'), findsOneWidget);
      expect(find.byKey(const Key('vela_slot_row_director')), findsNothing);

      // 开启片场导演 -> 展开导演模型槽位（默认规则预装）与全局避雷便签
      await tester.tap(find.byKey(const Key('vela_policy_director')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_slot_row_director')), findsOneWidget);
      expect(find.text('未指定（规则预装）'), findsOneWidget);
      expect(find.text('全局避雷便签'), findsOneWidget);

      // 展开全局避雷便签并新增、启停、删除
      await tester.tap(
        find.byKey(const Key('vela_global_director_notes_header')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('vela_global_director_note_input')),
        '严禁替主角抢答或擅自拍板',
      );
      await tester.tap(find.byKey(const Key('vela_global_director_note_add')));
      await tester.pumpAndSettle();

      expect(find.text('严禁替主角抢答或擅自拍板'), findsOneWidget);
      var policy = await gw.loadNarrativePolicy();
      expect(policy.enableDirector, isTrue);
      expect(policy.directorNotes.length, 1);
      expect(policy.directorNotes.single.enabled, isTrue);

      // 暂停便签
      await tester.tap(
        find.byKey(const Key('vela_global_director_note_toggle_0')),
      );
      await tester.pumpAndSettle();
      policy = await gw.loadNarrativePolicy();
      expect(policy.directorNotes.single.enabled, isFalse);

      // 删除便签
      await tester.tap(
        find.byKey(const Key('vela_global_director_note_delete_0')),
      );
      await tester.pumpAndSettle();
      policy = await gw.loadNarrativePolicy();
      expect(policy.directorNotes, isEmpty);
    });

    testWidgets('2. 单局配置：片场导演模式切换、本局避雷便签与隐式避雷雷达', (tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _DirectorTestGateway()
        ..injectedAnchors.addAll(const <sdk.AvoidanceAnchor>[
          sdk.AvoidanceAnchor(
            id: 'anc_1',
            depth: 4,
            reason: 'regenerate',
            summary: '避免重复直接摊牌信件来源',
            ttlTurns: 6,
            turnsElapsed: 1,
          ),
          sdk.AvoidanceAnchor(
            id: 'anc_2',
            depth: 4,
            reason: 'rewrite',
            summary: '避免越权抢答主角心理',
            ttlTurns: 5,
            turnsElapsed: 2,
          ),
          sdk.AvoidanceAnchor(
            id: 'anc_3',
            depth: 4,
            reason: 'custom',
            summary: '其他避雷',
            ttlTurns: 4,
            turnsElapsed: 1,
          ),
        ]);
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles('sess_wugang_1', enableDirector: true);

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_stage_config_pill')));
      await tester.pumpAndSettle();

      expect(find.text('本局事实体检'), findsNothing);
      expect(find.text('本局片场导演'), findsOneWidget);
      expect(
        find.byKey(const Key('vela_session_director_mode')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('vela_session_avoidance_radar')),
        findsOneWidget,
      );
      expect(find.text('连刷避雷 · 剩余 5 轮'), findsOneWidget);
      expect(find.text('删改避雷 · 剩余 3 轮'), findsOneWidget);
      expect(find.text('避雷 · 剩余 3 轮'), findsOneWidget);

      // 切换为纯场记模式
      await tester.tap(find.text('纯场记'));
      await tester.pumpAndSettle();
      expect(
        (await gw.loadSession('sess_wugang_1')).directorMode,
        sdk.DirectorMode.stagehand,
      );

      // 添加本局避雷便签
      await tester.tap(
        find.byKey(const Key('vela_session_director_notes_header')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('vela_session_director_note_input')),
        '保持潮湿夜雨氛围',
      );
      await tester.tap(find.byKey(const Key('vela_session_director_note_add')));
      await tester.pumpAndSettle();

      final updated = await gw.loadSession('sess_wugang_1');
      expect(updated.directorNotes.single.text, '保持潮湿夜雨氛围');
    });

    testWidgets('3. 预审开关与「本轮导演台本」预审卡：加载/换一版/微调开拍/取消保草稿/过期清除', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _DirectorTestGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles('sess_wugang_1', enableDirector: true);

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      // 开启导演后输入舱显示「预审」开关芯片，默认关闭
      final previewToggle = find.byKey(
        const Key('vela_stage_director_preview_toggle'),
      );
      expect(previewToggle, findsOneWidget);
      await tester.tap(previewToggle);
      await tester.pumpAndSettle();
      expect((await gw.loadSession('sess_wugang_1')).directorPreview, isTrue);

      // 输入行动并点击发送 -> 先显示加载卡，不直接写入玩家楼
      final beforePassages =
          (await gw.loadSession('sess_wugang_1')).passages.length;
      final previewGate = Completer<void>();
      gw.previewGate = previewGate;
      await tester.enterText(
        find.byKey(const Key('vela_stage_input_field')),
        '我顺手做一次检定，打量窗外提灯人影。',
      );
      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.pump();

      expect(
        find.byKey(const Key('vela_director_preview_loading')),
        findsOneWidget,
      );
      expect(find.text('导演准备台本中…'), findsOneWidget);
      expect(
        (await gw.loadSession('sess_wugang_1')).passages.length,
        beforePassages,
      );

      // 放行预审 -> 渲染「本轮导演台本」预审卡（未绑定模型 -> 本地规则预装）
      previewGate.complete();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsOneWidget,
      );
      expect(find.text('本轮导演台本'), findsOneWidget);
      expect(find.text('深挖当下'), findsOneWidget);
      expect(find.textContaining('本地规则预装'), findsOneWidget);

      // 点击「换一版」-> 携带当前戏眼/裁定作为 avoidSummary 重新预审
      await tester.tap(
        find.byKey(const Key('vela_director_preview_reroll_btn')),
      );
      await tester.pumpAndSettle();
      expect(gw.avoidSummaries.length, 2);
      expect(gw.avoidSummaries.last, isNotNull);
      expect(gw.avoidSummaries.last, isNotEmpty);
      expect(find.text('顺势转折'), findsOneWidget);

      // 点击「取消」-> 调 discardDirectorPreview 收起卡片并保留玩家草稿
      await tester.tap(
        find.byKey(const Key('vela_director_preview_cancel_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_director_preview_card')), findsNothing);
      expect(gw.discardedPreviewIds, isNotEmpty);
      final draftField = tester.widget<TextField>(
        find.byKey(const Key('vela_stage_input_field')),
      );
      expect(draftField.controller?.text, '我顺手做一次检定，打量窗外提灯人影。');

      // 再次发起预审，原位微调戏眼与裁定后点击「开拍」
      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('vela_director_preview_focus_input')),
        '先让沈清梧听见巷口靴声，再由我决定是否熄灯。',
      );
      await tester.enterText(
        find.byKey(const Key('vela_director_preview_adjudication_input')),
        '观察检定成功：看清提灯上刻着潮汐司徽记。',
      );
      await tester.tap(
        find.byKey(const Key('vela_director_preview_confirm_btn')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vela_director_preview_card')), findsNothing);
      expect(gw.lastSendPreviewId, isNotNull);
      expect(
        gw.lastSendOverride?.dramaticFocus,
        '先让沈清梧听见巷口靴声，再由我决定是否熄灯。',
      );
      expect(
        gw.lastSendOverride?.adjudication,
        '观察检定成功：看清提灯上刻着潮汐司徽记。',
      );
      final latestStage = await gw.loadSession('sess_wugang_1');
      expect(latestStage.passages.length, beforePassages + 2);
      expect(
        latestStage.passages.last.directorBrief?.dramaticFocus,
        '先让沈清梧听见巷口靴声，再由我决定是否熄灯。',
      );

      // 模拟 director.preview_stale 错误 -> 自动清除旧卡片并保留草稿
      await tester.enterText(
        find.byKey(const Key('vela_stage_input_field')),
        '我轻敲柜台试探反应。',
      );
      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsOneWidget,
      );
      gw.forcePreviewStaleOnSend = true;
      await tester.tap(
        find.byKey(const Key('vela_director_preview_confirm_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_director_preview_card')), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
            .controller
            ?.text,
        '我轻敲柜台试探反应。',
      );
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('4. 段落侧边 1 行可折叠「导演场记」微标展开与旧合理性朱批已移除', (tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _DirectorTestGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(
          enableSilentHistorian: true,
          enableDirector: true,
        ),
      );
      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      // 滚到第 4 层段落：默认折叠显示 1 行「场记 · 深挖当下 · …」，详情卡未展开
      final logToggle = find.byKey(const Key('vela_director_log_toggle_p_4'));
      await tester.scrollUntilVisible(
        logToggle,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(logToggle, findsOneWidget);
      expect(find.textContaining('场记 · 深挖当下'), findsOneWidget);
      expect(
        find.byKey(const Key('vela_director_log_card_p_4')),
        findsNothing,
      );

      // 点击展开显示只读导演场记卡
      await tester.tap(logToggle);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_director_log_card_p_4')),
        findsOneWidget,
      );
      expect(find.text('现状锚点'), findsOneWidget);
      expect(find.text('戏眼'), findsOneWidget);
      expect(find.text('裁定'), findsOneWidget);
      expect(find.text('防穿帮'), findsOneWidget);
      expect(find.text('技艺 · 旧书古籍鉴真'), findsOneWidget);
      expect(find.textContaining('deepseek-chat · 420ms'), findsOneWidget);

      // 点击演化微标：无旧「合理性朱批」或「忽略」入口
      await tester.tap(find.byKey(const Key('vela_evolution_glyph_p_4')));
      await tester.pumpAndSettle();
      expect(find.text('合理性朱批'), findsNothing);
      expect(find.text('忽略'), findsNothing);
    });

    testWidgets('5. 纯场记模式隐藏戏眼输入框，且切换会话自动清除旧预审卡', (tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _DirectorTestGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.stagehand,
        directorPreview: true,
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      // 纯场记模式下点击续一轮触发预审 -> 隐藏「戏眼」，仅保留「裁定」
      await tester.tap(find.byKey(const Key('vela_stage_next_turn_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('vela_director_preview_focus_input')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('vela_director_preview_adjudication_input')),
        findsOneWidget,
      );

      // 离开舞台返回开场页 -> 自动清理旧预审卡
      await tester.tap(find.byTooltip('返回开场页'));
      await tester.pumpAndSettle();
      expect(gw.discardedPreviewIds, isNotEmpty);
    });

    testWidgets('6. B1：切视角 / 切导演模式立即撤销旧预审并丢弃迟到预审结果', (tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _DirectorTestGateway();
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

      // 发起预审并卡在加载中
      final staleGate = Completer<void>();
      gw.previewGate = staleGate;
      await tester.enterText(
        find.byKey(const Key('vela_stage_input_field')),
        '观察暗格里的账本。',
      );
      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.pump();
      expect(
        find.byKey(const Key('vela_director_preview_loading')),
        findsOneWidget,
      );

      // 打开幕后抽屉并从角色视角切换至上帝全知视角 -> 立即清除预审
      await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('上帝全知视角'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('vela_director_preview_loading')),
        findsNothing,
      );
      expect(find.byKey(const Key('vela_director_preview_card')), findsNothing);
      final discardCountAfterSwitch = gw.discardedPreviewIds.length;
      expect(discardCountAfterSwitch, greaterThan(0));

      // 迟到的旧视角预审返回 -> 被彻底丢弃并通知后端 discard
      staleGate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_director_preview_card')), findsNothing);
      expect(
        gw.discardedPreviewIds.length,
        greaterThan(discardCountAfterSwitch),
      );

      // 新视角重新预审成功后，切导演模式为纯场记 -> 立即撤销旧预审
      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('vela_stage_config_pill')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('纯场记'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vela_director_preview_card')), findsNothing);
    });

    testWidgets('7. H2 & H3：普通发送带 outcomeBrief 进预审、预审期间改输入不丢稿、失败不覆盖新草稿', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _DirectorTestGateway();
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

      // 打开幕后导向并填写内容与导向 -> 发送进入预审
      await tester.tap(find.byTooltip('幕后导向'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('vela_outcome_brief')),
        '先试探沈清梧对密信的反应',
      );
      await tester.enterText(
        find.byKey(const Key('vela_stage_input_field')),
        '输入版本 A：把信封推过柜台。',
      );
      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.pumpAndSettle();

      // H3：outcomeBrief 作为 guidance 传给 previewDirector
      expect(gw.previewCallCount, 1);
      expect(gw.previewContents.last, '输入版本 A：把信封推过柜台。');
      expect(gw.previewGuidances.last, '先试探沈清梧对密信的反应');
      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsOneWidget,
      );

      // H2：预审查看期间把输入修改为新内容 B，点击「开拍」绝不丢弃 B，而是保留 B 并重新预审
      await tester.enterText(
        find.byKey(const Key('vela_stage_input_field')),
        '输入版本 B：先把信封收进袖中再问她。',
      );
      await tester.tap(
        find.byKey(const Key('vela_director_preview_confirm_btn')),
      );
      await tester.pumpAndSettle();

      expect(gw.lastSendText, isNull);
      expect(gw.previewCallCount, 2);
      expect(gw.previewContents.last, '输入版本 B：先把信封收进袖中再问她。');
      expect(gw.previewGuidances.last, '先试探沈清梧对密信的反应');
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
            .controller
            ?.text,
        '输入版本 B：先把信封收进袖中再问她。',
      );
      expect(find.text('输入已更新，已按新内容重新预审'), findsOneWidget);

      // 模拟开拍期间用户键入新草稿 C 且本次开拍失败 -> 不得用旧快照 B 覆盖 C
      final failGate = Completer<void>();
      gw.sendGate = failGate;
      gw.forceSendFailure = true;
      await tester.tap(
        find.byKey(const Key('vela_director_preview_confirm_btn')),
      );
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('vela_stage_input_field')),
        '新草稿 C',
      );
      failGate.complete();
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
            .controller
            ?.text,
        '新草稿 C',
      );
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('8. H4：待发队列出队与物品栏快捷互动均走试戏预审，确认开拍不二次预审', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _DirectorTestGateway();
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

      // 1) 物品栏快捷互动走试戏预审
      await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
      await tester.pumpAndSettle();
      final stageBefore = await gw.loadSession('sess_wugang_1');
      final firstItem = stageBefore.inventory.first;
      final firstItemName = firstItem.name;
      final itemFinder = find.byKey(Key('vela_inv_item_${firstItem.id}'));
      final backstageScrollable = find
          .descendant(
            of: find.byKey(const Key('vela_backstage_world_tab')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        itemFinder,
        180,
        scrollable: backstageScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(itemFinder);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_inv_use_button')),
        180,
        scrollable: backstageScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_inv_use_button')));
      await tester.pumpAndSettle();

      expect(gw.previewCallCount, 1);
      expect(gw.previewContents.last, contains(firstItemName));
      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('vela_director_preview_pending_text')),
        findsOneWidget,
      );

      // 确认开拍 -> 进入生成并卡住，以便排队一条待发消息
      final sendGate = Completer<void>();
      gw.sendGate = sendGate;
      await tester.tap(
        find.byKey(const Key('vela_director_preview_confirm_btn')),
      );
      await tester.pump();
      // 确认开拍不得触发二次预审
      expect(gw.previewCallCount, 1);

      // 2) 生成中加入待发队列，待上一轮结束后出队应先展示预审卡并保留文本
      await tester.enterText(
        find.byKey(const Key('vela_stage_input_field')),
        '队列里的下一句行动',
      );
      await tester.tap(find.byKey(const Key('vela_queue_btn')));
      await tester.pump();
      expect(find.textContaining('待发 · 队列里的下一句行动'), findsOneWidget);

      sendGate.complete();
      await tester.pumpAndSettle();

      expect(gw.previewCallCount, 2);
      expect(gw.previewContents.last, '队列里的下一句行动');
      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsOneWidget,
      );
      expect(find.text('待发内容：队列里的下一句行动'), findsOneWidget);

      // 点击取消 -> 保留为暂挂待发条目不丢稿
      await tester.tap(
        find.byKey(const Key('vela_director_preview_cancel_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_director_preview_card')), findsNothing);
      expect(find.textContaining('暂挂 · 队列里的下一句行动'), findsOneWidget);
    });

    testWidgets('9. H5 & L4 & L5：加载中防重复发送竞态、降级标签与无 warnings=1 残留', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _DirectorTestGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorPreview: true,
      );

      // L5：演示开发日志不再包含旧 warnings=1 残留，且直发对齐 outcomeBrief
      final logs = await gw.listDevLogs();
      expect(
        logs.any((l) => l.details?.contains('warnings=1') == true),
        isFalse,
      );
      final directStage = await gw.sendMessage(
        'sess_wugang_1',
        '直发测试',
        outcomeBrief: '保留悬念不要揭底',
      );
      expect(
        directStage.passages.last.directorBrief?.dramaticFocus,
        contains('保留悬念不要揭底'),
      );
      expect(directStage.passages.last.directorBrief?.usedModel, isNull);
      expect(directStage.passages.last.directorBrief?.degraded, isFalse);

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      // H5：加载中重复点击发送/按 Enter 均被忽略，仅发一次预审请求
      final gate = Completer<void>();
      gw.previewGate = gate;
      gw.forceDegradedBrief = true;
      await tester.enterText(
        find.byKey(const Key('vela_stage_input_field')),
        '先在门外听动静。',
      );
      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.pump();
      expect(gw.previewCallCount, 1);

      // 再次点击发送与按 Enter -> 直接忽略
      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(gw.previewCallCount, 1);
      expect(
        find.byKey(const Key('vela_director_preview_loading')),
        findsOneWidget,
      );

      // 放行首次预审 -> 正常渲染且展示「规则预装（降级）」
      gate.complete();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsOneWidget,
      );
      expect(find.textContaining('规则预装（降级）'), findsOneWidget);
    });
  });
}
