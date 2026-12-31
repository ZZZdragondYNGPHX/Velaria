import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/design/design.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/director_desk_panel.dart';

class _Phase2DirectorGateway extends DemoVelariaGateway {
  int directorStateCalls = 0;
  int rollInstantCueCalls = 0;
  int conferCalls = 0;
  String? lastFocusHint;
  List<sdk.DirectorChatTurn> lastConferHistory = const <sdk.DirectorChatTurn>[];
  List<sdk.Thread>? overrideClockThreads;

  // 异步可控门闸，用于验证并发、互斥、迟到快照与重生成禁手
  Future<sdk.DirectorStateView> Function(
    String sessionId,
    Future<sdk.DirectorStateView> Function() fallback,
  )?
  onDirectorState;
  Future<sdk.DirectorConferResult> Function(
    String sessionId,
    String message,
    List<sdk.DirectorChatTurn> history,
    Future<sdk.DirectorConferResult> Function() fallback,
  )?
  onConferDirector;
  Future<sdk.StoryCue> Function(
    String sessionId,
    String? focusHint,
    Future<sdk.StoryCue> Function() fallback,
  )?
  onRollInstantCue;
  Future<StageStateVm> Function(
    String sessionId,
    Future<StageStateVm> Function() fallback,
  )?
  onSendMessage;
  Future<StageStateVm> Function(
    String sessionId,
    Future<StageStateVm> Function() fallback,
  )?
  onRegenerateLast;

  @override
  Future<sdk.DirectorStateView> directorState(String sessionId) async {
    directorStateCalls += 1;
    Future<sdk.DirectorStateView> defaultCall() async {
      final view = await super.directorState(sessionId);
      final customClocks = overrideClockThreads;
      if (customClocks == null) return view;
      return sdk.DirectorStateView(
        backstage: view.backstage,
        backstageRunning: view.backstageRunning,
        backstageError: view.backstageError,
        clockThreads: customClocks,
      );
    }

    if (onDirectorState != null) {
      return onDirectorState!(sessionId, defaultCall);
    }
    return defaultCall();
  }

  @override
  Future<sdk.DirectorConferResult> conferDirector(
    String sessionId, {
    required String message,
    List<sdk.DirectorChatTurn> history = const <sdk.DirectorChatTurn>[],
    String? profileId,
  }) async {
    conferCalls += 1;
    lastConferHistory = List<sdk.DirectorChatTurn>.of(history);
    Future<sdk.DirectorConferResult> defaultCall() => super.conferDirector(
      sessionId,
      message: message,
      history: history,
      profileId: profileId,
    );
    if (onConferDirector != null) {
      return onConferDirector!(sessionId, message, history, defaultCall);
    }
    return defaultCall();
  }

  @override
  Future<sdk.StoryCue> rollInstantCue(
    String sessionId, {
    String? focusHint,
    String? profileId,
  }) async {
    rollInstantCueCalls += 1;
    lastFocusHint = focusHint;
    Future<sdk.StoryCue> defaultCall() => super.rollInstantCue(
      sessionId,
      focusHint: focusHint,
      profileId: profileId,
    );
    if (onRollInstantCue != null) {
      return onRollInstantCue!(sessionId, focusHint, defaultCall);
    }
    return defaultCall();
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
    Future<StageStateVm> defaultCall() => super.sendMessage(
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
    if (onSendMessage != null) {
      return onSendMessage!(sessionId, defaultCall);
    }
    return defaultCall();
  }

  @override
  Future<StageStateVm> regenerateLast(
    String sessionId, {
    String? guidance,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    Future<StageStateVm> defaultCall() => super.regenerateLast(
      sessionId,
      guidance: guidance,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      onStream: onStream,
    );
    if (onRegenerateLast != null) {
      return onRegenerateLast!(sessionId, defaultCall);
    }
    return defaultCall();
  }
}

Future<void> _openDirectorDesk(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('vela_backstage_tab_4')));
  await tester.pumpAndSettle();
}

