import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'design/test_helpers.dart';

/// 可控流式/故障网关：用于精准覆盖 Wave 8A/8C 乐观气泡、失败回填、model.missing、流式跟底、切剧目竞态与 TTS 方案切换。
class _Wave8AGateway extends DemoVelariaGateway {
  Completer<void>? sendGate;
  Completer<void>? loadSessionGate;
  Completer<void>? listSessionsGate;
  Completer<void>? saveTtsGate;
  Object? sendError;
  StageStreamCallback? activeStream;
  bool limitToSingleTts = false;
  String? lastSynthesizedTtsProfileId;
  int sendCallCount = 0;
  final List<String> sentSessionIds = <String>[];

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    final gate = loadSessionGate;
    if (gate != null) {
      await gate.future;
    }
    return super.loadSession(sessionId);
  }

  @override
  Future<List<SessionSummaryVm>> listSessions() async {
    final gate = listSessionsGate;
    if (gate != null) {
      await gate.future;
    }
    return super.listSessions();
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
    sendCallCount += 1;
    sentSessionIds.add(sessionId);
    activeStream = onStream;
    final gate = sendGate;
    if (gate != null) {
      await gate.future;
    }
    activeStream = null;
    if (sendError != null) {
      final err = sendError!;
      sendError = null;
      throw err;
    }
    return super.sendMessage(sessionId, text, onStream: onStream);
  }

  @override
  Future<TtsProfileVm> saveTtsProfile(
    TtsProfileVm profile, {
    String? secretPlaintext,
  }) async {
    final gate = saveTtsGate;
    if (gate != null) {
      await gate.future;
    }
    return super.saveTtsProfile(profile, secretPlaintext: secretPlaintext);
  }

  @override
  Future<List<TtsProfileVm>> listTtsProfiles() async {
    final all = await super.listTtsProfiles();
    if (limitToSingleTts && all.isNotEmpty) {
      return <TtsProfileVm>[all.first];
    }
    return all;
  }

  @override
  Future<List<AudioLineVm>> prepareAndSynthesizeAudio(
    String sessionId,
    String passageId, {
    bool? runDirector,
    bool force = false,
    String? ttsProfileId,
    String? voice,
  }) {
    lastSynthesizedTtsProfileId = ttsProfileId;
    return super.prepareAndSynthesizeAudio(
      sessionId,
      passageId,
      runDirector: runDirector,
      force: force,
      ttsProfileId: ttsProfileId,
      voice: voice,
    );
  }
}

