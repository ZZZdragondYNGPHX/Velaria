import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/pages/settings/dev_diagnostics_sheet.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

class _Gateway extends DemoVelariaGateway {
  _Gateway() : super(withPluginSuggestions: true);
  final prompts = <String>[];
  @override
  Future<AssistTextResult> assistText({
    required AssistTextMode mode,
    required String prompt,
    String? context,
    String? profileId,
  }) async {
    prompts.add('$prompt $context');
    if (mode == AssistTextMode.rewriteSelection) {
      return const AssistTextResult(text: '雨夜');
    }
    return const AssistTextResult(text: '请检查模型设置');
  }

  final sent = <(String, String?)>[];
  Completer<void>? stopGate, scriptGate;
  final stops = <String>[];
  final cancelled = <String>[];
  final events = StreamController<GatewayBackgroundEvent>.broadcast();
  final gates = <Completer<void>>[];
  final speech = <int>[];
  late final synth = List.generate(5, (_) => Completer<void>());
  @override
  Stream<GatewayBackgroundEvent> get backgroundEvents => events.stream;
  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }

  @override
  Future<bool> cancelTask(String id) async {
    cancelled.add(id);
    return true;
  }

  @override
  Future<bool> stopGeneration(String sessionId) async {
    stops.add(sessionId);
    await stopGate?.future;
    return true;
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
    DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    final gate = Completer<void>();
    gates.add(gate);
    sent.add((text, outcomeBrief));
    await gate.future;
    onStream?.call(finishReason: FinishReasonKind.stop);
    return loadSession(sessionId);
  }

  bool cachedVoice = false;
  final reads = <String>[];

  @override
  Future<Uint8List?> readAssetBytes(String assetId) async {
    reads.add(assetId);
    return super.readAssetBytes(assetId);
  }

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    final stage = await super.loadSession(sessionId);
    if (!cachedVoice) return stage;
    return stage.copyWith(
      passages: stage.passages.map((p) {
        if (p.id != 'p_4') return p;
        final old = p.audioLine!.copyWith(assetId: 'old');
        return p.copyWith(audioLine: old, audioSegments: [old]);
      }).toList(),
    );
  }

  @override
  Future<List<AudioLineVm>> prepareAndSynthesizeAudio(
    String sessionId,
    String passageId, {
    bool? runDirector,
    bool force = false,
    String? ttsProfileId,
    String? voice,
  }) async {
    if (cachedVoice) {
      if (!force) return const [];
      return [
        AudioLineVm(
          id: 'new-track',
          annotationId: 'ann_aud_4',
          passageId: passageId,
          speakerName: '旁白',
          voiceName: '新声线',
          duration: const Duration(seconds: 10),
          assetId: 'new',
        ),
      ];
    }
    AudioLineVm line(int i, bool ready) => AudioLineVm(
      id: 'sentence$i',
      passageId: passageId,
      speakerName: '旁白',
      voiceName: '旁白',
      duration: const Duration(seconds: 10),
      startChar: i * 2,
      endChar: i * 2 + 2,
      isReady: ready,
      synthesize: ready
          ? null
          : () async {
              speech.add(i);
              await synth[i].future;
              return line(i, true);
            },
    );
    await scriptGate?.future;
    return List.generate(5, (i) => line(i, i == 0 && scriptGate == null));
  }
}