Future<void> _scrollDeskTo(
  WidgetTester tester,
  Finder target, {
  bool settle = true,
}) async {
  await tester.scrollUntilVisible(
    target,
    240,
    scrollable: find
        .descendant(
          of: find.byKey(const Key('vela_backstage_director_tab')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void main() {
  group('Phase 2 导演席全链路前端体验测试', () {
    testWidgets('1. 导演席页签按全局与单局开关显隐（关闭时零占用，双开时显现）', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);

      // 默认全局关闭导演
      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_backstage_tab_4')), findsNothing);
      expect(find.text('导演席'), findsNothing);

      // 仅开全局、单局仍关闭 -> 依旧不占幕后抽屉页签
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await tester.pumpWidget(
        VelaApp(key: UniqueKey(), gateway: gw, openLatestOnStart: true),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_backstage_tab_4')), findsNothing);

      // 全局与单局双开 -> 导演席页签显现
      await gw.updateStageToggles('sess_wugang_1', enableDirector: true);
      await tester.pumpWidget(
        VelaApp(key: UniqueKey(), gateway: gw, openLatestOnStart: true),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_backstage_tab_4')), findsOneWidget);
      expect(find.text('导演席'), findsOneWidget);
    });

    testWidgets('2. 四档导演风格切换（单局设置 & 导演席）且纯场记隐藏事件弧与切口盒', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.director,
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      // 单局设置里的四档胶囊
      await tester.tap(find.byKey(const Key('vela_stage_config_pill')));
      await tester.pumpAndSettle();
      expect(find.text('纯场记'), findsOneWidget);
      expect(find.text('微澜'), findsOneWidget);
      expect(find.text('变奏'), findsOneWidget);
      expect(find.text('命轨'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('vela_session_director_mode_gentle')),
      );
      await tester.pumpAndSettle();
      expect(
        (await gw.loadSession('sess_wugang_1')).directorMode,
        sdk.DirectorMode.gentle,
      );

      // 关闭弹窗并打开幕后抽屉「导演席」
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await _openDirectorDesk(tester);

      // 微澜模式下：切口盒与即时投掷可见，无纯场记提示
      expect(
        find.byKey(const Key('vela_director_instant_cue_section')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('vela_director_cue_box')), findsOneWidget);
      expect(
        find.byKey(const Key('vela_director_stagehand_hint')),
        findsNothing,
      );

      // 切换至「命轨」
      await tester.tap(find.byKey(const Key('vela_director_desk_mode_arc')));
      await tester.pumpAndSettle();
      expect(
        (await gw.loadSession('sess_wugang_1')).directorMode,
        sdk.DirectorMode.arc,
      );
      expect(find.text('紧扣主线关注点与连续推进'), findsOneWidget);

      // 切换至「纯场记」 -> 仅显示纯场记提示，隐藏事件弧/切口盒/即时投掷
      await tester.tap(
        find.byKey(const Key('vela_director_desk_mode_stagehand')),
      );
      await tester.pumpAndSettle();
      expect(
        (await gw.loadSession('sess_wugang_1')).directorMode,
        sdk.DirectorMode.stagehand,
      );
      expect(
        find.byKey(const Key('vela_director_stagehand_hint')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('vela_director_instant_cue_section')),
        findsNothing,
      );
      expect(find.byKey(const Key('vela_director_cue_box')), findsNothing);
      expect(find.byKey(const Key('vela_director_active_arc')), findsNothing);
    });

    testWidgets('3. 耳麦共谋对话（Enter发送）、采纳单拍/多拍轻轨道、清空讨论不撤轨道且不入正文', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.director,
      );

      final initialPassageCount =
          (await gw.loadSession('sess_wugang_1')).passages.length;

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();
      await _openDirectorDesk(tester);

      // 滚到导演耳麦区域
      final inputFinder = find.byKey(const Key('vela_director_confer_input'));
      await _scrollDeskTo(tester, inputFinder);

      // 发送多拍共谋请求（Enter 键发送）
      await tester.tap(inputFinder);
      await tester.enterText(inputFinder, '想试探她对火漆信的反应');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(gw.conferCalls, 1);
      expect(find.text('想试探她对火漆信的反应'), findsOneWidget);
      expect(find.text('檐下暗流试探'), findsOneWidget);
      expect(find.text('启用轻轨道'), findsOneWidget);

      // 点击「启用轻轨道」
      await tester.tap(find.text('启用轻轨道'));
      await tester.pumpAndSettle();

      // 回到顶部查看生效的轻轨道卡
      final activeTrackFinder = find.byKey(
        const Key('vela_director_active_track'),
      );
      await tester.drag(
        find.byKey(const Key('vela_backstage_director_tab')),
        const Offset(0, 600),
      );
      await tester.pumpAndSettle();
      expect(activeTrackFinder, findsOneWidget);
      expect(find.text('第 1/3 拍'), findsOneWidget);

      // 清空耳麦讨论：聊天记录清空，但已锁定的轻轨道绝不取消！
      final clearBtn = find.byKey(const Key('vela_director_clear_chat_btn'));
      await _scrollDeskTo(tester, clearBtn);
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      expect(find.text('想试探她对火漆信的反应'), findsNothing);

      // 验证轻轨道依然牢固存在
      await tester.drag(
        find.byKey(const Key('vela_backstage_director_tab')),
        const Offset(0, 600),
      );
      await tester.pumpAndSettle();
      expect(activeTrackFinder, findsOneWidget);
      expect(
        (await gw.directorState('sess_wugang_1')).backstage.directed?.title,
        '檐下暗流试探',
      );

      // 发起单拍共谋 -> 按钮文案为「递给下场戏」
      await _scrollDeskTo(tester, inputFinder);
      await tester.enterText(inputFinder, '单拍给个门外脚步声');
      await tester.tap(find.byKey(const Key('vela_director_confer_send_btn')));
      await tester.pumpAndSettle();
      expect(find.text('下场戏切入'), findsOneWidget);
      expect(find.text('递给下场戏'), findsOneWidget);

      // 一键取消轨道
      await tester.drag(
        find.byKey(const Key('vela_backstage_director_tab')),
        const Offset(0, 600),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_director_cancel_track_btn')));
      await tester.pumpAndSettle();
      expect(activeTrackFinder, findsNothing);
      expect(
        (await gw.directorState('sess_wugang_1')).backstage.directed,
        isNull,
      );

      // 耳麦共谋绝不写入主剧情故事流
      expect(
        (await gw.loadSession('sess_wugang_1')).passages.length,
        initialPassageCount,
      );
    });

    testWidgets('4. 即时情境投掷摇出（零写库）、再摇一次、收起与递给下场戏', (tester) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.director,
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();
      await _openDirectorDesk(tester);

      await tester.enterText(
        find.byKey(const Key('vela_director_instant_hint_input')),
        '旧码头夜雨',
      );
      await tester.tap(find.byKey(const Key('vela_director_roll_cue_btn')));
      await tester.pumpAndSettle();

      expect(gw.rollInstantCueCalls, 1);
      expect(gw.lastFocusHint, '旧码头夜雨');
      expect(
        find.byKey(const Key('vela_director_instant_cue_card')),
        findsOneWidget,
      );
      expect(find.text('贴脸变数 · 旧码头夜雨'), findsOneWidget);
      // 摇出是零写库，尚未激活事件弧
      expect(
        (await gw.directorState('sess_wugang_1')).backstage.activeArc,
        isNull,
      );

      // 再摇一次
      await tester.tap(find.byKey(const Key('vela_director_instant_reroll_btn')));
      await tester.pumpAndSettle();
      expect(gw.rollInstantCueCalls, 2);

      // 递给下场戏 -> 激活为进行中事件弧并收起临时卡
      await tester.tap(find.byKey(const Key('vela_director_instant_apply_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_director_instant_cue_card')),
        findsNothing,
      );
      expect(find.byKey(const Key('vela_director_active_arc')), findsOneWidget);
      expect(find.text('贴脸变数 · 旧码头夜雨'), findsOneWidget);
      expect(
        (await gw.directorState('sess_wugang_1')).backstage.activeArc?.cue.title,
        '贴脸变数 · 旧码头夜雨',
      );
    });

    testWidgets('5. 待命切口盒默认无剧透紧凑列表、展开激活，以及事件弧四段进度与提前结束', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.director,
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();
      await _openDirectorDesk(tester);

      // 默认无剧透：只看到标题、日常/危机徽标，看不到开场细节与激活按钮
      expect(find.text('雨檐下的旧账单'), findsOneWidget);
      expect(find.text('三号泊位突击封锁'), findsOneWidget);
      expect(find.text('日常'), findsOneWidget);
      expect(find.text('危机'), findsOneWidget);
      expect(
        find.byKey(const Key('vela_director_activate_cue_cue_rain_letter')),
        findsNothing,
      );

      // 点击展开「雨檐下的旧账单」并点「下轮激活」
      await tester.tap(
        find.byKey(const Key('vela_director_cue_item_cue_rain_letter')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('泛黄的船货清单'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('vela_director_activate_cue_cue_rain_letter')),
      );
      await tester.pumpAndSettle();

      // 转为进行中事件弧（开端 · 第 0/3 轮），且从待命切口盒中移出
      expect(find.byKey(const Key('vela_director_active_arc')), findsOneWidget);
      expect(find.text('开端'), findsOneWidget);
      expect(find.text('第 0/3 轮'), findsOneWidget);
      expect(
        find.byKey(const Key('vela_director_cue_item_cue_rain_letter')),
        findsNothing,
      );

      // 通过后台事件推进到「深化」阶段，验证四段徽章与进度更新
      final currentBackstage =
          (await gw.directorState('sess_wugang_1')).backstage;
      final active = currentBackstage.activeArc!;
      gw.setDemoDirectorBackstage(
        'sess_wugang_1',
        sdk.DirectorBackstage(
          cueBox: currentBackstage.cueBox,
          activeArc: sdk.ActiveArc(
            cue: active.cue,
            stage: sdk.ArcStage.development,
            turnsElapsed: 2,
            maxTurns: 3,
            closeToken: active.closeToken,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('深化'), findsOneWidget);
      expect(find.text('第 2/3 轮'), findsOneWidget);

      // 一键提前结束
      await tester.tap(find.byKey(const Key('vela_director_abandon_arc_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_director_active_arc')), findsNothing);
      expect(
        (await gw.directorState('sess_wugang_1')).backstage.activeArc,
        isNull,
      );
    });

    testWidgets('6. 双类时钟（客观期限 + 事件压力分格条与已就绪）在导演席与世界页签双端展示', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway()
        ..overrideClockThreads = const <sdk.Thread>[
          sdk.Thread(
            id: 'clk_deadline',
            title: '子时封港门禁',
            deadline: '第 3 日 · 子时',
            dueWorldTime: 180,
            clockKind: sdk.ClockKind.objectiveDeadline,
            triggerCondition: '未离港则全码头戒严',
            status: sdk.ThreadStatus.open,
          ),
          sdk.Thread(
            id: 'clk_pressure',
            title: '潮汐司巡哨逼近',
            clockKind: sdk.ClockKind.eventPressure,
            pressure: 4,
            pressureMax: 4,
            triggerCondition: '巡哨扣响书店后门',
            status: sdk.ThreadStatus.open,
          ),
        ];
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(
          enableSilentHistorian: true,
          enableDirector: true,
        ),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.director,
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      // 先看「世界与状态」页签线索板：默认 th_2 为事件压力时钟（3/4）
      await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_world_thread_pressure_th_2')),
        240,
        scrollable: find.descendant(
          of: find.byKey(const Key('vela_backstage_world_tab')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_world_thread_pressure_th_2')),
        findsOneWidget,
      );
      expect(find.text('压力 3/4'), findsOneWidget);

      // 切到「导演席」看双类时钟：客观期限 + 满格事件压力钟（已就绪）
      await tester.tap(find.byKey(const Key('vela_backstage_tab_4')));
      await tester.pumpAndSettle();
      final clocksFinder = find.byKey(const Key('vela_director_clocks_section'));
      await _scrollDeskTo(tester, clocksFinder);
      expect(clocksFinder, findsOneWidget);
      expect(find.text('子时封港门禁'), findsOneWidget);
      expect(find.text('第 3 日 · 子时'), findsOneWidget);
      expect(find.text('潮汐司巡哨逼近'), findsOneWidget);
      expect(find.text('压力 4/4'), findsOneWidget);
      expect(find.text('已就绪'), findsOneWidget);
    });

    testWidgets('7. 后台事件无感刷新（含编剧脉冲）且应用轨道/激活弧联动清理旧导演预审卡', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.director,
        directorPreview: true,
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();
      await _openDirectorDesk(tester);

      // 触发后台编剧运行中事件 -> 无感点亮「幕后编剧准备中…」
      final baseState = (await gw.directorState('sess_wugang_1')).backstage;
      gw.setDemoDirectorBackstage(
        'sess_wugang_1',
        baseState,
        running: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.byKey(const Key('vela_director_backstage_running')),
        findsOneWidget,
      );
      expect(find.text('幕后编剧准备中…'), findsOneWidget);

      // 后台编剧完成并写入新切口 -> 脉冲消失且新切口无感出现
      gw.setDemoDirectorBackstage(
        'sess_wugang_1',
        sdk.DirectorBackstage(
          cueBox: <sdk.StoryCue>[
            ...baseState.cueBox,
            const sdk.StoryCue(
              id: 'cue_fog_bell',
              title: '钟楼失时的铜响',
              opening: '未到整点，雾港旧钟楼却敲响七声。',
              core: '全城钟表失准背后的暗语。',
              estimatedTurns: 3,
              isCrisis: false,
            ),
          ],
        ),
        running: false,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_director_backstage_running')),
        findsNothing,
      );
      expect(find.text('钟楼失时的铜响'), findsOneWidget);

      // 先触发一份暂挂的「本轮导演台本」预审卡
      await tester.enterText(
        find.byKey(const Key('vela_stage_input_field')),
        '我推开后窗张望码头',
      );
      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsOneWidget,
      );

      // 在导演席激活待命切口 -> 主动清理前端旧预审卡，避免过期滞留
      await tester.tap(
        find.byKey(const Key('vela_director_cue_item_cue_fog_bell')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('vela_director_activate_cue_cue_fog_bell')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsNothing,
      );
      expect(find.byKey(const Key('vela_director_active_arc')), findsOneWidget);

      // 再次生成一份预审卡，再通过耳麦采纳轻轨道 -> 同样立即清理旧预审卡
      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsOneWidget,
      );

      final conferInput = find.byKey(const Key('vela_director_confer_input'));
      await _scrollDeskTo(tester, conferInput);
      await tester.enterText(conferInput, '单拍让掌柜递来旧钥匙');
      await tester.tap(find.byKey(const Key('vela_director_confer_send_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('递给下场戏'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('vela_director_preview_card')),
        findsNothing,
      );
      expect(
        (await gw.directorState('sess_wugang_1')).backstage.directed?.title,
        '下场戏切入',
      );
    });

    testWidgets('8. H2：耳麦按分支/视角严格隔离，切 Strict 立即清旧快照、清草稿并丢弃迟到回调', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        epistemicStrict: false,
        enableDirector: true,
        directorMode: sdk.DirectorMode.director,
      );
      gw.setDemoDirectorBackstage(
        'sess_wugang_1',
        const sdk.DirectorBackstage(
          directed: sdk.DirectedTrack(
            title: '全知暗流轨道',
            steps: <String>['秘密埋伏'],
            fromOmniscient: true,
          ),
          cueBox: <sdk.StoryCue>[
            sdk.StoryCue(
              id: 'cue_omni_secret',
              title: '全知机密切口',
              opening: '只有上帝视角才知道的密信',
              core: '全知核心',
              estimatedTurns: 2,
            ),
          ],
        ),
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();
      await _openDirectorDesk(tester);

      final sc = tester
          .widget<DirectorDeskPanel>(find.byType(DirectorDeskPanel))
          .stageController;

      // 全知视角下看到全知快照并发送一条耳麦消息
      expect(find.text('全知暗流轨道'), findsOneWidget);
      expect(find.text('全知机密切口'), findsOneWidget);

      final conferInput = find.byKey(const Key('vela_director_confer_input'));
      await _scrollDeskTo(tester, conferInput);
      await tester.enterText(conferInput, '全知视角的密谋');
      await tester.tap(find.byKey(const Key('vela_director_confer_send_btn')));
      await tester.pumpAndSettle();
      expect(find.text('全知视角的密谋'), findsOneWidget);

      // 填入未发出的全知输入框草稿（耳麦与即时投掷聚焦提示）
      await tester.enterText(conferInput, '未发出的全知耳麦草稿');
      final hintInput = find.byKey(
        const Key('vela_director_instant_hint_input'),
      );
      await tester.drag(
        find.byKey(const Key('vela_backstage_director_tab')),
        const Offset(0, 600),
      );
      await tester.pumpAndSettle();
      await tester.enterText(hintInput, '未发出的全知聚焦');

      // 制造一条正在途中的全知 directorState 与一条在途全知 rollInstantCue
      final staleStateCompleter = Completer<sdk.DirectorStateView>();
      final strictStateCompleter = Completer<sdk.DirectorStateView>();
      final staleCueCompleter = Completer<sdk.StoryCue>();
      var stateFetchCount = 0;
      gw.onDirectorState = (sid, fallback) {
        stateFetchCount += 1;
        if (stateFetchCount == 1) return staleStateCompleter.future;
        return strictStateCompleter.future;
      };
      gw.onRollInstantCue = (sid, hint, fallback) => staleCueCompleter.future;

      unawaited(sc.refreshDirectorState(silent: true));
      unawaited(sc.rollInstantCue(focusHint: '全知在途投掷'));
      await tester.pump();

      // 切至 Strict 视角：必须立刻同步清空旧全知快照，进入轻加载态，绝不残留全知内容
      final toggleFuture = sc.updateToggles(epistemicStrict: true);
      await tester.pump();
      expect(sc.directorState, isNull);
      expect(sc.directorStateLoading, isTrue);
      expect(find.text('全知暗流轨道'), findsNothing);
      expect(find.text('全知机密切口'), findsNothing);
      expect(
        find.byKey(const Key('vela_director_state_loading')),
        findsOneWidget,
      );

      await toggleFuture;
      await tester.pump();

      // 上下文切到 strict 后，两个输入框的旧全知草稿均应被同步清空
      expect(
        tester.widget<TextField>(hintInput).controller!.text,
        isEmpty,
      );
      await _scrollDeskTo(tester, conferInput, settle: false);
      expect(
        tester.widget<TextField>(conferInput).controller!.text,
        isEmpty,
      );
      // 全知耳麦历史在 Strict 下完全不可见
      expect(find.text('全知视角的密谋'), findsNothing);

      // 此时让旧全知迟到快照与旧全知迟到投掷返回 -> 必须 100% 丢弃！
      staleStateCompleter.complete(
        const sdk.DirectorStateView(
          backstage: sdk.DirectorBackstage(
            directed: sdk.DirectedTrack(
              title: '迟到的全知幽灵轨道',
              steps: <String>['不应泄漏到Strict'],
              fromOmniscient: true,
            ),
            cueBox: <sdk.StoryCue>[
              sdk.StoryCue(
                id: 'cue_stale_omni',
                title: '迟到的全知幽灵切口',
                opening: '绝不可覆盖Strict',
              ),
            ],
          ),
        ),
      );
      staleCueCompleter.complete(
        const sdk.StoryCue(
          id: 'cue_stale_instant',
          title: '迟到的全知贴脸变数',
          opening: '绝不可出现在Strict',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(sc.directorState, isNull);
      expect(sc.instantCue, isNull);
      expect(find.text('迟到的全知幽灵轨道'), findsNothing);
      expect(find.text('迟到的全知幽灵切口'), findsNothing);
      expect(find.text('迟到的全知贴脸变数'), findsNothing);

      // 让新的 Strict 快照到达 -> 正确展示 Strict 内容
      strictStateCompleter.complete(
        const sdk.DirectorStateView(
          backstage: sdk.DirectorBackstage(
            cueBox: <sdk.StoryCue>[
              sdk.StoryCue(
                id: 'cue_strict_ok',
                title: '角色可见切口',
                opening: '仅含角色已知信息',
                estimatedTurns: 2,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(
        find.byKey(const Key('vela_backstage_director_tab')),
        const Offset(0, 600),
      );
      await tester.pumpAndSettle();
      expect(find.text('角色可见切口'), findsOneWidget);
      expect(find.text('全知暗流轨道'), findsNothing);

      // 在 Strict + main 分支发送一条耳麦消息，再分叉新分支 -> 新分支耳麦历史隔离为空
      gw.onDirectorState = null;
      gw.onRollInstantCue = null;
      await _scrollDeskTo(tester, conferInput);
      await tester.enterText(conferInput, 'Strict主线共谋');
      await tester.tap(find.byKey(const Key('vela_director_confer_send_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Strict主线共谋'), findsOneWidget);

      final mainBranchId = sc.activeStage!.activeBranchId;
      final lastPassageId = sc.activeStage!.passages.last.id;
      await sc.branchFromPassage(lastPassageId, '支线验证');
      await tester.pumpAndSettle();
      expect(sc.activeStage!.activeBranchId, isNot(mainBranchId));
      expect(sc.directorChatHistory, isEmpty);
      expect(find.text('Strict主线共谋'), findsNothing);
      expect(find.text('全知视角的密谋'), findsNothing);

      // 切回 main 分支 -> 仅恢复 Strict+main 的耳麦历史，仍不含全知记录
      await sc.switchBranch(mainBranchId);
      await tester.pumpAndSettle();
      expect(
        sc.directorChatHistory.any((m) => m.content == 'Strict主线共谋'),
        isTrue,
      );
      expect(
        sc.directorChatHistory.any((m) => m.content == '全知视角的密谋'),
        isFalse,
      );
    });

    testWidgets('9. 耳麦与即时投掷共享咨询繁忙态互斥，失败或互斥拒绝绝不丢玩家输入', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.director,
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();
      await _openDirectorDesk(tester);

      final sc = tester
          .widget<DirectorDeskPanel>(find.byType(DirectorDeskPanel))
          .stageController;

      // 先在耳麦里写好玩家精心输入的文字
      final conferInput = find.byKey(const Key('vela_director_confer_input'));
      await _scrollDeskTo(tester, conferInput);
      await tester.enterText(conferInput, '绝不能丢失的玩家构想');

      // 启动一个挂起的即时投掷 -> 共享咨询繁忙态，耳麦发送按钮必须禁用且不丢输入
      final rollCompleter = Completer<sdk.StoryCue>();
      gw.onRollInstantCue = (sid, hint, fallback) => rollCompleter.future;

      await tester.drag(
        find.byKey(const Key('vela_backstage_director_tab')),
        const Offset(0, 600),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_director_roll_cue_btn')));
      await tester.pump();

      expect(sc.isDirectorConsulting, isTrue);
      await _scrollDeskTo(tester, conferInput, settle: false);
      final sendBtnWhileRolling = tester.widget<IconButton>(
        find.byKey(const Key('vela_director_confer_send_btn')),
      );
      expect(sendBtnWhileRolling.onPressed, isNull);

      // 即使通过快捷键/控制器尝试并发耳麦也会被互斥拒绝，输入框文字纹丝不动
      final rejected = await sc.sendDirectorConfer('绝不能丢失的玩家构想');
      expect(rejected, isFalse);
      expect(gw.conferCalls, 0);
      expect(
        tester.widget<TextField>(conferInput).controller!.text,
        '绝不能丢失的玩家构想',
      );

      // 结束投掷 -> 按钮恢复可用，耳麦文字仍在
      rollCompleter.complete(
        const sdk.StoryCue(
          id: 'cue_mutex_1',
          title: '互斥测试变数',
          opening: '窗外落雷',
          core: '短促张力',
          estimatedTurns: 2,
        ),
      );
      await tester.pumpAndSettle();
      expect(sc.isDirectorConsulting, isFalse);

      // 发起耳麦发送，模拟请求进行中（此时即时投掷按钮被禁用），随后失败 -> 绝不丢输入！
      final conferFailCompleter = Completer<sdk.DirectorConferResult>();
      gw.onConferDirector = (sid, msg, history, fallback) =>
          conferFailCompleter.future;

      await _scrollDeskTo(tester, conferInput);
      await tester.tap(find.byKey(const Key('vela_director_confer_send_btn')));
      await tester.pump();

      expect(sc.isDirectorConsulting, isTrue);
      await tester.drag(
        find.byKey(const Key('vela_backstage_director_tab')),
        const Offset(0, 600),
      );
      await tester.pump();
      final rollBtnWhileConfer = tester.widget<VelaPillButton>(
        find.byKey(const Key('vela_director_roll_cue_btn')),
      );
      expect(rollBtnWhileConfer.onPressed, isNull);
      final rerollBtnWhileConfer = tester.widget<VelaPillButton>(
        find.byKey(const Key('vela_director_instant_reroll_btn')),
      );
      expect(rerollBtnWhileConfer.onPressed, isNull);

      // 耳麦请求失败
      conferFailCompleter.completeError(StateError('网络超时'));
      await tester.pumpAndSettle();

      await _scrollDeskTo(tester, conferInput);
      expect(
        tester.widget<TextField>(conferInput).controller!.text,
        '绝不能丢失的玩家构想',
      );
      expect(find.byKey(const Key('vela_director_consult_error')), findsOneWidget);
      expect(sc.directorChatHistory, isEmpty);

      // 恢复正常后再发一次 -> 成功返回后才清空输入框
      gw.onConferDirector = null;
      await tester.tap(find.byKey(const Key('vela_director_confer_send_btn')));
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(conferInput).controller!.text, isEmpty);
      expect(find.text('绝不能丢失的玩家构想'), findsOneWidget);
    });

    testWidgets('10. H6：重生成期间禁用导演席写入按钮并显示轻提示，普通生成保持并行可用', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.director,
      );
      gw.setDemoDirectorBackstage(
        'sess_wugang_1',
        const sdk.DirectorBackstage(
          directed: sdk.DirectedTrack(
            title: '正在生效的轻轨道',
            steps: <String>['第一拍', '第二拍'],
          ),
          activeArc: sdk.ActiveArc(
            cue: sdk.StoryCue(
              id: 'cue_arc_running',
              title: '进行中事件弧',
              core: '核心张力',
              estimatedTurns: 3,
            ),
            stage: sdk.ArcStage.opening,
            turnsElapsed: 1,
            maxTurns: 3,
            closeToken: 'arc_1',
          ),
          cueBox: <sdk.StoryCue>[
            sdk.StoryCue(
              id: 'cue_standby_h6',
              title: '待命切口H6',
              opening: '待命开场',
              core: '待命核心',
              estimatedTurns: 2,
            ),
          ],
        ),
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();
      await _openDirectorDesk(tester);

      final sc = tester
          .widget<DirectorDeskPanel>(find.byType(DirectorDeskPanel))
          .stageController;

      // 准备即时情境卡、展开待命切口卡、并生成一条耳麦提案
      await tester.tap(find.byKey(const Key('vela_director_roll_cue_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('vela_director_cue_item_cue_standby_h6')),
      );
      await tester.pumpAndSettle();
      final conferInput = find.byKey(const Key('vela_director_confer_input'));
      await _scrollDeskTo(tester, conferInput);
      await tester.enterText(conferInput, '多拍试探');
      await tester.tap(find.byKey(const Key('vela_director_confer_send_btn')));
      await tester.pumpAndSettle();
      final proposalMsg = sc.directorChatHistory.last;

      // 1) 普通生成期间：保持并行体验，无重生成提示，按钮仍可点
      final normalGenCompleter = Completer<StageStateVm>();
      gw.onSendMessage = (sid, fallback) => normalGenCompleter.future;
      unawaited(sc.sendMessage('普通推进一轮'));
      await tester.pump();
      expect(sc.isGenerating, isTrue);
      expect(sc.isRegenerating, isFalse);
      expect(
        find.byKey(const Key('vela_director_regenerating_hint')),
        findsNothing,
      );
      await tester.drag(
        find.byKey(const Key('vela_backstage_director_tab')),
        const Offset(0, 800),
      );
      await tester.pump();
      expect(
        tester
            .widget<VelaPillButton>(
              find.byKey(const Key('vela_director_cancel_track_btn')),
            )
            .onPressed,
        isNotNull,
      );

      normalGenCompleter.complete(await gw.loadSession('sess_wugang_1'));
      await tester.pumpAndSettle();
      gw.onSendMessage = null;

      // 普通生成结束后重新摇一张即时情境卡（确保 5 类写入按钮全部在场），再进入重生成
      await tester.tap(find.byKey(const Key('vela_director_roll_cue_btn')));
      await tester.pumpAndSettle();

      // 2) 重生成期间：温和禁用全部 5 类写入按钮并显示轻提示
      final regenCompleter = Completer<StageStateVm>();
      gw.onRegenerateLast = (sid, fallback) => regenCompleter.future;
      unawaited(sc.regenerateLast());
      await tester.pump();

      expect(sc.isRegenerating, isTrue);
      expect(
        find.byKey(const Key('vela_director_regenerating_hint')),
        findsOneWidget,
      );
      expect(find.text('重生成中暂不可调整走位或事件弧'), findsOneWidget);

      // 顶部：取消轨道、提前结束、即时变数采纳、待命切口激活、耳麦采纳均禁用
      expect(
        tester
            .widget<VelaPillButton>(
              find.byKey(const Key('vela_director_cancel_track_btn')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<VelaPillButton>(
              find.byKey(const Key('vela_director_abandon_arc_btn')),
            )
            .onPressed,
        isNull,
      );
      final instantApplyFinder = find.byKey(
        const Key('vela_director_instant_apply_btn'),
      );
      await _scrollDeskTo(tester, instantApplyFinder, settle: false);
      expect(
        tester.widget<VelaPillButton>(instantApplyFinder).onPressed,
        isNull,
      );
      final cueActivateFinder = find.byKey(
        const Key('vela_director_activate_cue_cue_standby_h6'),
      );
      await _scrollDeskTo(tester, cueActivateFinder, settle: false);
      expect(
        tester.widget<VelaPillButton>(cueActivateFinder).onPressed,
        isNull,
      );
      final proposalApplyFinder = find.byKey(
        Key('vela_director_apply_proposal_${proposalMsg.id}'),
      );
      await _scrollDeskTo(tester, proposalApplyFinder, settle: false);
      expect(
        tester.widget<VelaPillButton>(proposalApplyFinder).onPressed,
        isNull,
      );

      // 控制器层也拒绝重生成期间写入
      expect(await sc.applyDirectedTrack(null), isFalse);
      expect(await sc.updateDirectorArc(abandonActiveArc: true), isFalse);

      // 结束重生成 -> 轻提示消失，写入按钮恢复
      regenCompleter.complete(await gw.loadSession('sess_wugang_1'));
      await tester.pumpAndSettle();
      expect(sc.isRegenerating, isFalse);
      expect(
        find.byKey(const Key('vela_director_regenerating_hint')),
        findsNothing,
      );
      await tester.drag(
        find.byKey(const Key('vela_backstage_director_tab')),
        const Offset(0, 800),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<VelaPillButton>(
              find.byKey(const Key('vela_director_cancel_track_btn')),
            )
            .onPressed,
        isNotNull,
      );
    });

    testWidgets('11. 已有事件弧时即时变数卡与待命切口盒采纳按钮显示「替换当前事件弧」', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.director,
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();
      await _openDirectorDesk(tester);

      // 无活跃事件弧：即时变数显示「递给下场戏」，切口盒显示「下轮激活」
      await tester.tap(find.byKey(const Key('vela_director_roll_cue_btn')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<VelaPillButton>(
              find.byKey(const Key('vela_director_instant_apply_btn')),
            )
            .label,
        '递给下场戏',
      );
      await tester.tap(
        find.byKey(const Key('vela_director_cue_item_cue_rain_letter')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<VelaPillButton>(
              find.byKey(
                const Key('vela_director_activate_cue_cue_rain_letter'),
              ),
            )
            .label,
        '下轮激活',
      );

      // 激活一个事件弧后 -> 即时变数卡与剩余切口盒均诚实显示「替换当前事件弧」
      await tester.tap(
        find.byKey(const Key('vela_director_activate_cue_cue_rain_letter')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_director_active_arc')), findsOneWidget);

      expect(
        tester
            .widget<VelaPillButton>(
              find.byKey(const Key('vela_director_instant_apply_btn')),
            )
            .label,
        '替换当前事件弧',
      );

      final secondCueItem = find.byKey(
        const Key('vela_director_cue_item_cue_harbor_raid'),
      );
      await _scrollDeskTo(tester, secondCueItem);
      await tester.tap(secondCueItem);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<VelaPillButton>(
              find.byKey(
                const Key('vela_director_activate_cue_cue_harbor_raid'),
              ),
            )
            .label,
        '替换当前事件弧',
      );
    });

    testWidgets('12. 纯场记模式下采纳耳麦走位给出诚实轻提示', (tester) async {
      tester.view.physicalSize = const Size(1360, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.stagehand,
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();
      await _openDirectorDesk(tester);

      final conferInput = find.byKey(const Key('vela_director_confer_input'));
      await _scrollDeskTo(tester, conferInput);
      await tester.enterText(conferInput, '先留一个门外脚步声伏笔');
      await tester.tap(find.byKey(const Key('vela_director_confer_send_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('启用轻轨道'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        find.text('已保存走位，切至微澜/变奏/命轨后生效'),
        findsOneWidget,
      );
    });

    testWidgets('13. 窄屏（360px）输入区将次要辅助芯片收纳到上方紧凑栏，正文输入框宽敞无溢出', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Phase2DirectorGateway();
      addTearDown(gw.dispose);
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableDirector: true),
      );
      await gw.saveQuickPhrases(const <QuickPhraseVm>[
        QuickPhraseVm(id: 'qp_1', label: '环顾四周', text: '我冷静地环顾四周。'),
      ]);
      await gw.updateStageToggles(
        'sess_wugang_1',
        enableDirector: true,
        directorMode: sdk.DirectorMode.director,
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      // 无任何 Flutter 渲染溢出异常
      expect(tester.takeException(), isNull);

      final auxBarFinder = find.byKey(const Key('vela_stage_compact_aux_bar'));
      final inputFieldFinder = find.byKey(const Key('vela_stage_input_field'));
      expect(auxBarFinder, findsOneWidget);
      expect(inputFieldFinder, findsOneWidget);

      // 次要芯片均收纳在上方紧凑栏内
      expect(
        find.descendant(
          of: auxBarFinder,
          matching: find.byKey(const Key('vela_stage_director_preview_toggle')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: auxBarFinder,
          matching: find.byKey(const Key('vela_stage_quick_actions_toggle')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: auxBarFinder,
          matching: find.byKey(const Key('vela_stage_next_turn_btn')),
        ),
        findsOneWidget,
      );

      // 正文输入框位于紧凑栏下方且保有充裕宽度（>= 220px）
      final auxRect = tester.getRect(auxBarFinder);
      final inputRect = tester.getRect(inputFieldFinder);
      expect(inputRect.top, greaterThanOrEqualTo(auxRect.bottom - 1));
      expect(inputRect.width, greaterThanOrEqualTo(220));
    });
  });
}
