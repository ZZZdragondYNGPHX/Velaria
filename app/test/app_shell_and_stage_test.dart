import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/app.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/widgets/engines/engines.dart';

void main() {
  group('三域主应用与舞台沉浸交互全链路', () {
    testWidgets('开场页展示最近继续与角色画廊；纯文学卡零玩法区；自定义面板隐藏原生轨道且可发消息', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gateway = DemoVelariaGateway();
      await gateway.setSafeMode(false);
      addTearDown(gateway.dispose);
      await tester.pumpWidget(VelaApp(gateway: gateway));
      await tester.pumpAndSettle();

      // 空态开场页：最近继续 + 角色与剧本画廊
      expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);
      expect(find.byKey(const Key('vela_recent_session_sess_wugang_1')), findsOneWidget);
      expect(find.byKey(const Key('vela_landing_char_char_shen')), findsOneWidget);
      expect(find.byKey(const Key('vela_landing_char_char_bailu')), findsOneWidget);

      // 1. 进入纯文学卡「白露」→ 0 玩法轨道/微前端占位
      await tester.tap(find.byKey(const Key('vela_recent_session_sess_bailu_1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_stage_reading_stream')), findsOneWidget);
      expect(find.byKey(const Key('vela_stage_game_card_band')), findsNothing);

      // 返回开场页
      await tester.tap(find.byKey(const Key('vela_stage_back_landing')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);

      // 2. 进入「雾港书店 · 潮雾来信」→ 仅保留可展开微前端 + 确定性时钟胶囊
      await tester.tap(find.byKey(const Key('vela_recent_session_sess_wugang_1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_stage_clock_pill')), findsOneWidget);
      expect(find.text('第 3 日 · 暮色'), findsOneWidget);
      expect(find.byKey(const Key('vela_tracker_hud_strip')), findsNothing);
      expect(find.byKey(const Key('vela_stage_game_card_band')), findsNothing);

      // 展开 B 层沙箱互动卡（不含遗留演示按钮与开发色票，展示自然中文状态卡）
      await tester.tap(find.byKey(const Key('vela_micro_frontend_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_micro_frontend_preview')), findsOneWidget);
      expect(find.text('当前剧本包含自定义互动面板，已同步最新局内状态。'), findsOneWidget);
      expect(find.text('拨亮柜台马灯'), findsNothing);
      expect(find.text('翻看潮汐账簿'), findsNothing);
      expect(find.textContaining('--vela-bg'), findsNothing);

      // 收起互动卡并输入玩家消息发送
      await tester.tap(find.byKey(const Key('vela_micro_frontend_toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('vela_stage_input_field')),
        '我随她挑开布帘走进里屋拆信。',
      );
      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.pumpAndSettle();
      expect(
        find.text('我随她挑开布帘走进里屋拆信。', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('段落微标详情、原位划词配图、原位朗读迷你播控条与单图工坊茶金遮罩', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gateway = DemoVelariaGateway();
      addTearDown(gateway.dispose);
      await gateway.saveNarrativePolicy(
        const NarrativePolicyVm(
          enableVoice: true,
          enableIllustrations: true,
          enableSilentHistorian: true,
          enableDirector: true,
        ),
      );
      await tester.pumpWidget(
        VelaApp(gateway: gateway, openLatestOnStart: true),
      );
      await tester.pumpAndSettle();

      // 1. 滚到第 4 层段落并点击侧边 EvolutionMicroGlyph 查看掷骰与演化记录
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_evolution_glyph_p_4')),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_evolution_glyph_p_4')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_evolution_detail_sheet')), findsOneWidget);
      expect(find.textContaining('1d100 → 28'), findsOneWidget);
      expect(find.textContaining('玩法轨道：掌柜信任 +6（62 → 68）'), findsOneWidget);

      // 按 Esc 关闭演化抽屉
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_evolution_detail_sheet')), findsNothing);

      // 2. 轻触第 4 层唤出动作条 -> 点击「朗读」进入原位扫光 + 迷你播控条
      await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_action_speak_p_4')));
      await tester.pump();
      expect(find.byKey(const Key('vela_mini_audio_bar')), findsOneWidget);
      expect(find.byKey(const Key('vela_passage_karaoke_p_4')), findsOneWidget);

      // 关闭朗读
      await tester.tap(find.byKey(const Key('vela_mini_audio_close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_mini_audio_bar')), findsNothing);

      // 3. 点击「配图」进入划词配图模式 -> AI 挑句一键生成
      await tester.tap(find.byKey(const Key('vela_action_illustrate_p_4')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_annotation_confirm_bar')), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_ann_primary_cta')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_annotation_confirm_bar')), findsNothing);

      // 4. 滚回第 1 层插画卡 -> 悬停打开单图工坊 -> 在茶金遮罩画布涂抹切换为局部重绘并提交
      await tester.drag(
        find.byKey(const Key('vela_stage_reading_stream')),
        const Offset(0, 1400),
      );
      await tester.pumpAndSettle();

      final illusCard = find.byKey(const Key('vela_inline_illus_illus_1'));
      expect(illusCard, findsOneWidget);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(illusCard));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('vela_inline_illus_workshop_illus_1')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_image_workshop_sheet')), findsOneWidget);
      expect(find.byKey(const Key('vela_mask_mode_img2img')), findsOneWidget);

      // 在遮罩画布上涂抹一笔 -> 状态自动切为「已涂遮罩 · 局部重绘」
      final canvas = find.byKey(const Key('vela_image_mask_canvas'));
      final center = tester.getCenter(canvas);
      final pointer = await tester.startGesture(
        center - const Offset(24, 0),
        buttons: kPrimaryButton,
      );
      await pointer.moveTo(center + const Offset(24, 10));
      await pointer.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_mask_mode_inpaint')), findsOneWidget);

      // 提交局部重绘生成新候选
      await tester.tap(find.byKey(const Key('vela_workshop_submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_image_workshop_sheet')), findsNothing);
    });

    testWidgets('4-Tab 幕后抽屉（世界视角切换、离场推进、星图、召回透视触发涟漪、分支书签）与 Ctrl+K 快速直达', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gateway = DemoVelariaGateway();
      addTearDown(gateway.dispose);
      await gateway.saveNarrativePolicy(
        const NarrativePolicyVm(enableSilentHistorian: true),
      );
      await tester.pumpWidget(
        VelaApp(gateway: gateway, openLatestOnStart: true),
      );
      await tester.pumpAndSettle();

      // 宽屏展开右侧停靠幕后抽屉
      await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_backstage_drawer')), findsOneWidget);
      expect(find.byKey(const Key('vela_backstage_world_tab')), findsOneWidget);

      // 默认严格角色视角下，隐藏未获知的 cl_3
      expect(find.byKey(const Key('vela_claim_cl_3')), findsNothing);
      await tester.tap(find.text(VelaL10n.memory.actorFogOff));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_claim_cl_3')), findsOneWidget);

      // 推进离场局势
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_advance_thread_th_2')),
        200,
        scrollable: find.descendant(
          of: find.byKey(const Key('vela_backstage_world_tab')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_advance_thread_th_2')));
      await tester.pumpAndSettle();
      expect(find.text('已推进'), findsOneWidget);

      // Tab 3 召回透视 -> 点击候选跳至 Tab 2 记忆星图并触发涟漪
      await tester.tap(find.byKey(const Key('vela_backstage_tab_2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_backstage_xray_tab')), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_xray_cand_rc_1')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(const Key('vela_backstage_starmap_tab')), findsOneWidget);
      expect(find.byType(MemoryStarMap), findsOneWidget);
      expect(find.byType(MemoryTimeScrubber), findsOneWidget);

      // Tab 4 分支与插画 -> 保存书签并切换分支
      await tester.tap(find.byKey(const Key('vela_backstage_tab_3')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_backstage_branches_tab')), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_create_bookmark_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_branch_br_confront')));
      await tester.pumpAndSettle();
      expect(find.text('雨夜摊牌线'), findsWidgets);

      // 打开快速直达面板并跳转至资源库「图片与音频」
      await tester.tap(find.byKey(const Key('vela_rail_search_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_search_palette')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('vela_search_palette_input')),
        '图片与音频',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_palette_item_go_media')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_library_page')), findsOneWidget);
      expect(find.byKey(const Key('vela_media_grid')), findsOneWidget);
    });
  });
}
