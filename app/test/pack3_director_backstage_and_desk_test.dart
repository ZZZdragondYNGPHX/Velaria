import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/design/design.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/director_desk_panel.dart';
import 'package:velaria/widgets/director_widgets.dart';

import 'design/test_helpers.dart';

class _Pack3DirectorGateway extends DemoVelariaGateway {
  int directorStateCalls = 0;
  int refreshCuesCalls = 0;
  int rollInstantCueCalls = 0;
  int conferCalls = 0;
  int sendMessageCalls = 0;
  int loadSessionCalls = 0;
  final List<String?> recordedFocusHints = <String?>[];
  final List<({String message, List<sdk.DirectorChatTurn> history})>
  recordedConfers =
      <({String message, List<sdk.DirectorChatTurn> history})>[];

  Future<StageStateVm> Function(
    String sessionId,
    Future<StageStateVm> Function() fallback,
  )?
  onLoadSession;
  Future<StageStateVm> Function(
    String sessionId,
    String branchId,
    Future<StageStateVm> Function() fallback,
  )?
  onSwitchBranch;
  Future<sdk.DirectorStateView> Function(
    String sessionId,
    Future<sdk.DirectorStateView> Function() fallback,
  )?
  onDirectorState;
  Future<sdk.DirectorStateView> Function(
    String sessionId,
    Future<sdk.DirectorStateView> Function() fallback,
  )?
  onRefreshDirectorCues;
  Future<sdk.StoryCue> Function(
    String sessionId,
    String? focusHint,
    Future<sdk.StoryCue> Function() fallback,
  )?
  onRollInstantCue;
  Future<sdk.DirectorConferResult> Function(
    String sessionId,
    String message,
    List<sdk.DirectorChatTurn> history,
    Future<sdk.DirectorConferResult> Function() fallback,
  )?
  onConferDirector;

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    loadSessionCalls += 1;
    Future<StageStateVm> defaultCall() => super.loadSession(sessionId);
    if (onLoadSession != null) {
      return onLoadSession!(sessionId, defaultCall);
    }
    return defaultCall();
  }

  @override
  Future<StageStateVm> switchBranch(String sessionId, String branchId) async {
    Future<StageStateVm> defaultCall() =>
        super.switchBranch(sessionId, branchId);
    if (onSwitchBranch != null) {
      return onSwitchBranch!(sessionId, branchId, defaultCall);
    }
    return defaultCall();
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
    sendMessageCalls += 1;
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
  Future<sdk.DirectorStateView> directorState(String sessionId) async {
    directorStateCalls += 1;
    Future<sdk.DirectorStateView> defaultCall() =>
        super.directorState(sessionId);
    if (onDirectorState != null) {
      return onDirectorState!(sessionId, defaultCall);
    }
    return defaultCall();
  }

  @override
  Future<sdk.DirectorStateView> refreshDirectorCues(
    String sessionId, {
    String? profileId,
  }) async {
    refreshCuesCalls += 1;
    Future<sdk.DirectorStateView> defaultCall() =>
        super.refreshDirectorCues(sessionId, profileId: profileId);
    if (onRefreshDirectorCues != null) {
      return onRefreshDirectorCues!(sessionId, defaultCall);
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
    recordedFocusHints.add(focusHint);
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
  Future<sdk.DirectorConferResult> conferDirector(
    String sessionId, {
    required String message,
    List<sdk.DirectorChatTurn> history = const <sdk.DirectorChatTurn>[],
    String? profileId,
  }) async {
    conferCalls += 1;
    recordedConfers.add((
      message: message,
      history: List<sdk.DirectorChatTurn>.of(history),
    ));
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
  group('包 3 前端：导演幕后刷新与席位容错', () {
    testWidgets(
      '1. 待命切口盒手动刷新钮、运行禁用态、backstageError 与 directorStateError 展示及重试',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack3DirectorGateway();
        addTearDown(gw.dispose);
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableDirector: true),
        );
        await gw.updateStageToggles(
          'sess_wugang_1',
          enableDirector: true,
          directorMode: sdk.DirectorMode.director,
        );

        // 1A. 首次读取 directorState 失败 -> 展示 directorStateError + 「重试」，绝不落空成「暂无待命切口」
        var failInitialState = true;
        gw.onDirectorState = (sid, fallback) async {
          if (failInitialState) {
            throw const sdk.ApiFailure(
              sdk.ApiError(
                code: 'provider.uncertain',
                httpStatus: 503,
                message: 'service unavailable',
              ),
            );
          }
          return fallback();
        };

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();
        await _openDirectorDesk(tester);

        expect(find.byKey(const Key('vela_director_cue_error')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('vela_director_cue_error')),
            matching: find.textContaining('503'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('vela_director_cue_retry')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('vela_director_cue_retry')),
            matching: find.text('重新读取'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_director_cue_box_empty')),
          findsNothing,
        );

        // 点击「重试」恢复 directorState -> 错误消失，显示切口盒与刷新钮
        failInitialState = false;
        await tester.tap(find.byKey(const Key('vela_director_cue_retry')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('vela_director_cue_error')), findsNothing);
        expect(find.text('雨檐下的旧账单'), findsOneWidget);

        final refreshBtnFinder = find.byKey(
          const Key('vela_refresh_director_cues'),
        );
        expect(refreshBtnFinder, findsOneWidget);
        expect(
          tester.widget<IconButton>(refreshBtnFinder).tooltip,
          '刷新待命切口',
        );

        // 1B. 幕后编剧运行中 -> 刷新钮禁用并显示轻 loading
        final initialBackstage =
            (await gw.directorState('sess_wugang_1')).backstage;
        gw.setDemoDirectorBackstage(
          'sess_wugang_1',
          initialBackstage,
          running: true,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));

        expect(
          tester.widget<IconButton>(refreshBtnFinder).onPressed,
          isNull,
        );
        expect(
          find.descendant(
            of: refreshBtnFinder,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );

        gw.setDemoDirectorBackstage(
          'sess_wugang_1',
          initialBackstage,
          running: false,
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<IconButton>(refreshBtnFinder).onPressed,
          isNotNull,
        );

        // 1C. 手动刷新中禁用防连点，且失败时保留原有切口盒并展示 backstageError + 「重试」
        final failGate = Completer<sdk.DirectorStateView>();
        gw.onRefreshDirectorCues = (sid, fallback) => failGate.future;

        await tester.tap(refreshBtnFinder);
        await tester.pump();
        expect(
          tester.widget<IconButton>(refreshBtnFinder).onPressed,
          isNull,
        );
        expect(gw.refreshCuesCalls, 1);

        // 模拟后端写入 backstageError 后抛错
        gw.setDemoDirectorBackstage(
          'sess_wugang_1',
          initialBackstage,
          running: false,
          backstageError: '请求受限 (429)',
          emitEvent: false,
        );
        failGate.completeError(
          const sdk.ApiFailure(
            sdk.ApiError(
              code: 'provider.rate_limit',
              httpStatus: 429,
              message: 'rate limit',
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 原有切口盒完整保留，顶部出现红字错误 + 内联「重试」
        expect(find.text('雨檐下的旧账单'), findsOneWidget);
        expect(find.byKey(const Key('vela_director_cue_error')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('vela_director_cue_error')),
            matching: find.textContaining('请求受限 (429)'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('vela_director_cue_retry')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('vela_director_cue_retry')),
            matching: find.text('重新生成'),
          ),
          findsOneWidget,
        );

        // 点击「重试」-> 刷新成功，替换为新切口并清空错误
        gw.onRefreshDirectorCues = null;
        await tester.tap(find.byKey(const Key('vela_director_cue_retry')));
        await tester.pumpAndSettle();

        expect(gw.refreshCuesCalls, 2);
        expect(find.byKey(const Key('vela_director_cue_error')), findsNothing);
        expect(find.text('雾钟后的陌生敲门声'), findsOneWidget);
        expect(find.text('雨檐下的旧账单'), findsNothing);

        // 1D. 切换至纯场记模式 -> 隐藏待命切口盒与刷新按钮
        await tester.tap(
          find.byKey(const Key('vela_director_desk_mode_stagehand')),
        );
        await tester.pumpAndSettle();
        expect(refreshBtnFinder, findsNothing);
      },
    );

    testWidgets(
      '2. 「即时情境投掷」报错就地展示在投掷区而非耳麦区，点击重试沿用上次 focusHint',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack3DirectorGateway();
        addTearDown(gw.dispose);
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableDirector: true),
        );
        await gw.updateStageToggles(
          'sess_wugang_1',
          enableDirector: true,
          directorMode: sdk.DirectorMode.director,
        );

        var failRoll = true;
        gw.onRollInstantCue = (sid, hint, fallback) async {
          if (failRoll) {
            throw const sdk.ApiFailure(
              sdk.ApiError(
                code: 'provider.uncertain',
                httpStatus: 504,
                message: 'timeout',
              ),
            );
          }
          return fallback();
        };

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();
        await _openDirectorDesk(tester);

        // 平时无报错 0 占位
        expect(
          find.byKey(const Key('vela_director_instant_cue_error')),
          findsNothing,
        );

        final hintInput = find.byKey(
          const Key('vela_director_instant_hint_input'),
        );
        await tester.enterText(hintInput, '码头灯塔异响');
        await tester.tap(find.byKey(const Key('vela_director_roll_cue_btn')));
        await tester.pumpAndSettle();

        expect(gw.rollInstantCueCalls, 1);
        expect(gw.recordedFocusHints.last, '码头灯塔异响');

        // 报错就地展示在即时情境投掷区，绝不渲染到耳麦区
        expect(
          find.descendant(
            of: find.byKey(const Key('vela_director_instant_cue_section')),
            matching: find.byKey(const Key('vela_director_instant_cue_error')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('vela_director_headset_section')),
            matching: find.byKey(const Key('vela_director_instant_cue_error')),
          ),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_director_consult_error')),
          findsNothing,
        );

        // 即使清空输入框，点击「重试」仍沿用上次记录的 focusHint
        await tester.enterText(hintInput, '');
        failRoll = false;
        await tester.tap(
          find.byKey(const Key('vela_director_instant_cue_retry')),
        );
        await tester.pumpAndSettle();

        expect(gw.rollInstantCueCalls, 2);
        expect(gw.recordedFocusHints.last, '码头灯塔异响');
        expect(
          find.byKey(const Key('vela_director_instant_cue_error')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_director_instant_cue_card')),
          findsOneWidget,
        );
        expect(find.text('贴脸变数 · 码头灯塔异响'), findsOneWidget);
      },
    );

    testWidgets(
      '3. 耳麦失败原地重试（含改动后发新内容与空框重发原消息）及末条导演建议卡「重 roll」（失败保留旧卡）',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack3DirectorGateway();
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

        final conferInput = find.byKey(const Key('vela_director_confer_input'));
        await _scrollDeskTo(tester, conferInput);

        // 3A. 首次耳麦发送失败 -> 显示错误 + 「重试」，保留输入框内容；改字后点「重试」发送改动后的内容
        var failConfer = true;
        gw.onConferDirector = (sid, msg, history, fallback) async {
          if (failConfer) {
            throw const sdk.ApiFailure(
              sdk.ApiError(
                code: 'provider.rate_limit',
                httpStatus: 429,
                message: 'rate limit',
              ),
            );
          }
          return sdk.DirectorConferResult(
            reply: '初版导演答复（$msg）',
            proposal: sdk.DirectedProposal(
              title: '初版方案 · $msg',
              steps: const <String>['第一拍试探', '第二拍落子'],
            ),
          );
        };

        await tester.enterText(conferInput, '先来点雨夜压迫感');
        await tester.tap(find.byKey(const Key('vela_director_confer_send_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_director_consult_error')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('vela_confer_retry')), findsOneWidget);
        expect(
          tester.widget<TextField>(conferInput).controller!.text,
          '先来点雨夜压迫感',
        );

        // 清空输入框再点「重试」-> 仍按刚失败的消息重发
        await tester.enterText(conferInput, '');
        await tester.tap(find.byKey(const Key('vela_confer_retry')));
        await tester.pumpAndSettle();
        expect(gw.recordedConfers, hasLength(2));
        expect(gw.recordedConfers.last.message, '先来点雨夜压迫感');

        // 再次失败后修改输入框文字再点「重试」-> 发送新文字并成功
        await tester.enterText(conferInput, '改为克制悬疑的试探');
        failConfer = false;
        await tester.tap(find.byKey(const Key('vela_confer_retry')));
        await tester.pumpAndSettle();

        expect(gw.recordedConfers, hasLength(3));
        expect(gw.recordedConfers.last.message, '改为克制悬疑的试探');
        expect(find.byKey(const Key('vela_confer_retry')), findsNothing);
        expect(find.text('初版导演答复（改为克制悬疑的试探）'), findsOneWidget);
        expect(find.text('初版方案 · 改为克制悬疑的试探'), findsOneWidget);

        // 3B. 再聊第二轮，确认仅有最后一条导演回复出现「重 roll」按钮
        gw.onConferDirector = (sid, msg, history, fallback) async =>
            sdk.DirectorConferResult(
              reply: '第二轮初版回复',
              proposal: const sdk.DirectedProposal(
                title: '第二轮原建议卡',
                steps: <String>['沿原思路收紧气氛'],
              ),
            );
        await tester.enterText(conferInput, '第二轮加一个门外异响');
        await tester.tap(find.byKey(const Key('vela_director_confer_send_btn')));
        await tester.pumpAndSettle();

        final rerollBtn = find.byKey(const Key('vela_confer_reroll_last'));
        await _scrollDeskTo(tester, rerollBtn);
        expect(rerollBtn, findsOneWidget);
        expect(find.text('第二轮原建议卡'), findsOneWidget);

        // 3C. 点击「重 roll」进行中禁用防连点；失败时保留原有导演建议卡不销毁
        final rerollFailGate = Completer<sdk.DirectorConferResult>();
        gw.onConferDirector = (sid, msg, history, fallback) =>
            rerollFailGate.future;

        await tester.tap(rerollBtn);
        await tester.pump();
        expect(sc.conferLoading, isTrue);
        expect(tester.widget<VelaPillButton>(rerollBtn).onPressed, isNull);
        expect(
          gw.recordedConfers.last.message,
          '第二轮加一个门外异响',
        );
        // 传入的历史应为该条提问之前的 2 条对话（首轮问 + 首轮答），不含本轮
        expect(gw.recordedConfers.last.history, hasLength(2));
        expect(
          gw.recordedConfers.last.history.first.content,
          '改为克制悬疑的试探',
        );

        rerollFailGate.completeError(
          const sdk.ApiFailure(
            sdk.ApiError(
              code: 'provider.uncertain',
              httpStatus: 502,
              message: 'bad gateway',
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 失败后旧建议卡完好保留，且展示错误与重试
        expect(find.text('第二轮初版回复'), findsOneWidget);
        expect(find.text('第二轮原建议卡'), findsOneWidget);
        expect(
          find.byKey(const Key('vela_director_consult_error')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('vela_confer_retry')), findsOneWidget);
        expect(tester.widget<VelaPillButton>(rerollBtn).onPressed, isNotNull);

        // 3C-2. [H1 回归] 输入框内留有草稿时点击内联「重试」，必须重跑重 roll 而绝不误发草稿，且保留草稿
        await _scrollDeskTo(tester, conferInput);
        await tester.enterText(conferInput, '未发出的草稿不要误发');
        gw.onConferDirector = (sid, msg, history, fallback) async =>
            const sdk.DirectorConferResult(
              reply: '第二轮内联重试重roll回复',
              proposal: sdk.DirectedProposal(
                title: '第二轮内联重试新卡',
                steps: <String>['保持原问题重roll不碰草稿'],
              ),
            );
        await tester.tap(find.byKey(const Key('vela_confer_retry')));
        await tester.pumpAndSettle();

        expect(gw.recordedConfers.last.message, '第二轮加一个门外异响');
        expect(
          tester.widget<TextField>(conferInput).controller!.text,
          '未发出的草稿不要误发',
        );
        expect(find.text('第二轮内联重试重roll回复'), findsOneWidget);
        expect(find.text('第二轮内联重试新卡'), findsOneWidget);
        expect(
          find.byKey(const Key('vela_director_consult_error')),
          findsNothing,
        );

        // 3D. 再次点击「重 roll」成功 -> 原地替换该条导演回复与建议卡
        await _scrollDeskTo(tester, rerollBtn);
        gw.onConferDirector = (sid, msg, history, fallback) async =>
            const sdk.DirectorConferResult(
              reply: '第二轮换血后的新回复',
              proposal: sdk.DirectedProposal(
                title: '第二轮新建议卡',
                steps: <String>['窗外骤然划过探照灯光柱'],
              ),
            );
        await tester.tap(rerollBtn);
        await tester.pumpAndSettle();

        expect(find.text('第二轮原建议卡'), findsNothing);
        expect(find.text('第二轮初版回复'), findsNothing);
        expect(find.text('第二轮换血后的新回复'), findsOneWidget);
        expect(find.text('第二轮新建议卡'), findsOneWidget);
        expect(sc.directorChatHistory, hasLength(4));
        expect(
          find.byKey(const Key('vela_director_consult_error')),
          findsNothing,
        );
      },
    );

    testWidgets(
      '4. DirectorLogStrip 在 brief.degraded == true 时折叠态摘要末尾即显示 · 已降级',
      (tester) async {
        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const <Widget>[
                  DirectorLogStrip(
                    passageId: 'p_degraded',
                    brief: sdk.DirectorBrief(
                      beat: sdk.StageBeat.turn,
                      preloadedSkills: <String>['听风辨位'],
                      trackerSummary: <String>['信任'],
                      degraded: true,
                    ),
                    diceCount: 1,
                  ),
                  DirectorLogStrip(
                    passageId: 'p_normal',
                    brief: sdk.DirectorBrief(
                      beat: sdk.StageBeat.liveScene,
                      degraded: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 默认折叠态（未点击展开）即可一眼识别「· 已降级」
        expect(
          find.byKey(const Key('vela_director_log_card_p_degraded')),
          findsNothing,
        );
        expect(
          find.text('场记 · 顺势转折 · 1技艺 · 1骰点 · 1轨道 · 已降级'),
          findsOneWidget,
        );
        expect(find.text('场记 · 深挖当下'), findsOneWidget);
      },
    );

    testWidgets(
      '5. [L3 回归] 手动刷新切口遇 generation.stale / director.backstage_busy / job.cancelled 不伪造 backstageError',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack3DirectorGateway();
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

        // 5A. generation.stale：回读成功且后端 backstageError 为空 -> 不伪造 backstageError
        gw.onRefreshDirectorCues = (sid, fallback) async {
          throw const sdk.ApiFailure(
            sdk.ApiError(code: 'generation.stale', message: 'stale head'),
          );
        };
        expect(await sc.refreshDirectorCues(), isFalse);
        await tester.pumpAndSettle();
        expect(sc.directorState?.backstageError, isNull);
        expect(find.byKey(const Key('vela_director_cue_error')), findsNothing);

        // 5B. director.backstage_busy 且回读也失败 -> 仍不伪造 backstageError 或 directorStateError
        gw.onRefreshDirectorCues = (sid, fallback) async {
          throw const sdk.ApiFailure(
            sdk.ApiError(
              code: 'director.backstage_busy',
              message: 'backstage already running',
            ),
          );
        };
        gw.onDirectorState = (sid, fallback) async {
          throw StateError('transient read error');
        };
        expect(await sc.refreshDirectorCues(), isFalse);
        await tester.pumpAndSettle();
        expect(sc.directorState?.backstageError, isNull);
        expect(sc.directorStateError, isNull);
        expect(find.byKey(const Key('vela_director_cue_error')), findsNothing);

        // 5C. job.cancelled -> 同样不伪造 backstageError
        gw.onRefreshDirectorCues = (sid, fallback) async {
          throw const sdk.ApiFailure(
            sdk.ApiError(code: 'job.cancelled', message: 'cancelled'),
          );
        };
        expect(await sc.refreshDirectorCues(), isFalse);
        await tester.pumpAndSettle();
        expect(sc.directorState?.backstageError, isNull);
        expect(find.byKey(const Key('vela_director_cue_error')), findsNothing);
      },
    );

    testWidgets(
      '6. [H2 回归] 切分支已提交但重载失败时自动重拉仍失败 -> 进入待同步阻断并防错版发送，重新同步后恢复至新分支',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack3DirectorGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final stagePage = tester.widget<StagePage>(find.byType(StagePage));
        final sc = stagePage.stageController;
        final originalBranchId = sc.activeStage!.activeBranchId;

        // 先创建一个新分支，再切回原分支，确保存在两个可用分支
        final forkTargetPassageId = sc.activeStage!.passages.first.id;
        await sc.branchFromPassage(forkTargetPassageId, '雾港支线');
        await tester.pumpAndSettle();
        final altBranchId = sc.activeStage!.activeBranchId;
        expect(altBranchId, isNot(originalBranchId));

        await sc.switchBranch(originalBranchId);
        await tester.pumpAndSettle();
        expect(sc.activeStage!.activeBranchId, originalBranchId);

        // 模拟切回 altBranchId 时后端已提交切换，但紧接着 loadSession 抛错且自动重拉也失败
        var failReload = true;
        gw.onSwitchBranch = (sid, branchId, fallback) async {
          await fallback();
          throw StageSwitchedReloadFailure(
            StateError('reload failed after branch switch'),
            actionLabel: '切换世界线',
          );
        };
        gw.onLoadSession = (sid, fallback) async {
          if (failReload) {
            throw StateError('auto retry loadSession also failed');
          }
          return fallback();
        };

        await sc.switchBranch(altBranchId);
        await tester.pumpAndSettle();

        expect(sc.needsStageResync, isTrue);
        expect(sc.activeStage!.activeBranchId, originalBranchId);
        expect(find.byKey(const Key('vela_stage_resync_bar')), findsOneWidget);

        // 尝试基于旧分支正文发送消息 -> 被阻断，绝不触达 gateway.sendMessage
        final sendCallsBefore = gw.sendMessageCalls;
        final outcome = await sc.sendMessage('尝试基于旧分支误发');
        await tester.pumpAndSettle();
        expect(outcome, SendMessageOutcome.cancelledOrStale);
        expect(gw.sendMessageCalls, sendCallsBefore);

        // 恢复网络并点击「重新同步」 -> 同步至新分支、同步条消失、恢复正常发送
        failReload = false;
        gw.onSwitchBranch = null;
        await tester.tap(find.byKey(const Key('vela_stage_resync_btn')));
        await tester.pumpAndSettle();

        expect(sc.needsStageResync, isFalse);
        expect(sc.activeStage!.activeBranchId, altBranchId);
        expect(find.byKey(const Key('vela_stage_resync_bar')), findsNothing);
      },
    );

    testWidgets(
      '7. [体验微调] 耳麦请求在途时切换分支立即移除未落定的乐观用户气泡，切回时不闪现悬空提问',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Pack3DirectorGateway();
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

        // 准备两个分支
        final branchA = sc.activeStage!.activeBranchId;
        await sc.branchFromPassage(sc.activeStage!.passages.first.id, '支线B');
        await tester.pumpAndSettle();
        final branchB = sc.activeStage!.activeBranchId;
        await sc.switchBranch(branchA);
        await tester.pumpAndSettle();

        // 在分支 A 发送耳麦提问并挂起请求（此时已有乐观用户气泡）
        final conferGate = Completer<sdk.DirectorConferResult>();
        gw.onConferDirector = (sid, msg, history, fallback) => conferGate.future;
        unawaited(sc.sendDirectorConfer('在途悬空提问'));
        await tester.pump();
        expect(
          sc.directorChatHistory.any((m) => m.content == '在途悬空提问'),
          isTrue,
        );

        // 切换至分支 B 再快速切回分支 A（此时原 confer 请求仍未返回）
        await sc.switchBranch(branchB);
        await tester.pumpAndSettle();
        await sc.switchBranch(branchA);
        await tester.pumpAndSettle();

        expect(
          sc.directorChatHistory.any((m) => m.content == '在途悬空提问'),
          isFalse,
        );

        // 迟到响应完成也不应污染当前耳麦历史
        conferGate.complete(
          const sdk.DirectorConferResult(reply: '迟到的导演答复'),
        );
        await tester.pumpAndSettle();
        expect(sc.directorChatHistory, isEmpty);
      },
    );
  });
}
