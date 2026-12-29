import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/app.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

void main() {
  group('Wave 4.5B · SceneWeave 3-Tab 生图工坊、5 家 TTS、MediaSettings 与舞台联动', () {
    testWidgets(
      '3-Tab 模型方案编辑器 + NAI 折叠高级参数 (Steps 23 / CFG 6 / Rescale 0 / Euler A / Karras) 读写往返 + 一键导入「二次元」画风 JSON',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        // 进入设置 -> 模型与媒体
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_image_studio_panel')), findsOneWidget);

        final settingsScroll = find.byType(Scrollable).first;

        // 1. 核对 3-Tab 标签存在且含 8 套提示词预设
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_atelier_tab_profiles')),
          200,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_atelier_tab_profiles')), findsOneWidget);
        expect(find.byKey(const Key('vela_atelier_tab_prompts')), findsOneWidget);
        expect(find.byKey(const Key('vela_atelier_tab_styles')), findsOneWidget);

        // 切至「提示词预设」确认 8 套内置写词预设
        await tester.tap(find.byKey(const Key('vela_atelier_tab_prompts')));
        await tester.pumpAndSettle();
        expect(find.text('NAI V5 Full 单图预设'), findsOneWidget);
        expect(find.text('OpenAI 一图多格预设'), findsOneWidget);

        // 2. 切至「画风预设」-> 一键导入「二次元」画风 JSON
        await tester.tap(find.byKey(const Key('vela_atelier_tab_styles')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_import_style_json_btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_import_style_json_modal')),
          findsOneWidget,
        );

        final animeJson = jsonEncode(<String, Object?>{
          'name': '二次元',
          'backendType': 'nai',
          'positivePrefix': 'masterpiece, best quality, anime coloring',
          'positiveSuffix': 'detailed eyes, luminous lighting',
          'negativePrompt': 'lowres, bad anatomy, watermark',
        });
        await tester.enterText(
          find.byKey(const Key('vela_import_style_json_input')),
          animeJson,
        );
        await tester.tap(find.byKey(const Key('vela_import_style_json_confirm')));
        await tester.pumpAndSettle();

        expect(find.text('二次元'), findsOneWidget);
        final styles = await gw.listImageStyles();
        final imported = styles.firstWhere((s) => s.name == '二次元');
        expect(imported.backendType, ImageBackendKind.nai);
        expect(imported.positivePrefix, contains('anime coloring'));
        expect(imported.negativePrompt, contains('bad anatomy'));

        // 3. 切回「模型方案」-> 打开 NAI V5 编辑页 -> 展开 NAI 折叠高级参数并校验读写往返
        await tester.tap(find.byKey(const Key('vela_atelier_tab_profiles')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_image_profile_card_nai-5')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_image_profile_editor')),
          findsOneWidget,
        );

        // 核对折叠摘要胶囊精确文本
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_nai_advanced_toggle')),
          220,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        expect(
          find.text('后端高级参数 · 23 步 · CFG 6 · Euler A · Karras · 多角色'),
          findsOneWidget,
        );

        // 展开高级参数，核对 23 / 6 / 0 / Euler A / Karras 并改写为 28 / 5.5 / 0.2 保存往返
        await tester.tap(find.byKey(const Key('vela_nai_advanced_toggle')));
        await tester.pumpAndSettle();
        expect(find.text('推荐 23 ~ 28'), findsOneWidget);
        expect(find.text('推荐 5 ~ 6'), findsOneWidget);
        expect(find.text('0 ~ 1'), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_nai_steps_field')))
              .controller!
              .text,
          '23',
        );
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_nai_cfg_field')))
              .controller!
              .text,
          '6',
        );
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_nai_rescale_field')))
              .controller!
              .text,
          '0',
        );

        await tester.enterText(
          find.byKey(const Key('vela_nai_steps_field')),
          '28',
        );
        await tester.enterText(
          find.byKey(const Key('vela_nai_cfg_field')),
          '5.5',
        );
        await tester.enterText(
          find.byKey(const Key('vela_nai_rescale_field')),
          '0.2',
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_img_prof_save_btn')),
          240,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_img_prof_save_btn')));
        await tester.pumpAndSettle();

        final updatedProf = (await gw.listImageProfiles()).firstWhere(
          (p) => p.id == 'nai-5',
        );
        expect(updatedProf.naiParams.steps, 28);
        expect(updatedProf.naiParams.scale, closeTo(5.5, 0.001));
        expect(updatedProf.naiParams.cfgRescale, closeTo(0.2, 0.001));
        expect(updatedProf.naiParams.sampler, NaiSamplerVm.kEulerAncestral);
        expect(updatedProf.naiParams.noiseSchedule, NaiNoiseScheduleVm.karras);
        expect(updatedProf.naiParams.useCharCaptions, isTrue);
      },
    );

    testWidgets(
      'Fish Audio / MiMo TTS 专属参数（9 预设音色快选 + narratorVoiceId）与 MediaSettings 保存生效',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        final settingsScroll = find.byType(Scrollable).first;

        // 1. 展开并修改 MediaSettings（前文 5 楼 / 1.25x 倍速 / 导演规则）
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_media_settings_toggle')),
          240,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_media_settings_toggle')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('vela_ms_context_msgs')),
          '5',
        );
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_ms_rate_1.25')),
          200,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_ms_rate_1.25')));
        await tester.enterText(
          find.byKey(const Key('vela_ms_director_rules')),
          '旁白沉稳克制，情绪转折留气口',
        );
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_media_settings_save_btn')),
          200,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_media_settings_save_btn')));
        await tester.pumpAndSettle();

        final savedMs = await gw.loadMediaSettings();
        expect(savedMs.contextPreviousMessages, 5);
        expect(savedMs.ttsPlaybackRate, closeTo(1.25, 0.001));
        expect(savedMs.ttsDirectorExtraRules, '旁白沉稳克制，情绪转折留气口');

        // 2. 编辑 MiMo TTS：使用 9 预设音色快选「冰糖」与旁白「苏打」并保存
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_tts_profile_card_tts_mimo')),
          240,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_tts_profile_card_tts_mimo')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_tts_mimo_params')), findsOneWidget);

        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_mimo_voice_冰糖')),
          200,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_mimo_voice_冰糖')));
        await tester.tap(find.text('填入旁白'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_mimo_voice_苏打')));
        await tester.enterText(
          find.byKey(const Key('vela_mimo_style_instruction')),
          '清冷略带水汽，尾音收轻',
        );
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_tts_save_btn')),
          220,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_tts_save_btn')));
        await tester.pumpAndSettle();

        final savedMimo = (await gw.listTtsProfiles()).firstWhere(
          (t) => t.id == 'tts_mimo',
        );
        expect(savedMimo.voiceId, '冰糖');
        expect(savedMimo.narratorVoiceId, '苏打');
        expect(savedMimo.mimoParams.styleInstruction, '清冷略带水汽，尾音收轻');
        expect(savedMimo.mimoParams.emotionTags, isTrue);

        // 3. 打开 Fish Audio 编辑页验证模型、延迟与情绪标签开关
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_tts_profile_card_tts_fish')),
          -200,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_tts_profile_card_tts_fish')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_tts_fish_params')), findsOneWidget);
        expect(
          find.byKey(const Key('vela_fish_model_dropdown')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_fish_emotion_tags_switch')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '舞台联动：灯箱「设为方案封面」、单图工坊真实模型方案下拉、朗读纯净 spokenText 与表现台词抽屉微调',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableVoice: true, enableIllustrations: true),
        );
        await tester.pumpWidget(
          VelaApp(gateway: gw, openLatestOnStart: true),
        );
        await tester.pumpAndSettle();

        // 1. 第 4 层启动朗读：播控条主字幕只显示纯净 spokenText（不含 [soft tone] / <whisper>），
        // 打开句尾表现台词抽屉可见并可保存微调 expressiveText
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_passage_dialogue_p_4')),
          220,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_action_speak_p_4')));
        await tester.pump();

        expect(find.byKey(const Key('vela_mini_audio_bar')), findsOneWidget);
        expect(find.textContaining('[soft tone]'), findsNothing);
        expect(
          find.byKey(const Key('vela_mini_audio_expressive_toggle')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('vela_mini_audio_expressive_toggle')),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          find.byKey(const Key('vela_mini_audio_expressive_drawer')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const Key('vela_mini_audio_expressive_field')),
              )
              .controller!
              .text,
          contains('[soft tone]'),
        );
        await tester.enterText(
          find.byKey(const Key('vela_mini_audio_expressive_field')),
          '(轻声) 进里屋说。[pause]',
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(
          find.byKey(const Key('vela_mini_audio_expressive_save')),
        );
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(find.byKey(const Key('vela_mini_audio_close')));
        await tester.pumpAndSettle();

        // 1B. 点击第 4 层「配图」验证划词确认胶囊展示真实模型方案快切下拉
        await tester.tap(find.byKey(const Key('vela_action_illustrate_p_4')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_ann_model_picker')), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_ann_model_picker')));
        await tester.pumpAndSettle();
        expect(find.text('NAI V5'), findsWidgets);
        expect(find.text('ComfyUI 本地工坊'), findsOneWidget);
        await tester.tap(find.text('ComfyUI 本地工坊'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();

        // 2. 滚回第 1 层打开灯箱 -> 点击「设为方案封面」-> 绑定给「ComfyUI 本地工坊」
        await tester.drag(
          find.byKey(const Key('vela_stage_reading_stream')),
          const Offset(0, 1400),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_inline_illus_image_illus_1')));
        await tester.pumpAndSettle();
        expect(find.byType(LightboxCurtainView), findsOneWidget);
        expect(
          find.byKey(const Key('vela_lightbox_set_profile_cover')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('vela_lightbox_set_profile_cover')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_image_profile_picker_modal')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('vela_prof_picker_comfy-local')));
        await tester.pumpAndSettle();

        final comfyAfter = (await gw.listImageProfiles()).firstWhere(
          (p) => p.id == 'comfy-local',
        );
        expect(comfyAfter.coverAssetId, 'shen_lantern_study');

        // 3. 从灯箱直进单图工坊 -> 验证真实「模型方案」快切下拉
        await tester.tap(find.byKey(const Key('vela_lightbox_workshop')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_workshop_profile_dropdown')),
          findsOneWidget,
        );
      },
    );

    testWidgets('390px 窄屏完整遍历 3-Tab 生图编辑页、NAI 折叠高级参数与 5 家 TTS 编辑页零溢出', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(VelaApp(gateway: DemoVelariaGateway()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Wave 7 移动端默认进入设置一级目录 -> 点选「模型与媒体」进入二级详情页
      await tester.tap(
        find.byKey(const Key('vela_settings_tab_modelsAndMedia')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final scroll = find
          .descendant(
            of: find.byKey(const Key('vela_settings_models_section')),
            matching: find.byType(Scrollable),
          )
          .first;

      // 打开 NAI V5 模型方案编辑页 + 展开高级参数 + 展开封面预览
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_image_profile_card_nai-5')),
        220,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_image_profile_card_nai-5')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_nai_advanced_toggle')),
        220,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_nai_advanced_toggle')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 切到 OpenAI 后端 + 自定义画幅
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_img_backend_openAi')),
        -220,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_img_backend_openAi')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 返回并完整遍历全部 5 家 TTS 编辑页（OpenAI / Fish Audio / MiMo / MiniMax / GPT-SoVITS）零溢出
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_image_profile_back')),
        -220,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_image_profile_back')));
      await tester.pumpAndSettle();
      // 上一步切换过后端触发未保存改动轻确认 -> 点击「放弃改动」返回列表
      await tester.tap(find.byKey(const Key('vela_confirm_ok')));
      await tester.pumpAndSettle();

      final ttsChecks = <(TtsProviderKindVm, String)>[
        (TtsProviderKindVm.openAi, 'vela_tts_openai_params'),
        (TtsProviderKindVm.fishAudio, 'vela_tts_fish_params'),
        (TtsProviderKindVm.miMo, 'vela_tts_mimo_params'),
        (TtsProviderKindVm.miniMax, 'vela_tts_minimax_params'),
        (TtsProviderKindVm.gptSovits, 'vela_tts_gptsovits_params'),
      ];

      for (final entry in ttsChecks) {
        final addTtsBtn = find.byKey(const Key('vela_tts_mobile_add_btn'));
        await tester.scrollUntilVisible(
          addTtsBtn,
          240,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(addTtsBtn);
        await tester.pumpAndSettle();

        final presetFinder = find.byKey(
          Key('vela_tts_preset_${entry.$1.name}'),
        );
        await tester.tap(presetFinder);
        await tester.pumpAndSettle();
        expect(find.byKey(Key(entry.$2)), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_tts_editor_back')),
          -240,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_tts_editor_back')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  });
}