void main() {
  group('Wave 8A · 舞台核心游玩心流与多媒体触控手感精雕', () {
    testWidgets(
      '1. 发送期间立即呈现乐观玩家气泡与思考等待态；失败静默回填原文防丢字；model.missing 展示可点击配置/备份引导条',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Wave8AGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 1A. 乐观玩家气泡 + 「正在思考…」等待气泡
        gw.sendGate = Completer<void>();
        const draftA = '我推开书店木门，递出潮湿的火漆信。';
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          draftA,
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        await tester.pump();

        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
              .controller!
              .text,
          isEmpty,
        );
        expect(
          find.byKey(const Key('vela_stage_pending_user_passage')),
          findsOneWidget,
        );
        expect(find.text(draftA, findRichText: true), findsOneWidget);
        expect(
          find.byKey(const Key('vela_stage_streaming_passage')),
          findsOneWidget,
        );
        expect(find.text('正在思考…', findRichText: true), findsWidgets);

        gw.sendGate!.complete();
        gw.sendGate = null;
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_stage_pending_user_passage')),
          findsNothing,
        );
        expect(find.text(draftA, findRichText: true), findsOneWidget);

        // 1B. model.missing 失败 -> 原文静默回填防丢字 + 展示可点击「去配置模型 / 恢复备份」引导条
        gw.sendError = const sdk.ApiFailure(
          sdk.ApiError(
            code: 'model.missing',
            message: '尚未配置对话模型',
          ),
        );
        const draftB = '这段绝不能丢的发言草稿。';
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          draftB,
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();

        // 输入框自动静默回填原文
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
              .controller!
              .text,
          draftB,
        );
        // 引导条可见
        expect(
          find.byKey(const Key('vela_stage_missing_model_banner')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('vela_stage_goto_models')), findsOneWidget);
        expect(find.byKey(const Key('vela_stage_goto_backup')), findsOneWidget);

        // 点「去配置模型」直达设置 -> 模型与媒体
        await tester.tap(find.byKey(const Key('vela_stage_goto_models')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_models_section')),
          findsOneWidget,
        );

        // 切回舞台仍保留原文草稿与引导条，再点「恢复备份」直达备份与存储
        await tester.tap(find.byKey(const Key('vela_nav_stage')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
              .controller!
              .text,
          draftB,
        );
        await tester.tap(find.byKey(const Key('vela_stage_goto_backup')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_backup_passphrase_field')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '2. 流式内容增长期间自动跟底；用户主动上滑后稳稳停追并点亮「↓ 舞台有了新进展」，点击滚底',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 680);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Wave8AGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final streamFinder = find.byKey(const Key('vela_stage_reading_stream'));
        ScrollableState scrollState() => tester.state<ScrollableState>(
          find.descendant(
            of: streamFinder,
            matching: find.byType(Scrollable),
          ).first,
        );

        // 发起流式生成并在底部接收多段长文本增量 -> 自动跟底且不弹胶囊
        gw.sendGate = Completer<void>();
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '请细说雾港旧事。',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        await tester.pump();

        for (var i = 0; i < 6; i++) {
          gw.activeStream?.call(
            delta: '第 $i 句：潮雾沿着石阶缓缓蔓延，灯塔的光在雨丝里拉长成一条金线。\n\n',
          );
          await tester.pump();
          await tester.pump();
        }
        expect(
          scrollState().position.maxScrollExtent - scrollState().position.pixels,
          lessThanOrEqualTo(4.0),
        );
        expect(find.byKey(const Key('vela_new_progress_pill')), findsNothing);

        // 用户主动上滑回看历史（生成中存在持续脉冲动效，按固定帧推进避免无限等待）
        await tester.drag(streamFinder, const Offset(0, 500));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final pausedPixels = scrollState().position.pixels;
        expect(
          scrollState().position.maxScrollExtent - pausedPixels,
          greaterThan(120.0),
        );

        // 流式继续增长 -> 严禁抢走滚动条，立即点亮「↓ 舞台有了新进展」
        for (var i = 6; i < 12; i++) {
          gw.activeStream?.call(
            delta: '第 $i 句：远处传来低沉汽笛，柜台上的青瓷茶盏微微泛起涟漪。\n\n',
          );
          await tester.pump();
        }
        expect(scrollState().position.pixels, closeTo(pausedPixels, 2.0));
        expect(find.byKey(const Key('vela_new_progress_pill')), findsOneWidget);

        // 点击「↓ 舞台有了新进展」平滑滚底并隐藏胶囊
        await tester.tap(find.byKey(const Key('vela_new_progress_pill')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          scrollState().position.maxScrollExtent - scrollState().position.pixels,
          lessThanOrEqualTo(4.0),
        );
        expect(find.byKey(const Key('vela_new_progress_pill')), findsNothing);

        gw.sendGate!.complete();
        gw.sendGate = null;
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '3. 段落微工具条：隐藏态零幽灵高、全舞台互斥、手机长按唤起、复制原文可用',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        String? copiedText;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<dynamic, dynamic>;
              copiedText = args['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 确认 p_3 与 p_4 都在视口内，初始隐藏态工具条高度严格为 0（零幽灵空白）
        expect(find.byKey(const Key('vela_stage_passage_p_3')), findsOneWidget);
        expect(find.byKey(const Key('vela_stage_passage_p_4')), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const Key('vela_passage_actions_p_3'))).height,
          0.0,
        );
        expect(
          tester.getSize(find.byKey(const Key('vela_passage_actions_p_4'))).height,
          0.0,
        );

        // 点击 p_3 -> 展开 p_3 工具条
        await tester.tap(find.byKey(const Key('vela_passage_player_p_3')));
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byKey(const Key('vela_passage_actions_p_3'))).height,
          greaterThan(20.0),
        );
        expect(find.byKey(const Key('vela_action_copy_p_3')), findsOneWidget);

        // 再点 p_4 -> p_4 展开且 p_3 自动互斥收起至 0 高度
        await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byKey(const Key('vela_passage_actions_p_4'))).height,
          greaterThan(20.0),
        );
        expect(
          tester.getSize(find.byKey(const Key('vela_passage_actions_p_3'))).height,
          0.0,
        );

        // 长按 p_3 -> 唤起 p_3 工具条并收起 p_4
        await tester.longPress(find.byKey(const Key('vela_passage_player_p_3')));
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byKey(const Key('vela_passage_actions_p_3'))).height,
          greaterThan(20.0),
        );
        expect(
          tester.getSize(find.byKey(const Key('vela_passage_actions_p_4'))).height,
          0.0,
        );

        // 点击复制按钮 -> 写入剪贴板并弹轻提示
        await tester.tap(find.byKey(const Key('vela_action_copy_p_3')));
        await tester.pump();
        expect(copiedText, isNotNull);
        expect(copiedText, isNotEmpty);
        expect(find.text('已复制段落内容'), findsOneWidget);
        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets(
      '4. 开场页「最近继续」剧目重命名（含非空校验）与安全确认删除全链路',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_recent_session_sess_wugang_1')),
          findsOneWidget,
        );

        // 打开菜单 -> 重命名剧目
        await tester.tap(find.byKey(const Key('vela_recent_menu_sess_wugang_1')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_recent_rename_sess_wugang_1')),
        );
        await tester.pumpAndSettle();

        // 空名称被校验拦截
        await tester.enterText(
          find.byKey(const Key('vela_rename_session_field')),
          '   ',
        );
        await tester.tap(find.byKey(const Key('vela_rename_session_confirm')));
        await tester.pumpAndSettle();
        expect(find.text('名称不能为空'), findsOneWidget);

        // 填入有效新名称并提交
        await tester.enterText(
          find.byKey(const Key('vela_rename_session_field')),
          '雾港夜雨 · 珍藏版',
        );
        await tester.tap(find.byKey(const Key('vela_rename_session_confirm')));
        await tester.pumpAndSettle();
        expect(find.text('雾港夜雨 · 珍藏版'), findsOneWidget);

        // 打开菜单 -> 删除剧目 -> 先点取消保留，再点确认彻底删除
        await tester.tap(find.byKey(const Key('vela_recent_menu_sess_wugang_1')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_recent_delete_sess_wugang_1')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_confirm_cancel')), findsOneWidget);
        expect(find.byKey(const Key('vela_confirm_ok')), findsOneWidget);

        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_recent_session_sess_wugang_1')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('vela_recent_menu_sess_wugang_1')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_recent_delete_sess_wugang_1')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_recent_session_sess_wugang_1')),
          findsNothing,
        );
        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets(
      '5. 手机端划词显示移动文案，系统返回键优先退出划词态，二次返回才回开场页',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableIllustrations: true),
        );
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 唤起末段工具条并进入划词态
        await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_action_illustrate_p_4')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_annotation_confirm_bar')),
          findsOneWidget,
        );
        expect(find.text(VelaL10n.stage.mobileSelectHint), findsOneWidget);
        expect(find.text(VelaL10n.stage.desktopSelectHint), findsNothing);

        // 第一次系统返回：仅退出划词态，仍留在舞台
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_annotation_confirm_bar')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_stage_reading_stream')),
          findsOneWidget,
        );

        // 第二次系统返回：离开舞台回到开场页
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);
      },
    );

    testWidgets(
      '6. ImageMaskCanvas 嵌在 ListView 内上下涂抹时产生有效笔画且外层列表不抢滚，画布外表单仍可正常滚动',
      (tester) async {
        tester.view.physicalSize = const Size(390, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final maskController = ImageMaskController();
        final scrollController = ScrollController();
        addTearDown(maskController.dispose);
        addTearDown(scrollController.dispose);

        await tester.pumpWidget(
          wrapVelaTestApp(
            mediaSize: const Size(390, 760),
            Scaffold(
              body: ListView(
                controller: scrollController,
                padding: const EdgeInsets.all(16),
                children: <Widget>[
                  ImageMaskCanvas(
                    image: MemoryImage(kTestPngRed),
                    controller: maskController,
                    maxHeight: 260,
                  ),
                  const SizedBox(height: 16),
                  Container(
                    key: const Key('outer_form_block'),
                    height: 900,
                    color: Colors.amber.withValues(alpha: 0.1),
                    alignment: Alignment.topCenter,
                    padding: const EdgeInsets.all(24),
                    child: const Text('画布下方表单区'),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(maskController.hasMask, isFalse);
        expect(scrollController.offset, 0.0);

        // 在画布内大幅度垂直上下涂抹 -> 产生有效笔画，外层 ListView 绝不抢滚
        final canvasCenter = tester.getCenter(
          find.byKey(const Key('vela_image_mask_canvas')),
        );
        final stroke = await tester.startGesture(
          canvasCenter - const Offset(0, 40),
        );
        await stroke.moveBy(const Offset(0, 90));
        await stroke.moveBy(const Offset(18, -60));
        await stroke.up();
        await tester.pumpAndSettle();

        expect(maskController.hasMask, isTrue);
        expect(maskController.strokes, hasLength(1));
        expect(maskController.strokes.first.points.length, greaterThan(1));
        expect(scrollController.offset, 0.0);

        // 在画布外的下方表单区拖动 -> 外层 ListView 正常滚动
        final formTopLeft = tester.getTopLeft(
          find.byKey(const Key('outer_form_block')),
        );
        await tester.dragFrom(
          formTopLeft + const Offset(80, 40),
          const Offset(0, -240),
        );
        await tester.pumpAndSettle();
        expect(scrollController.offset, greaterThan(100.0));
      },
    );

    testWidgets(
      '7. 灯箱左右滑切、双击缩放切锁翻页、未缩放下滑关闭，及舞台 FadeTransition 打开无异常',
      (tester) async {
        tester.view.physicalSize = const Size(420, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var closed = false;
        final items = <LightboxImageItem>[
          LightboxImageItem(
            id: 'lb-1',
            image: MemoryImage(kTestPngRed),
            quote: '第一幅画面',
          ),
          LightboxImageItem(
            id: 'lb-2',
            image: MemoryImage(kTestPngBlue),
            quote: '第二幅画面',
          ),
          LightboxImageItem(
            id: 'lb-3',
            image: MemoryImage(kTestPngRed),
            quote: '第三幅画面',
          ),
        ];

        await tester.pumpWidget(
          wrapVelaTestApp(
            mediaSize: const Size(420, 820),
            LightboxCurtainView(
              items: items,
              initialIndex: 0,
              onClose: () => closed = true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('1 / 3'), findsOneWidget);

        // 左右原生滑切到第 2 张
        await tester.drag(
          find.byKey(const Key('vela_lightbox_pageview')),
          const Offset(-320, 0),
        );
        await tester.pumpAndSettle();
        expect(find.text('2 / 3'), findsOneWidget);

        // 双击放大至 ~2.2x -> PageView 自动切为 NeverScrollableScrollPhysics
        final viewerCenter = tester.getCenter(
          find.byKey(const Key('vela_lightbox_viewer')),
        );
        await tester.tapAt(viewerCenter);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(viewerCenter);
        await tester.pumpAndSettle();

        final zoomedViewer = tester.widget<InteractiveViewer>(
          find.byKey(const Key('vela_lightbox_viewer')),
        );
        expect(
          zoomedViewer.transformationController!.value.getMaxScaleOnAxis(),
          greaterThan(1.5),
        );
        final zoomedPageView = tester.widget<PageView>(
          find.byKey(const Key('vela_lightbox_pageview')),
        );
        expect(zoomedPageView.physics, isA<NeverScrollableScrollPhysics>());

        // 再次双击还原 1.0x
        await tester.tapAt(viewerCenter);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(viewerCenter);
        await tester.pumpAndSettle();
        expect(
          zoomedViewer.transformationController!.value.getMaxScaleOnAxis(),
          closeTo(1.0, 0.05),
        );

        // 未缩放态向下轻滑超过阈值优雅关闭灯箱
        await tester.drag(
          find.byKey(const Key('vela_lightbox_pageview')),
          const Offset(0, 180),
        );
        await tester.pumpAndSettle();
        expect(closed, isTrue);

        // 从舞台点击插画以 FadeTransition 打开灯箱无异常
        final gw = DemoVelariaGateway();
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableIllustrations: true),
        );
        addTearDown(gw.dispose);
        tester.view.physicalSize = const Size(1280, 860);
        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        await tester.drag(
          find.byKey(const Key('vela_stage_reading_stream')),
          const Offset(0, 1400),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_inline_illus_image_illus_1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_lightbox_pageview')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const Key('vela_lightbox_close')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_lightbox_pageview')), findsNothing);
      },
    );

    testWidgets(
      '8. MiniAudioBar 切声线打开真实 TTS 方案列表（>=2 切换默认并重配，<=1 引导去设置），彻底无假 Toast',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // 8A. >= 2 套语音方案 -> 弹真实列表底抽屉并切换默认重配
        final gw = _Wave8AGateway();
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableVoice: true),
        );
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_action_speak_p_4')));
        await tester.pump();
        expect(find.byKey(const Key('vela_mini_audio_bar')), findsOneWidget);

        await tester.tap(find.byKey(const Key('vela_mini_audio_switch_voice')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // 绝不出现旧假 Toast
        expect(find.textContaining('温润清浅 · 叙事女声'), findsNothing);
        // 呈现真实 TTS 方案列表
        expect(find.byKey(const Key('vela_voice_picker_sheet')), findsOneWidget);
        expect(find.byKey(const Key('vela_voice_profile_tts_fish')), findsOneWidget);
        expect(find.byKey(const Key('vela_voice_profile_tts_mimo')), findsOneWidget);
        expect(
          find.byKey(const Key('vela_voice_profile_tts_minimax')),
          findsOneWidget,
        );

        // 点选 MiMo V2.5 TTS -> 设为默认并立即重配当前段
        await tester.tap(find.byKey(const Key('vela_voice_profile_tts_mimo')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(gw.lastSynthesizedTtsProfileId, 'tts_mimo');
        final updatedProfiles = await gw.listTtsProfiles();
        expect(
          updatedProfiles.firstWhere((p) => p.id == 'tts_mimo').isDefault,
          isTrue,
        );

        // 关闭播控条释放时钟
        await tester.tap(find.byKey(const Key('vela_mini_audio_close')));
        await tester.pumpAndSettle();

        // 8B. <= 1 套语音方案 -> 弹出轻提示并支持一键跳「设置 → 模型与媒体」
        final singleGw = _Wave8AGateway()..limitToSingleTts = true;
        await singleGw.saveNarrativePolicy(
          const NarrativePolicyVm(enableVoice: true),
        );
        addTearDown(singleGw.dispose);

        await tester.pumpWidget(
          VelaApp(
            key: const ValueKey<String>('wave8a_single_tts_app'),
            gateway: singleGw,
            openLatestOnStart: true,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_action_speak_p_4')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_mini_audio_switch_voice')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byKey(const Key('vela_voice_setup_guide')), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_voice_goto_settings')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_models_section')),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets(
      '9. [Wave 8C] 舞台快速退出再进入（中途无 pumpAndSettle）零 ScrollController / FocusNode 异常',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        for (var i = 0; i < 3; i++) {
          await tester.tap(find.byKey(const Key('vela_stage_back_landing')));
          await tester.pump(const Duration(milliseconds: 20));
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);

          await tester.tap(
            find.byKey(const Key('vela_recent_session_sess_wugang_1')),
          );
          await tester.pump(const Duration(milliseconds: 20));
          expect(tester.takeException(), isNull);
        }
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_stage_reading_stream')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '快速重入后仍可正常输入',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '10. [Wave 8C] 主动停止后立刻重发，旧迟到失败绝不误回填；切剧目异步窗口期不把旧草稿发给新剧目',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Wave8AGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 10A. 主动停止旧生成并立刻重发新消息，旧迟到失败绝不回填旧文本
        final oldGate = Completer<void>();
        gw.sendGate = oldGate;
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '已停止的旧发言',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        await tester.pump();

      // 防误触窗口结束后主动停止
      await tester.pump(const Duration(milliseconds: 700));
        await tester.tap(find.byKey(const Key('vela_stage_stop_btn')));
        await tester.pump();

        // 立刻重发新消息
        final newGate = Completer<void>();
        gw.sendGate = newGate;
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '新的正式发言',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        await tester.pump();

        // 旧请求迟到报错 -> 必须被视为 cancelledOrStale，绝不回填也不中断新请求
        oldGate.completeError(StateError('旧请求迟到异常'));
        await tester.pump();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
              .controller!
              .text,
          isEmpty,
        );

        // 新请求正常完成
        newGate.complete();
        gw.sendGate = null;
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
              .controller!
              .text,
          isEmpty,
        );
        expect(find.text('新的正式发言', findRichText: true), findsOneWidget);

        // 10B. 切剧目异步窗口期：openSession 拿到新会话立即通知，切换期间阻断旧草稿误发
        final otherChar = (await gw.listCharacters()).last;
        final secondStage = await gw.startSession(characterId: otherChar.id);
        final sessionsNow = await gw.listSessions();
        expect(sessionsNow.length, greaterThanOrEqualTo(2));

        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '属于旧剧目的草稿',
        );
        await tester.pump();

        // 打开回开场页进入第二个剧目时，挂起 loadSession 与 listSessions
        await tester.tap(find.byKey(const Key('vela_stage_back_landing')));
        await tester.pumpAndSettle();
        // 先重新进入第一剧目写草稿，再通过侧栏/开场页切换并卡住 listSessions
        await tester.tap(
          find.byKey(const Key('vela_recent_session_sess_wugang_1')),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
              .controller!
              .text,
          '属于旧剧目的草稿',
        );

        // 卡住 listSessions：切到第二剧目拿到 loaded 后应立即切草稿，无需等 listSessions
        final listGate = Completer<void>();
        gw.listSessionsGate = listGate;
        await tester.tap(find.byKey(const Key('vela_stage_back_landing')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(Key('vela_recent_session_${secondStage.session.id}')),
        );
        await tester.pump();
        await tester.pump();

        // 此时 listSessions 仍未返回，但舞台已切换到新剧目且输入框已切为新剧目空草稿
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
              .controller!
              .text,
          isEmpty,
        );
        final sendCountBefore = gw.sendCallCount;
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        expect(gw.sendCallCount, sendCountBefore);

        listGate.complete();
        gw.listSessionsGate = null;
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '11. [Wave 8C] 轻微上滑 40px 期间持续流式吐字不被拉回底部，且亮起「↓ 舞台有了新进展」',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 680);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Wave8AGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final streamFinder = find.byKey(const Key('vela_stage_reading_stream'));
        ScrollableState scrollState() => tester.state<ScrollableState>(
          find.descendant(
            of: streamFinder,
            matching: find.byType(Scrollable),
          ).first,
        );

        gw.sendGate = Completer<void>();
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '细述雨夜长谈。',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        await tester.pump();

        for (var i = 0; i < 6; i++) {
          gw.activeStream?.call(
            delta: '前段第 $i 句：檐角雨滴敲打石阶，炉火发出细碎轻响。\n\n',
          );
        await tester.pump(const Duration(milliseconds: 400));
          await tester.pump();
        }
        expect(
          scrollState().position.maxScrollExtent - scrollState().position.pixels,
          lessThanOrEqualTo(4.0),
        );

        // 仅轻微上滑约 40px（严格位于旧 120px 阈值内）
        await tester.drag(streamFinder, const Offset(0, 58));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        final pausedPixels = scrollState().position.pixels;
        final dist = scrollState().position.maxScrollExtent - pausedPixels;
        expect(dist, greaterThan(15.0));
        expect(dist, lessThan(110.0));

        // 继续流式吐字 -> 绝不强拉回底，且亮起「↓ 舞台有了新进展」
        for (var i = 6; i < 10; i++) {
          gw.activeStream?.call(
            delta: '续段第 $i 句：远山灯火在雾色中忽明忽暗。\n\n',
          );
        await tester.pump(const Duration(milliseconds: 400));
          await tester.pump();
        }
        expect(scrollState().position.pixels, closeTo(pausedPixels, 2.0));
        expect(find.byKey(const Key('vela_new_progress_pill')), findsOneWidget);

        gw.sendGate!.complete();
        gw.sendGate = null;
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '12. [Wave 8C] 朗读同段进入划词仍可正常点选原文；遮罩单指轻点落点有效；灯箱重新折叠 NSFW 重置缩放；播控条切声线竞态保护',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // 12A. 朗读同段进入划词 -> AnnotatableStoryText 优先渲染且可正常划词
        final gw = _Wave8AGateway();
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableIllustrations: true, enableVoice: true),
        );
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(find.byKey(const Key('vela_action_speak_p_4')));
        await tester.pump();
        expect(find.byKey(const Key('vela_passage_karaoke_p_4')), findsOneWidget);

        // 朗读中进入同段划词（出现 MiniAudioBar 后先滚底再点开 p_4 工具条并进入划词）
        await tester.drag(
          find.byKey(const Key('vela_stage_reading_stream')),
          const Offset(0, -160),
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(find.byKey(const Key('vela_action_illustrate_p_4')));
        await tester.pump();
        expect(
          find.byKey(const Key('vela_passage_annotatable_p_4')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('vela_passage_karaoke_p_4')), findsNothing);
        // 在朗读态下划词点选原文仍可正常生效（点选整句后生成选段胶囊）
        await tester.tap(find.byKey(const Key('vela_passage_annotatable_p_4')));
        await tester.pump();
        expect(find.byKey(const Key('vela_annotation_confirm_bar')), findsOneWidget);
        expect(find.textContaining('已选 1 处'), findsOneWidget);
        // 退出划词回到朗读态
        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('vela_annotation_confirm_bar')),
            matching: find.text(VelaL10n.common.cancel),
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('vela_passage_karaoke_p_4')), findsOneWidget);

        // 12B. 迷你播控条切声线竞态保护：保存期间主动停止播放 -> 保存返回后绝不重启播放
        gw.saveTtsGate = Completer<void>();
        gw.lastSynthesizedTtsProfileId = null;
        await tester.tap(find.byKey(const Key('vela_mini_audio_switch_voice')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(find.byKey(const Key('vela_voice_profile_tts_mimo')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        // 在保存完成前手动关闭播控条停止播放
        await tester.tap(find.byKey(const Key('vela_mini_audio_close')));
        await tester.pump();
        expect(find.byKey(const Key('vela_mini_audio_bar')), findsNothing);

        // 此时保存返回 -> 不得重启或抢占播放
        gw.saveTtsGate!.complete();
        gw.saveTtsGate = null;
        await tester.pumpAndSettle();
        expect(gw.lastSynthesizedTtsProfileId, isNull);
        expect(find.byKey(const Key('vela_mini_audio_bar')), findsNothing);

        // 12C. ImageMaskCanvas 单指轻点不拖动即可落圆点遮罩
        final maskCtrl = ImageMaskController();
        addTearDown(maskCtrl.dispose);
        await tester.pumpWidget(
          wrapVelaTestApp(
            mediaSize: const Size(420, 760),
            Scaffold(
              body: Center(
                child: ImageMaskCanvas(
                  image: MemoryImage(kTestPngRed),
                  controller: maskCtrl,
                  maxHeight: 240,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(maskCtrl.hasMask, isFalse);
        await tester.tap(find.byKey(const Key('vela_image_mask_canvas')));
        await tester.pumpAndSettle();
        expect(maskCtrl.hasMask, isTrue);
        expect(maskCtrl.strokes, hasLength(1));
        expect(maskCtrl.strokes.first.points, hasLength(1));

        // 12D. LightboxCurtainView 重新折叠 NSFW 遮罩同步重置缩放矩阵，恢复滑切
        await tester.pumpWidget(
          wrapVelaTestApp(
            mediaSize: const Size(420, 820),
            LightboxCurtainView(
              items: <LightboxImageItem>[
                LightboxImageItem(
                  id: 'nsfw-1',
                  image: MemoryImage(kTestPngRed),
                  isNsfw: true,
                ),
                LightboxImageItem(
                  id: 'safe-2',
                  image: MemoryImage(kTestPngBlue),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_nsfw_reveal')));
        await tester.pumpAndSettle();
        final viewerCenter = tester.getCenter(
          find.byKey(const Key('vela_lightbox_viewer')),
        );
        await tester.tapAt(viewerCenter);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(viewerCenter);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<PageView>(find.byKey(const Key('vela_lightbox_pageview')))
              .physics,
          isA<NeverScrollableScrollPhysics>(),
        );
        // 重新折叠 NSFW 遮罩 -> 立即重置缩放并解锁 PageView 滑切
        await tester.tap(find.byKey(const Key('vela_nsfw_refold')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<PageView>(find.byKey(const Key('vela_lightbox_pageview')))
              .physics,
          isA<PageScrollPhysics>(),
        );
      },
    );
  });
}