void main() {
  late _Gateway gw;
  late AppShellController shell;
  late StageSessionController stage;
  setUp(() {
    gw = _Gateway();
    shell = AppShellController(gateway: gw);
    stage = StageSessionController(gateway: gw, shell: shell);
  });
  tearDown(() async {
    stage.dispose();
    shell.dispose();
    await gw.dispose();
  });

  test('JSON、请求头、Bearer 及独立密钥均在预览前被隐藏', () {
    for (final input in [
      '{"apiKey":"leaked 1", "secret": "leaked 2","password": "leaked 3"}',
      '{"token":"leaked", "authorization":"Bearer leaked"}',
      'X-Api-Key: leaked\nAuthorization: Basic leaked',
      'Bearer leaked',
      'sk-leaked',
      'access_token=leaked',
      'https://leaked',
    ]) {
      final clean = redactDiagnosticQuestion(input);
      expect(clean, isNot(contains('leaked')));
      expect(clean, contains('[已隐藏]'));
    }
  });

  testWidgets('局部改写先展示对比，只在确认后替换选区', (t) async {
    t.view.physicalSize = const Size(1280, 850);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await gw.saveNarrativePolicy(
      const NarrativePolicyVm(enableIllustrations: true),
    );
    await t.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
    await t.pumpAndSettle();
    final sc = t.widget<StagePage>(find.byType(StagePage)).stageController;
    final last = sc.activeStage!.passages.last;
    sc.enterAnnotationMode(last.id);
    sc.addSelection(last.content, const StoryTextRange(0, 2));
    await t.pumpAndSettle();
    await t.tap(find.text('局部改写'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, '更简短');
    await t.tap(find.text('预览'));
    await t.pumpAndSettle();
    expect(gw.prompts.single, '更简短 ${last.content.substring(0, 2)}');
    expect(sc.activeStage!.passages.last.content, last.content);
    expect(find.textContaining('改后\n雨夜'), findsOneWidget);
    await t.tap(find.text('仅替换选区'));
    await t.pumpAndSettle();
    expect(
      sc.activeStage!.passages.last.content,
      '雨夜${last.content.substring(2)}',
    );
  });

  test('切换等待旧生成停止，待发内容只在原分支可见', () async {
    await stage.openSession('sess_wugang_1');
    final active = stage.activeStage!;
    final reply = stage.sendMessage('原分支');
    expect(stage.enqueue('留在原处'), isTrue);
    gw.stopGate = Completer<void>();
    final branch = stage.branchFromPassage(active.passages.first.id, '另一条路');
    expect(stage.isSwitchingSession, isTrue);
    expect(await stage.sendMessage('误发'), SendMessageOutcome.cancelledOrStale);
    expect(stage.activeStage!.activeBranchId, active.activeBranchId);
    gw.stopGate!.complete();
    await branch;
    gw.gates.single.complete();
    await reply;
    expect(stage.queued, isNull);
    await stage.switchBranch(active.activeBranchId);
    expect(stage.queued?.text, '留在原处');
    expect(stage.queued?.held, isTrue);
    expect(gw.sent, hasLength(1));
  });

  testWidgets('准备期间停止不会触发首句合成', (t) async {
    await stage.openSession('sess_wugang_1');
    gw.scriptGate = Completer<void>();
    stage.toggleSpeakPassage('p_4');
    await t.pump();
    expect(stage.audioLoading, isTrue);
    stage.stopAudio();
    gw.scriptGate!.complete();
    await t.pump();
    expect(gw.speech, isEmpty);
    expect(stage.activeAudioLine, isNull);
  });

  test('切会话、分支、书签、开局和退出试演均停止旧生成', () async {
    await stage.openSession('sess_wugang_1');
    Future<void> check(Future<void> Function() navigate) async {
      final sid = stage.activeStage!.session.id;
      final n = gw.stops.length;
      final pending = stage.sendMessage('转身');
      expect(stage.isGenerating, isTrue);
      await navigate();
      expect(gw.stops.skip(n), [sid]);
      gw.gates.last.complete();
      expect(await pending, SendMessageOutcome.cancelledOrStale);
    }

    await check(() => stage.openSession('sess_bailu_1'));
    await check(
      () => stage.branchFromPassage(stage.activeStage!.passages.first.id, '支线'),
    );
    await stage.createBookmark('旧梦');
    await check(
      () => stage.switchBranch(
        stage.activeStage!.branches.firstWhere((b) => b.isBookmark).id,
      ),
    );
    await check(
      () => stage.startNewSession(
        inlineScenario: const Scenario(title: '试演'),
        sandbox: true,
      ),
    );
    await check(() async => stage.leaveStage());
    expect(stage.activeStage, isNull);
  });

  testWidgets('700ms 保护、单条待发、正常续发、失败与停止暂挂', (tester) async {
    await stage.openSession('sess_wugang_1');
    final first = stage.sendMessage('第一句');
    expect(stage.enqueue('下一句', brief: '安静'), isTrue);
    expect(stage.enqueue('不覆盖'), isFalse);
    await tester.pump(const Duration(milliseconds: 699));
    stage.stopFromInput();
    expect(gw.stops, isEmpty);
    gw.gates.first.complete();
    await first;
    await tester.pump();
    expect(gw.sent, [('第一句', null), ('下一句', '安静')]);
    expect(stage.enqueue('草稿'), isTrue);
    gw.gates.last.completeError(StateError('离线'));
    await tester.pump();
    expect(stage.queued?.held, isTrue);
    expect(stage.queued?.text, contains('草稿'));
    expect(gw.sent, hasLength(2));
    stage.cancelQueue();
    final stopped = stage.sendMessage('再试');
    stage.enqueue('保留');
    await tester.pump(const Duration(milliseconds: 700));
    stage.stopFromInput();
    expect(gw.stops, ['sess_wugang_1']);
    gw.gates.last.complete();
    await stopped;
    expect(stage.queued?.held, isTrue);
    expect(stage.queued?.text, '保留');
    expect(gw.sent, hasLength(3));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('已有配音重配后停止再播读取新音轨', (tester) async {
    gw.cachedVoice = true;
    await stage.openSession('sess_wugang_1');
    stage.toggleSpeakPassage('p_4');
    await tester.pump();
    stage.regenerateCurrentVoice();
    await tester.pump();
    expect(stage.activeAudioLine?.id, 'new-track', reason: shell.statusToast);
    stage.stopAudio();
    stage.toggleSpeakPassage('p_4');
    await tester.pump();
    expect(gw.reads, ['old', 'new', 'new']);
    expect(stage.activeAudioLine?.id, 'new-track');
    stage.stopAudio();
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('语音首句不等后句，串行预合成两句并按播放窗口推进', (tester) async {
    await stage.openSession('sess_wugang_1');
    stage.toggleSpeakPassage('p_4');
    await tester.pump();
    expect(stage.karaokeClock.isPlaying, isTrue);
    expect(stage.activeAudioLine?.id, 'sentence0');
    expect(gw.speech, [1]);
    await stage.updateCurrentAudioLine(expressiveText: '轻声');
    expect(stage.activeAudioLine!.expressiveText, '轻声');
    gw.synth[1].complete();
    await tester.pump();
    expect(gw.speech, [1, 2]);
    gw.synth[2].complete();
    await tester.pump();
    expect(gw.speech, [1, 2]);
    stage.karaokeClock.onCompleted!();
    await tester.pump(const Duration(milliseconds: 160));
    expect(stage.activeAudioLine?.startChar, 2);
    expect(stage.activeAudioLine?.isReady, isTrue);
    expect(gw.speech, [1, 2, 3]);
    stage.stopAudio();
    gw.synth[3].complete();
    await tester.pump(const Duration(seconds: 3));
    expect(gw.speech, [1, 2, 3]);
  });

  testWidgets('行动芯片追加到已有输入，保留单轮导向，首次点击停止被保护', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
    await tester.pumpAndSettle();
    final input = find.byKey(const Key('vela_stage_input_field'));
    await tester.enterText(input, '已有草稿');
    await tester.tap(find.byKey(const Key('vela_suggestion_chip_sug_1')));
    await tester.pump();
    expect(
      tester.widget<TextField>(input).controller!.text,
      startsWith('已有草稿\n我点头'),
    );
    expect(gw.sent, isEmpty);
    await tester.tap(find.byTooltip('幕后导向'));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('vela_outcome_brief')), '克制');
    await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
    await tester.pump();
    expect(gw.sent.single.$2, '克制');
    await tester.tap(find.byKey(const Key('vela_stage_stop_btn')));
    await tester.pump();
    expect(gw.stops, isEmpty);
    await tester.enterText(input, '下一条');
    await tester.tap(find.byKey(const Key('vela_queue_btn')));
    await tester.pump();
    expect(find.text('待发 · 下一条'), findsOneWidget);
    await tester.tap(find.byTooltip('编辑待发'));
    await tester.pump();
    expect(tester.widget<TextField>(input).controller!.text, '下一条');
    gw.gates.last.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('任务岛依据后端任务快照取消指定任务', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await gw.saveNarrativePolicy(
      const NarrativePolicyVm(enableSilentHistorian: true),
    );
    await tester.pumpWidget(VelaApp(gateway: gw));
    await tester.pumpAndSettle();
    gw.events.add(
      const GatewayBackgroundEvent(
        kind: 'active_tasks_changed',
        tasks: [
          ActiveTask(
            taskId: 'old',
            kind: TaskKind.chronicle,
            label: '史官归档',
            sessionId: 'other',
          ),
          ActiveTask(
            taskId: 'b',
            sessionId: 'another',
            kind: TaskKind.media,
            label: '准备台词',
          ),
          ActiveTask(
            taskId: 'a',
            sessionId: 'second',
            kind: TaskKind.media,
            label: '合成语音',
          ),
        ],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    await tester.tap(find.byKey(const Key('vela_dynamic_island_pill')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byTooltip('取消任务'), findsNWidgets(3));
    await tester.tap(find.byTooltip('取消任务').last);
    await tester.pump();
    expect(gw.cancelled, ['a']);
    gw.events.add(const GatewayBackgroundEvent(kind: 'active_tasks_changed'));
    await tester.pumpAndSettle();
  });

  testWidgets('沙箱禁用持久存储和 WebRTC，sendAction 冷却和熔断独立于 JS', (tester) async {
    final actions = <String>[];
    final bridge = VelariaCardBridgeController(
      onSendAction: actions.add,
      elapsed: () => tester.binding.clock.now().difference(DateTime(2000)),
    );
    bool send() =>
        bridge.handleBridgeMessage('{"type":"sendAction","text":"前往"}');
    expect(send(), isTrue);
    expect(send(), isFalse);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 1200));
      expect(send(), isTrue);
    }
    await tester.pump(const Duration(milliseconds: 1200));
    expect(send(), isFalse);
    expect(bridge.actionError, contains('冷却'));
    await tester.pump(const Duration(seconds: 4));
    expect(send(), isTrue);
    expect(actions, hasLength(6));
    bridge.dispose();
    final html = buildSandboxedCardHtml(
      rawHtml: '<p>卡</p>',
      theme: VelaTheme.stageLight,
    );
    for (final key in [
      'RTCPeerConnection',
      'localStorage',
      'sessionStorage',
      'indexedDB',
      '__velariaMeasureHeight',
    ]) {
      expect(html, contains(key));
    }
    expect(html, isNot(contains('requestUrl: function')));
    expect(
      buildSandboxedCardHtml(
        rawHtml: '',
        theme: VelaTheme.stageLight,
        enableDispatchApi: true,
      ),
      contains('requestUrl: function'),
    );
  });

  testWidgets('窄屏从独立剧本选择身份开局', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await gw.putPlayerProfile(const PlayerProfile(name: '林归', isDefault: true));
    await gw.putScenario(
      const Scenario(
        title: '晨航',
        cast: [sdk.Character(id: 'pilot', name: '船夫')],
        openings: ['日光洒在船头。'],
      ),
    );
    await tester.pumpWidget(VelaApp(gateway: gw));
    await tester.pumpAndSettle();
    await tester.tap(find.text('晨航'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('采用剧本预设').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('完全使用我的身份').last);
    await tester.pumpAndSettle();
    expect(find.text('林归'), findsOneWidget);
    await tester.tap(find.text('登台').last);
    await tester.pumpAndSettle();
    final session = (await gw.listSessions()).singleWhere(
      (s) => s.title == '晨航',
    );
    expect(
      session.snapshot!.playerOverrideMode,
      PlayerOverrideMode.customProfile,
    );
    expect(session.snapshot!.playerName, '林归');
    expect(session.characterName, '船夫');
    expect(session.lastExcerpt, '日光洒在船头。');
  });

  testWidgets('诊断助手只在二次确认后发送脱敏摘要', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(VelaApp(gateway: gw));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vela_nav_settings')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('vela_settings_dev_diagnostics_tile')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('诊断助手'));
    await tester.pumpAndSettle();
    expect(gw.prompts, isEmpty);
    await tester.enterText(find.byType(TextField).last, 'key=test-secret');
    await tester.tap(find.text('预览脱敏摘要与问题'));
    await tester.pumpAndSettle();
    expect(gw.prompts, isEmpty);
    expect(find.textContaining('已隐藏疑似凭据'), findsOneWidget);
    await tester.tap(find.text('确认发送'));
    await tester.pumpAndSettle();
    expect(gw.prompts.single, contains('schemaVersion'));
    expect(gw.prompts.single, isNot(contains('test-secret')));
    expect(find.text('请检查模型设置'), findsOneWidget);
  });

  test('默认安全模式拒绝高危命令与外连', () async {
    await expectLater(
      gw.dispatchRawRequest({
        'type': 'command',
        'command': {'type': 'put_app_settings'},
      }),
      throwsStateError,
    );
    await expectLater(
      gw.requestUrl('https://example.invalid'),
      throwsStateError,
    );
  });
}
