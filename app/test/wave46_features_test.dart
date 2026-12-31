import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

class _FinishReasonTestGateway extends DemoVelariaGateway {
  _FinishReasonTestGateway({
    this.tailFinishReason = FinishReasonKind.length,
    this.throwContentFilterOnSend = false,
  });

  final FinishReasonKind tailFinishReason;
  final bool throwContentFilterOnSend;
  int nextTurnCalls = 0;

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    final stage = await super.loadSession(sessionId);
    if (stage.passages.isEmpty) return stage;
    final patched = List<PassageVm>.from(stage.passages);
    patched[patched.length - 1] = patched.last.copyWith(
      finishReason: tailFinishReason,
    );
    return stage.copyWith(passages: patched);
  }

  @override
  Future<StageStateVm> nextTurn(
    String sessionId, {
    String? directorPreviewId,
    DirectorBriefPatch? directorBriefOverride,
    bool retryPendingUser = false,
    StageStreamCallback? onStream,
  }) async {
    nextTurnCalls += 1;
    return super.nextTurn(
      sessionId,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      retryPendingUser: retryPendingUser,
      onStream: onStream,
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
    DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    if (throwContentFilterOnSend) {
      throw const sdk.ApiFailure(
        sdk.ApiError(
          code: 'provider.content_filter',
          message: '服务商的内容策略拦截了本次回应，未返回正文。',
        ),
      );
    }
    return super.sendMessage(sessionId, text, onStream: onStream);
  }
}

void main() {
  group('Wave 4.6 · 模块化风格开关块、LLM 官方采样与思考参数、舞台 FinishReason 轻提示', () {
    testWidgets('模块化 NarrativeStyle：预置 4 块开关、上移下移排序、添加模块空标题拦截与实时预览持久化', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = DemoVelariaGateway();
      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_nav_library')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('素材库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(VelaL10n.library.stylesAndSkills));
      await tester.pumpAndSettle();

      // 默认选中「沉浸叙事」，展示 4 枚预置文学开关块
      expect(find.byKey(const Key('vela_style_card_style_immersive')), findsOneWidget);
      expect(find.byKey(const Key('vela_style_blocks_section')), findsOneWidget);
      expect(find.byKey(const Key('vela_style_block_blk_sensory')), findsOneWidget);
      expect(find.byKey(const Key('vela_style_block_blk_dialogue')), findsOneWidget);
      expect(find.byKey(const Key('vela_style_block_blk_pov')), findsOneWidget);
      expect(find.byKey(const Key('vela_style_block_blk_pacing')), findsOneWidget);

      final editorScroll = find
          .descendant(
            of: find.byKey(const Key('vela_library_page')),
            matching: find.byType(Scrollable),
          )
          .last;

      // 展开「预览完整生效指令」
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_style_preview_toggle')),
        200,
        scrollable: editorScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_style_preview_toggle')));
      await tester.pumpAndSettle();

      String currentPreview() =>
          tester
              .widget<SelectableText>(
                find.byKey(const Key('vela_style_preview_body')),
              )
              .data ??
          '';

      expect(currentPreview(), contains('用简体中文，以角色能感知的细节推进故事。'));
      expect(currentPreview(), contains('多写人物可感知的细微动作'));
      expect(currentPreview(), contains('对白贴合人物性格与当下情绪'));
      expect(currentPreview(), isNot(contains('使用第三人称限知视角叙述')));

      // 开启第 3 块并上移到第 1 位，验证预览顺序实时变化
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_style_block_toggle_blk_pov')),
        -160,
        scrollable: editorScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_style_block_toggle_blk_pov')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_style_block_up_blk_pov')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('vela_style_block_up_blk_pov')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_style_block_up_blk_pov')));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_style_preview_body')),
        200,
        scrollable: editorScroll,
      );
      await tester.pumpAndSettle();
      final reorderedPreview = currentPreview();
      expect(
        reorderedPreview.indexOf('使用第三人称限知视角叙述'),
        lessThan(reorderedPreview.indexOf('多写人物可感知的细微动作')),
      );

      // 点击「添加模块」-> 空标题行内拦截 -> 输入合法标题与内容添加
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_style_block_add')),
        -120,
        scrollable: editorScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_style_block_add')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_style_block_confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_style_block_title_error')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('vela_style_block_title_field')),
        '雾港潮汐声效',
      );
      await tester.enterText(
        find.byKey(const Key('vela_style_block_content_field')),
        '适时穿插港口雾笛与雨滴敲窗的细声。',
      );
      await tester.tap(find.byKey(const Key('vela_style_block_confirm')));
      await tester.pumpAndSettle();
      expect(find.text('雾港潮汐声效'), findsOneWidget);

      // 保存风格并校验网关持久化结果
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_style_save_btn')),
        -300,
        scrollable: editorScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_style_save_btn')));
      await tester.pumpAndSettle();

      final saved = (await gw.listStyles()).firstWhere(
        (s) => s.id == 'style_immersive',
      );
      expect(saved.blocks, hasLength(5));
      expect(saved.blocks.first.id, 'blk_pov');
      expect(saved.blocks.first.enabled, isTrue);
      expect(saved.blocks.last.title, '雾港潮汐声效');
      expect(saved.renderPreview(), contains('适时穿插港口雾笛与雨滴敲窗的细声。'));

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
      '文本模型编辑页切换 OpenAI / Gemini / Anthropic / Ollama 官方参数条件显隐、校验留表与 390px 窄屏零溢出',
      (tester) async {
        // 1. 宽屏测试条件显隐 + Anthropic 提示 + 校验失败留表单 + 正常保存
        tester.view.physicalSize = const Size(1280, 920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();

        // 打开 OpenAI 预设编辑弹窗并展开「高级采样与思考参数」
        await tester.tap(find.byKey(const Key('vela_llm_preset_openai')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_llm_advanced_toggle')));
        await tester.pumpAndSettle();

        // OpenAI 兼容：显示温度/Top-P/最大输出/频率惩罚/存在惩罚/推理强度；隐藏 Top-K 与思考预算
        expect(find.byKey(const Key('vela_llm_temp_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_top_p_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_max_tokens_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_freq_penalty_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_pres_penalty_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_effort_high')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_top_k_field')), findsNothing);
        expect(find.byKey(const Key('vela_llm_thinking_budget_field')), findsNothing);

        // 切到 Gemini：显示 Top-K、频率/存在惩罚、思考预算与推理强度
        await tester.tap(find.byKey(const Key('vela_llm_backend_gemini')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_llm_top_k_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_freq_penalty_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_pres_penalty_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_thinking_budget_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_effort_high')), findsOneWidget);

        // 切到 Anthropic：显示 Top-K 与思考预算；隐藏频率/存在惩罚与推理强度；输入 >0 思考预算呈现极轻提示
        await tester.tap(find.byKey(const Key('vela_llm_backend_anthropic')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_llm_top_k_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_thinking_budget_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_freq_penalty_field')), findsNothing);
        expect(find.byKey(const Key('vela_llm_pres_penalty_field')), findsNothing);
        expect(find.byKey(const Key('vela_llm_effort_high')), findsNothing);
        expect(find.byKey(const Key('vela_llm_anthropic_thinking_hint')), findsNothing);

        await tester.enterText(
          find.byKey(const Key('vela_llm_thinking_budget_field')),
          '500',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_llm_anthropic_thinking_hint')),
          findsOneWidget,
        );
        expect(
          find.text('开启思考时，Anthropic 官方接口将自动忽略温度与 Top-P/Top-K'),
          findsOneWidget,
        );

        // 故意提交非法 Anthropic 思考预算 (500 < 1024)：校验失败时表单保留输入不关闭并展示清晰错误
        await tester.ensureVisible(
          find.byKey(const Key('vela_provider_save_confirm')),
        );
        await tester.tap(find.byKey(const Key('vela_provider_save_confirm')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_provider_save_error')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_thinking_budget_field')), findsOneWidget);

        // 切到 Ollama：显示通用 3 项 + Top-K + 频率/存在惩罚（对齐后端 Ollama Options）
        await tester.ensureVisible(
          find.byKey(const Key('vela_llm_backend_ollama')),
        );
        await tester.tap(find.byKey(const Key('vela_llm_backend_ollama')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_llm_top_k_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_freq_penalty_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_pres_penalty_field')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_thinking_budget_field')), findsNothing);
        expect(find.byKey(const Key('vela_llm_effort_high')), findsNothing);

        // 切回 OpenAI 兼容并填入合法采样与推理强度保存
        await tester.ensureVisible(find.byKey(const Key('vela_llm_backend_openAiCompat')));
        await tester.tap(find.byKey(const Key('vela_llm_backend_openAiCompat')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_provider_name_input')),
          'OpenAI 精调方案',
        );
        await tester.enterText(find.byKey(const Key('vela_llm_temp_field')), '0.8');
        await tester.enterText(
          find.byKey(const Key('vela_llm_freq_penalty_field')),
          '0.3',
        );
        await tester.ensureVisible(
          find.byKey(const Key('vela_llm_effort_high')),
        );
        await tester.tap(find.byKey(const Key('vela_llm_effort_high')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('vela_provider_save_confirm')),
        );
        await tester.tap(find.byKey(const Key('vela_provider_save_confirm')));
        await tester.pumpAndSettle();

        final savedProv = (await gw.listProviders()).firstWhere(
          (p) => p.name == 'OpenAI 精调方案',
        );
        expect(savedProv.temperature, closeTo(0.8, 0.001));
        expect(savedProv.frequencyPenalty, closeTo(0.3, 0.001));
        expect(savedProv.reasoningEffort, LlmReasoningEffortVm.high);
        expect(savedProv.topK, isNull);
        expect(savedProv.thinkingBudget, isNull);

        // 2. 390px 窄屏下打开编辑弹窗并展开高级采样参数，校验零溢出异常
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpAndSettle();

        if (find
            .byKey(const Key('vela_settings_mobile_directory'))
            .evaluate()
            .isNotEmpty) {
          await tester.tap(
            find.byKey(const Key('vela_settings_tab_modelsAndMedia')),
          );
          await tester.pumpAndSettle();
        }

        final settingsScroll = find
            .descendant(
              of: find.byKey(const Key('vela_settings_models_section')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(Key('vela_llm_edit_${savedProv.id}')),
          220,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_llm_edit_${savedProv.id}')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('vela_llm_advanced_toggle')),
        );
        await tester.tap(find.byKey(const Key('vela_llm_advanced_toggle')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(
          find.byKey(const Key('vela_llm_backend_anthropic')),
        );
        await tester.tap(find.byKey(const Key('vela_llm_backend_anthropic')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets(
      'StoryPassageTile FinishReason 轻标：length 末楼显示续一轮、contentFilter/cancelled/other 清晰展示、stop 零占位',
      (tester) async {
        var continueTapped = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: buildVelaThemeData(VelaTheme.stageLight),
            home: Scaffold(
              body: ListView(
                children: <Widget>[
                  StoryPassageTile(
                    id: 'p_stop',
                    kind: StoryPassageKind.dialogue,
                    speakerName: '沈清梧',
                    content: '正常结束的一段对话。',
                    finishReason: FinishReasonKind.stop,
                    isLastPassage: true,
                    onContinueTurn: () => continueTapped += 1,
                  ),
                  StoryPassageTile(
                    id: 'p_len_mid',
                    kind: StoryPassageKind.dialogue,
                    speakerName: '沈清梧',
                    content: '非末楼被截断的段落。',
                    finishReason: FinishReasonKind.length,
                    isLastPassage: false,
                    onContinueTurn: () => continueTapped += 1,
                  ),
                  StoryPassageTile(
                    id: 'p_len_last',
                    kind: StoryPassageKind.dialogue,
                    speakerName: '沈清梧',
                    content: '末楼达到输出上限的段落。',
                    finishReason: FinishReasonKind.length,
                    isLastPassage: true,
                    onContinueTurn: () => continueTapped += 1,
                  ),
                  const StoryPassageTile(
                    id: 'p_filter',
                    kind: StoryPassageKind.narration,
                    content: '被服务商截断的叙述。',
                    finishReason: FinishReasonKind.contentFilter,
                  ),
                  const StoryPassageTile(
                    id: 'p_cancel',
                    kind: StoryPassageKind.narration,
                    content: '用户手动停止的叙述。',
                    finishReason: FinishReasonKind.cancelled,
                  ),
                  const StoryPassageTile(
                    id: 'p_other',
                    kind: StoryPassageKind.narration,
                    content: '其他异常结束的叙述。',
                    finishReason: FinishReasonKind.other,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // stop 零占位零文字
        expect(find.byKey(const Key('vela_finish_reason_p_stop')), findsNothing);
        expect(find.byKey(const Key('vela_finish_continue_p_stop')), findsNothing);

        // 非末楼 length 仅轻标，无「续一轮」
        expect(find.byKey(const Key('vela_finish_reason_p_len_mid')), findsOneWidget);
        expect(find.byKey(const Key('vela_finish_continue_p_len_mid')), findsNothing);

        // 末楼 length 展示「达到输出上限」与「续一轮」且点击直接回调
        expect(find.byKey(const Key('vela_finish_reason_p_len_last')), findsOneWidget);
        expect(find.byKey(const Key('vela_finish_continue_p_len_last')), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_finish_continue_p_len_last')));
        await tester.pumpAndSettle();
        expect(continueTapped, 1);

        // contentFilter / cancelled / other
        expect(find.text('服务商中途终止了回应'), findsOneWidget);
        expect(find.text('已停止'), findsOneWidget);
        expect(find.text('非正常结束'), findsOneWidget);
      },
    );

    testWidgets(
      '舞台全链路：末楼 length 一键「续一轮」直调 nextTurn + 收到 provider.content_filter 原样提示中文',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _FinishReasonTestGateway(
          tailFinishReason: FinishReasonKind.length,
          throwContentFilterOnSend: true,
        );
        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        // 打开示例会话
        await tester.tap(
          find.byKey(const Key('vela_recent_session_sess_wugang_1')),
        );
        await tester.pumpAndSettle();

        // 滚到末楼，看到「达到输出上限」与「续一轮」
        final streamScroll = find
            .descendant(
              of: find.byKey(const Key('vela_stage_reading_stream')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_finish_continue_p_4')),
          260,
          scrollable: streamScroll,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_finish_reason_p_4')), findsOneWidget);

        await tester.tap(find.byKey(const Key('vela_finish_continue_p_4')));
        await tester.pumpAndSettle();
        expect(gw.nextTurnCalls, 1);

        // 发送消息触发 provider.content_filter 错误，原样提示清晰中文（不带多余前缀）
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '试探敏感线索',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pumpAndSettle();
        expect(find.text('服务商的内容策略拦截了本次回应，未返回正文。'), findsOneWidget);

        await tester.pump(const Duration(seconds: 4));
      },
    );
  });
}
