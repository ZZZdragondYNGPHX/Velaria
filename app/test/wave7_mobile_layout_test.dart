import 'dart:async';

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/platform/stage_fullscreen.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

/// 可控异步网关：用于精确验证灵动岛在运行中、并发多任务、工具状态更新及完成轻闪收回的全生命周期。
class _ControllableIslandGateway extends DemoVelariaGateway {
  Completer<void>? sendGate;
  Completer<void>? illustrationGate;
  Completer<void>? backupGate;
  StageStreamCallback? activeStreamCallback;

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
    activeStreamCallback = onStream;
    if (sendGate != null) {
      await sendGate!.future;
    }
    activeStreamCallback = null;
    return super.sendMessage(sessionId, text, onStream: onStream);
  }

  @override
  Future<StageStateVm> generateIllustration(
    String sessionId, {
    required String passageId,
    required List<StoryAnnotationAnchor> anchors,
    required StoryGenerationIntent intent,
    required String modelId,
  }) async {
    if (illustrationGate != null) {
      await illustrationGate!.future;
    }
    return super.generateIllustration(
      sessionId,
      passageId: passageId,
      anchors: anchors,
      intent: intent,
      modelId: modelId,
    );
  }

  @override
  Future<String> createLocalBackup({
    required bool encrypted,
    String? passphrase,
    String? outputPath,
  }) async {
    if (backupGate != null) {
      await backupGate!.future;
    }
    return super.createLocalBackup(
      encrypted: encrypted,
      passphrase: passphrase,
      outputPath: outputPath,
    );
  }
}

void main() {
  group('Wave 7 · 移动端（390×844）原生 MD3 布局重构不变量验收', () {
    testWidgets(
      '1. 底栏居中对称 3 项（空闲无灰圆点），进舞台自动隐藏，返回开场页恢复',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 开场页：底栏居中对称 3-Tab，无任务脉冲灰圆点
        expect(find.byKey(const Key('vela_narrow_bottom_bar')), findsOneWidget);
        expect(find.byKey(const Key('vela_desktop_rail')), findsNothing);
        expect(find.byKey(const Key('vela_task_pulse')), findsNothing);

        final stageRect = tester.getRect(
          find.byKey(const Key('vela_nav_stage')),
        );
        final libRect = tester.getRect(
          find.byKey(const Key('vela_nav_library')),
        );
        final settingsRect = tester.getRect(
          find.byKey(const Key('vela_nav_settings')),
        );
        // 390 / 3 = 130px 等宽对称
        expect(stageRect.width, closeTo(130.0, 1.0));
        expect(libRect.width, closeTo(130.0, 1.0));
        expect(settingsRect.width, closeTo(130.0, 1.0));
        expect(stageRect.left, closeTo(0.0, 1.0));
        expect(settingsRect.right, closeTo(390.0, 1.0));

        // 点开「最近继续」进入具体舞台 -> 底栏自动隐藏
        await tester.tap(find.byKey(const Key('vela_recent_session_sess_wugang_1')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('vela_narrow_bottom_bar')), findsNothing);
        expect(find.byKey(const Key('vela_stage_back_btn')), findsOneWidget);

        // 点击返回按钮回到开场页 -> 底栏立即恢复
        await tester.tap(find.byKey(const Key('vela_stage_back_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);
        expect(find.byKey(const Key('vela_narrow_bottom_bar')), findsOneWidget);
      },
    );

    testWidgets(
      '2. 舞台阅读页 AI 回复通栏展开（>= 350px 无左沟），默认隐藏顶部 HUD，点击按钮弹出底抽屉查看完整玩法与互动卡',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        await gw.setSafeMode(false);
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 移动端默认不平铺顶部 _GameCardHeaderBand，彻底释放正文阅读空间
        expect(
          find.byKey(const Key('vela_stage_game_card_band')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_stage_mobile_hud_toggle')),
          findsOneWidget,
        );

        // 校验 AI 角色对话卡片通栏展开（宽度 >= 350px，彻底无 44px 左沟）
        final dialogueCardFinder = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'vela_passage_dialogue_card_',
              ),
        );
        expect(dialogueCardFinder, findsWidgets);
        final cardRect = tester.getRect(dialogueCardFinder.first);
        expect(cardRect.width, greaterThanOrEqualTo(350.0));
        expect(cardRect.left, lessThanOrEqualTo(16.0));

        // 点顶栏标题区（vela_stage_config_pill）可打开剧目快速配置抽屉
        await tester.tap(find.byKey(const Key('vela_stage_config_pill')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_stage_quick_config')), findsOneWidget);
        await tester.tapAt(const Offset(195, 40));
        await tester.pumpAndSettle();

        // 点玩法状态/互动卡按钮 -> 弹出底抽屉并一步直达默认展开完整互动卡
        await tester.tap(find.byKey(const Key('vela_stage_mobile_hud_toggle')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('vela_stage_game_card_band')),
          findsOneWidget,
        );
        expect(find.byType(TrackerHudStrip), findsNothing);
        expect(find.byType(MicroFrontendCardHost), findsOneWidget);
        expect(find.byKey(const Key('vela_micro_frontend_toggle')), findsNothing);
      },
    );

    testWidgets('Wave C2 Android 沉浸全屏、原版阅读与系统返回', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fullscreen = <bool>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(StageFullscreen.channel, (call) async {
        if (call.method == 'set') {
          fullscreen.add(call.arguments['enabled'] as bool);
        }
        return call.method == 'release' ? null : true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(StageFullscreen.channel, null),
      );
      final gateway = DemoVelariaGateway();
      await gateway.setSafeMode(false);
      addTearDown(gateway.dispose);
      await tester.pumpWidget(
        VelaApp(gateway: gateway, openLatestOnStart: true),
      );
      await tester.pumpAndSettle();
      final enter = find.byKey(const Key('vela_stage_enter_immersive'));
      await tester.tap(enter);
      await tester.pumpAndSettle();
      expect(fullscreen, [true]);
      expect(find.byKey(const Key('vela_stage_reading_stream')), findsNothing);
      expect(
        find.byKey(const Key('vela_immersive_exit')).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('vela_immersive_classic')));
      await tester.pumpAndSettle();
      expect(fullscreen, [true, false]);
      await tester.tap(enter);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);
      expect(fullscreen, [true, false, true, false]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets(
      '3. 开场页「最近继续」通栏（>= 340px）、「角色与剧本」呈 2 列等宽书封网格',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 顶栏自带全局搜索入口
        expect(find.byKey(const Key('vela_rail_search_btn')), findsOneWidget);

        // 「最近继续」通栏宽度 >= 340px
        final recentRect = tester.getRect(
          find.byKey(const Key('vela_recent_session_sess_wugang_1')),
        );
        expect(recentRect.width, greaterThanOrEqualTo(340.0));

        // 「角色与剧本」2 列等宽网格：前两张卡片 top 相同、水平并排且等宽
        final firstCharRect = tester.getRect(
          find.byKey(const Key('vela_landing_char_char_shen')),
        );
        final secondCharRect = tester.getRect(
          find.byKey(const Key('vela_landing_char_char_lu')),
        );
        expect(firstCharRect.top, closeTo(secondCharRect.top, 1.0));
        expect(secondCharRect.left, greaterThan(firstCharRect.right));
        expect(firstCharRect.width, closeTo(secondCharRect.width, 1.0));
      },
    );

    testWidgets(
      '4. 资源库窄屏 2 层顶栏零溢出，支持 4 分区切换、原地展开搜索与批量整理',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('vela_library_page')), findsOneWidget);

        // 默认不展开搜索框，点击搜索图标后原地展开
        expect(find.byKey(const Key('vela_lib_search_field')), findsNothing);
        await tester.tap(
          find.byKey(const Key('vela_lib_mobile_search_toggle')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_lib_search_field')), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('vela_lib_search_field')),
          '白露',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_lib_char_card_char_bailu')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_lib_char_card_char_shen')),
          findsNothing,
        );

        // 再次点击收起搜索并清空筛选
        await tester.tap(
          find.byKey(const Key('vela_lib_mobile_search_toggle')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_lib_search_field')), findsNothing);
        expect(
          find.byKey(const Key('vela_lib_char_card_char_shen')),
          findsOneWidget,
        );

        // 切换批量整理
        await tester.tap(find.byKey(const Key('vela_lib_batch_toggle')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_lib_batch_count')), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_lib_batch_toggle')));
        await tester.pumpAndSettle();

        // 依次切换全部 4 分区无溢出
        for (final label in <String>[
          VelaL10n.library.worlds,
          VelaL10n.library.stylesAndSkills,
          VelaL10n.library.media,
          VelaL10n.library.characters,
        ]) {
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      '5. 设置页窄屏一级目录 → 二级详情页 → 添加模型厂商预设底抽屉 → 返回一级目录零溢出',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        // 切至设置 -> 默认停在一级目录页
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('vela_settings_mobile_directory')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_settings_models_section')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_settings_dev_diagnostics_tile')),
          findsOneWidget,
        );

        // 点击「模型与媒体」进入二级详情页
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_modelsAndMedia')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('vela_settings_models_section')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_settings_mobile_back')),
          findsOneWidget,
        );

        // 窄屏收拢 6 按钮墙为一枚「+ 添加模型」，点击弹出 2 列厂商预设底抽屉
        expect(find.byKey(const Key('vela_llm_preset_openai')), findsNothing);
        await tester.tap(find.byKey(const Key('vela_llm_mobile_add_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('vela_llm_preset_openai')), findsOneWidget);
        expect(find.byKey(const Key('vela_llm_preset_gemini')), findsOneWidget);

        // 关闭底抽屉并点左上返回回到一级目录
        await tester.tapAt(const Offset(195, 40));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_settings_mobile_back')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('vela_settings_mobile_directory')),
          findsOneWidget,
        );

        // 进入「备份与存储」二级页后再点底栏「设置」Tab，温和返回一级目录
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_backupAndStorage')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_backup_section')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_mobile_directory')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '6. [Wave 7.5] 后台标签页 PopScope 不误拦截系统返回键（仅当前激活域响应返回）',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        // 1. 设置进入二级页「叙事与视角」-> 切去资源库
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_memoryAndNarrative')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_memory_section')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_library_page')), findsOneWidget);

        // 2. 在资源库触发系统返回 -> 隐藏在 IndexedStack 后的设置页不得误退回一级目录
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_memory_section')),
          findsOneWidget,
        );

        // 3. 在设置页激活态触发系统返回 -> 仅设置页退出详情回到一级目录
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_mobile_directory')),
          findsOneWidget,
        );

        // 4. 切回舞台进入活跃剧目 -> 经 Ctrl+K 跳去设置 -> 进二级页 -> 系统返回仅退设置不退舞台
        await tester.tap(find.byKey(const Key('vela_nav_stage')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_recent_session_sess_wugang_1')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_stage_reading_stream')), findsOneWidget);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_search_palette_input')),
          '备份与存储',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('备份与存储').last);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_backup_section')),
          findsOneWidget,
        );

        // 在设置二级页按系统返回：退回设置一级目录，且舞台仍保留活跃会话
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_mobile_directory')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('vela_nav_stage')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_stage_reading_stream')),
          findsOneWidget,
        );

        // 舞台激活态按系统返回 -> 退出至舞台开场页
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '7. [Wave 7.5] 切至设置域再切回舞台，IndexedStack 零销毁、舞台未发送草稿完整保留',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        const draft = '未发送的舞台草稿：海雾中的铜铃轻响';
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          draft,
        );
        await tester.pumpAndSettle();

        // 切至设置域（切换至工坊材质）再切回舞台
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_settings_page')), findsOneWidget);

        await tester.tap(find.byKey(const Key('vela_nav_stage')));
        await tester.pumpAndSettle();

        final field = tester.widget<TextField>(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(field.controller!.text, draft);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '8. [Wave 7.5] 760px 桌面窄窗口下壳层与页面同源判定，绝不出现重复搜索入口或移动 AppBar',
      (tester) async {
        tester.view.physicalSize = const Size(760, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 760 >= 720：桌面侧栏生效，展开至 208px（内容区仅 552px < 720）
        expect(find.byKey(const Key('vela_desktop_rail')), findsOneWidget);
        expect(find.byKey(const Key('vela_narrow_bottom_bar')), findsNothing);
        await tester.tap(find.byKey(const Key('vela_rail_toggle')));
        await tester.pumpAndSettle();

        // 舞台开场页：仅桌面侧栏一枚搜索按钮
        expect(find.byKey(const Key('vela_rail_search_btn')), findsOneWidget);

        // 切资源库：仍仅一枚搜索按钮，不出现移动端折叠搜索按钮
        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_rail_search_btn')), findsOneWidget);
        expect(
          find.byKey(const Key('vela_lib_mobile_search_toggle')),
          findsNothing,
        );

        // 切设置：不回落为移动端目录页，仅桌面侧栏一枚搜索按钮，直接展示配置区
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_rail_search_btn')), findsOneWidget);
        expect(
          find.byKey(const Key('vela_settings_mobile_directory')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_settings_models_section')),
          findsOneWidget,
        );

        // 切舞台进剧目：使用桌面返回按钮，不误走移动端 AppBar
        await tester.tap(find.byKey(const Key('vela_nav_stage')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_recent_session_sess_wugang_1')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_stage_back_landing')), findsOneWidget);
        expect(find.byKey(const Key('vela_stage_back_btn')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '9. [Wave 7.5] 移动端活跃舞台隐藏底栏时，状态提示浮层置顶避让底部输入舱',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableSilentHistorian: true),
        );
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 打开幕后抽屉并推进离场局势触发 StatusToast
        await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
        await tester.pumpAndSettle();
        final advanceBtn = find.byKey(const Key('vela_advance_thread_th_2'));
        await tester.scrollUntilVisible(
          advanceBtn,
          200,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('vela_backstage_world_tab')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await tester.tap(advanceBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        // 关闭幕后抽屉，验证 Toast 位于顶部安全区域下方且完全不遮挡底部输入舱
        await tester.tapAt(const Offset(195, 40));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));

        final toastFinder = find.byKey(const Key('vela_status_toast'));
        expect(toastFinder, findsOneWidget);
        final toastRect = tester.getRect(toastFinder);
        final inputRect = tester.getRect(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(toastRect.top, lessThan(160.0));
        expect(toastRect.bottom, lessThan(inputRect.top));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '10. [Wave 7.5] 资源库自定义分组下新建风格或技艺继承该分组，且搜索词不匹配时自动清空确保立即可见',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(VelaL10n.library.stylesAndSkills));
        await tester.pumpAndSettle();

        // 1. 选中自定义分组「悬疑」并输入不匹配搜索词 -> 点击新建风格
        await tester.tap(find.byKey(const Key('vela_lib_group_悬疑')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_lib_mobile_search_toggle')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_lib_search_field')),
          '绝对不匹配的搜索词',
        );
        await tester.pumpAndSettle();
        expect(find.text('新叙事风格'), findsNothing);

        await tester.tap(find.byKey(const Key('vela_lib_new_style_or_skill')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('空白新建'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_style_save_btn')));
        await tester.pumpAndSettle();
        expect(find.text('新叙事风格'), findsOneWidget);
        final styles = await gw.listStyles();
        expect(
          styles.any((s) => s.name == '新叙事风格' && s.group == '悬疑'),
          isTrue,
        );

        // 2. 切至「Agent 技艺」并选「纯文学」分组 -> 新建技艺直接继承「纯文学」且立即可见
        await tester.tap(find.text(VelaL10n.library.skills));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_lib_group_纯文学')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_lib_new_style_or_skill')));
        await tester.pumpAndSettle();
        expect(find.text('新 Agent 技艺'), findsOneWidget);
        final skills = await gw.listSkills();
        expect(
          skills.any((k) => k.name == '新 Agent 技艺' && k.group == '纯文学'),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '11. [Wave 7.5] 390×844 全页遍历零 ListTile 断言，覆盖设置各子页、诊断抽屉、2 列画廊与舞台精雕项',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableSilentHistorian: true, enableDirector: true),
        );
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        // A. 资源库 → 图片与音频：消除双重「全部」，2 列画廊网格
        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(VelaL10n.library.media));
        await tester.pumpAndSettle();
        expect(find.text('全部类型'), findsOneWidget);
        final mediaCards = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('vela_media_card_'),
        );
        expect(mediaCards, findsAtLeastNWidgets(2));
        final m1Rect = tester.getRect(mediaCards.at(0));
        final m2Rect = tester.getRect(mediaCards.at(1));
        expect(m1Rect.top, closeTo(m2Rect.top, 1.0));
        expect(m2Rect.left, greaterThan(m1Rect.right));

        // B. 设置全 5 个子页 + 开发者诊断抽屉（零 ListTile / DecoratedBox 断言）
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();

        // 1. 模型与媒体：双行行为折叠条 + 单层生图卡片
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_modelsAndMedia')),
        );
        await tester.pumpAndSettle();
        expect(find.text('生图与语音行为设置'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_settings_mobile_back')));
        await tester.pumpAndSettle();

        // 2. 叙事与视角（严格视角与模块入口）
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_memoryAndNarrative')),
        );
        await tester.pumpAndSettle();
        expect(find.text('严格角色视角（防全知）'), findsOneWidget);
        expect(find.text('官方扩展模块已收纳至「扩展与模块」'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_policy_epistemic')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_settings_mobile_back')));
        await tester.pumpAndSettle();

        // 3. 外观与阅读（含 SwitchListTile.adaptive）
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_appearanceAndReading')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_reduce_motion_switch')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_settings_mobile_back')));
        await tester.pumpAndSettle();

        // 4. 备份与存储：全宽按钮对齐 + 空间占比条高度 10px 真实渲染
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_backupAndStorage')),
        );
        await tester.pumpAndSettle();
        final stdBackupRect = tester.getRect(
          find.byKey(const Key('vela_backup_standard_btn')),
        );
        final encBackupRect = tester.getRect(
          find.byKey(const Key('vela_backup_encrypted_btn')),
        );
        expect(stdBackupRect.width, greaterThanOrEqualTo(320.0));
        expect(encBackupRect.width, greaterThanOrEqualTo(320.0));
        await tester.tap(find.byKey(const Key('vela_settings_mobile_back')));
        await tester.pumpAndSettle();

        // 5. 开发者诊断抽屉：移动端隐藏快捷键文案
        await tester.tap(
          find.byKey(const Key('vela_settings_dev_diagnostics_tile')),
        );
        await tester.pumpAndSettle();
        expect(find.text('纯内存脱敏诊断环'), findsOneWidget);
        expect(find.textContaining('Ctrl+Shift+D'), findsNothing);
        await tester.tapAt(const Offset(195, 40));
        await tester.pumpAndSettle();

        // C. 舞台活跃页：快速配置抽屉卡片化开关 + 玩法 HUD 2 列网格无重复标题 + 星图去重复徽标
        await tester.tap(find.byKey(const Key('vela_nav_stage')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_recent_session_sess_wugang_1')),
        );
        await tester.pumpAndSettle();

        // 快速配置抽屉
        await tester.tap(find.byKey(const Key('vela_stage_config_pill')));
        await tester.pumpAndSettle();
        expect(find.text('正文前预装技艺、代跑检定并输出正向台本'), findsOneWidget);
        await tester.tapAt(const Offset(195, 40));
        await tester.pumpAndSettle();

        // HUD 底抽屉：2 列等宽轨道网格 + 安全模式占位（或互动面板）零溢出
        await tester.tap(find.byKey(const Key('vela_stage_mobile_hud_toggle')));
        await tester.pumpAndSettle();
        expect(find.text('互动界面已暂停'), findsOneWidget);
        final t1Rect = tester.getRect(
          find.byKey(const Key('vela_tracker_card_tr_trust')),
        );
        final t2Rect = tester.getRect(
          find.byKey(const Key('vela_tracker_card_tr_alert')),
        );
        expect(t1Rect.top, closeTo(t2Rect.top, 1.0));
        expect(t2Rect.left, greaterThan(t1Rect.right));
        await tester.tapAt(const Offset(195, 40));
        await tester.pumpAndSettle();

        // 幕后抽屉 → 记忆星图：仅保留画布内 1 枚视角徽标
        await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_backstage_tab_1')));
        await tester.pumpAndSettle();
        expect(find.text(VelaL10n.memory.actorFogOn), findsOneWidget);

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '12. [Wave 7.6] 灵动岛空闲零占位；并发多任务显示 +N；展开跳转开发者诊断；任务结束后翠绿轻闪并自动收回零 Ticker 残留',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _ControllableIslandGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 1. 空闲态零占位
        expect(find.byKey(const Key('vela_dynamic_island_pill')), findsNothing);
        expect(
          find.byKey(const Key('vela_dynamic_island_expanded')),
          findsNothing,
        );

        // 2. 启动生文 + 挂起本地备份形成多并发活跃任务
        gw.sendGate = Completer<void>();
        gw.backupGate = Completer<void>();

        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '推开灯塔铁门看看海雾。',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        // 灵动岛浮现于顶部居中
        final pillFinder = find.byKey(const Key('vela_dynamic_island_pill'));
        expect(pillFinder, findsOneWidget);
        expect(
          find.descendant(of: pillFinder, matching: find.text('正在演绎…')),
          findsOneWidget,
        );
        final pillRect = tester.getRect(pillFinder);
        expect(pillRect.center.dx, closeTo(195.0, 4.0));
        // 收起胶囊悬停于 56px 顶栏下方，绝不压盖顶栏标题
        expect(pillRect.top, inInclusiveRange(56.0, 80.0));

        // 推送工具调用状态 -> 胶囊即时切换为工具文案
        gw.activeStreamCallback?.call(toolStatus: '正在查记忆…');
        await tester.pump(const Duration(milliseconds: 80));
        expect(
          find.descendant(of: pillFinder, matching: find.text('正在查记忆…')),
          findsOneWidget,
        );

        // 同时触发第 2 项任务（经 Ctrl+K 跳至备份与存储点击本地备份）
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        await tester.enterText(
          find.byKey(const Key('vela_search_palette_input')),
          '备份与存储',
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.text('备份与存储').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));

        await tester.tap(find.byKey(const Key('vela_backup_standard_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        // 多活跃任务右侧出现紧凑等宽角标 +1
        expect(
          find.byKey(const Key('vela_dynamic_island_more_badge')),
          findsOneWidget,
        );
        expect(find.text('+1'), findsOneWidget);

        // 3. 轻点胶囊平滑展开黑曜石详情卡
        await tester.tap(pillFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(
          find.byKey(const Key('vela_dynamic_island_expanded')),
          findsOneWidget,
        );
        final scrim = tester.widget<GestureDetector>(
          find.byKey(const Key('vela_dynamic_island_scrim')),
        );
        expect(scrim.behavior, HitTestBehavior.opaque);
        expect(find.text('实时运行动态'), findsOneWidget);
        expect(find.byKey(const Key('vela_dynamic_island_stop_gen')), findsOneWidget);
        expect(
          find.byKey(const Key('vela_dynamic_island_open_logs')),
          findsOneWidget,
        );

        // 4. 点击「查看完整运行日志」收起胶囊并打开全黑曜石「开发者诊断」抽屉
        await tester.tap(
          find.byKey(const Key('vela_dynamic_island_open_logs')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(
          find.byKey(const Key('vela_dynamic_island_expanded')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('vela_dev_diagnostics_sheet')),
          findsOneWidget,
        );

        // 关闭诊断抽屉
        await tester.tapAt(const Offset(195, 40));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(
          find.byKey(const Key('vela_dev_diagnostics_sheet')),
          findsNothing,
        );

        // 5. 依次放行两项任务 -> 全部完成后胶囊温和切换为翠绿完成轻闪态「备份已完成」
        gw.sendGate!.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        gw.backupGate!.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(pillFinder, findsOneWidget);
        expect(
          find.descendant(of: pillFinder, matching: find.text('备份已完成')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: pillFinder,
            matching: find.byIcon(Icons.check_circle_rounded),
          ),
          findsOneWidget,
        );

        // 约 1.8 秒后自动收回，零残留、零 Ticker 断言
        await tester.pump(const Duration(milliseconds: 1900));
        await tester.pumpAndSettle();
        expect(pillFinder, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '13. [Wave 7.6] 桌面宽屏（1280×860）不渲染灵动岛、不遮挡顶部工具栏且保留左侧栏底角任务脉冲',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _ControllableIslandGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        gw.sendGate = Completer<void>();
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '记录灯塔日志。',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        // 桌面端绝不悬浮灵动岛，左侧栏与底角任务脉冲完整保留
        expect(find.byKey(const Key('vela_dynamic_island_pill')), findsNothing);
        expect(find.byKey(const Key('vela_desktop_rail')), findsOneWidget);
        expect(find.byKey(const Key('vela_task_pulse')), findsOneWidget);

        // 放行任务并平稳结束
        gw.sendGate!.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '14. [Wave 7.6] 外观与阅读「隐藏顶部状态栏」开关文案正确且持久化生效',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_appearanceAndReading')),
        );
        await tester.pumpAndSettle();

        final toggleFinder = find.byKey(
          const Key('vela_appearance_hide_status_bar'),
        );
        await tester.scrollUntilVisible(
          toggleFinder,
          200,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('vela_settings_appearance_section')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();

        expect(toggleFinder, findsOneWidget);
        expect(find.text('隐藏顶部状态栏'), findsOneWidget);
        expect(
          find.text('全屏沉浸阅读，灵动岛悬浮显示运行动态'),
          findsOneWidget,
        );
        expect((await gw.loadAppearance()).hideStatusBar, isFalse);

        // 切换开启 -> 网关持久化保存
        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();
        expect((await gw.loadAppearance()).hideStatusBar, isTrue);

        // 重新挂载 VelaApp 验证重启后状态持久化恢复
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_appearanceAndReading')),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          toggleFinder,
          200,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('vela_settings_appearance_section')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();

        final tile = tester.widget<SwitchListTile>(toggleFinder);
        expect(tile.value, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '15. [Wave 7.6] 深层子表单精修：无衬线默认输入字体、角色编辑抽屉 390×844 分组宽 >= 120px、WebDAV 口令框位于上传按钮上方',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        // 1. 校验全局 textTheme.bodyLarge 已切换为清爽 14.5px 无衬线
        final bodyLarge = Theme.of(
          tester.element(find.byKey(const Key('vela_stage_landing'))),
        ).textTheme.bodyLarge;
        expect(bodyLarge?.fontFamily, VelaTypography.sansFamily);
        expect(bodyLarge?.fontSize, closeTo(14.5, 0.1));

        // 2. 角色编辑抽屉：390×844 下零溢出，分组框宽度 >= 120px，无工程黑话副标题
        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_lib_char_card_char_shen')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(find.text('外观与图集'), findsOneWidget);
        expect(find.text('配音声线'), findsOneWidget);
        expect(find.text('单一 Markdown 正文，告别零碎酒馆表单'), findsNothing);

        final nameRect = tester.getRect(
          find.byKey(const Key('vela_char_name_field')),
        );
        final groupRect = tester.getRect(
          find.byKey(const Key('vela_char_group_field')),
        );
        final subtitleRect = tester.getRect(
          find.byKey(const Key('vela_char_subtitle_field')),
        );
        expect(nameRect.top, closeTo(groupRect.top, 1.0));
        expect(groupRect.width, greaterThanOrEqualTo(120.0));
        expect(subtitleRect.top, greaterThan(nameRect.bottom));
        expect(subtitleRect.width, greaterThan(groupRect.width * 1.5));

        // 关闭角色编辑抽屉
        await tester.tapAt(const Offset(195, 30));
        await tester.pumpAndSettle();

        // 3. WebDAV 展开表单：口令输入框位于上传加密快照按钮上方
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_backupAndStorage')),
        );
        await tester.pumpAndSettle();

        final backupScrollable = find
            .descendant(
              of: find.byKey(const Key('vela_settings_backup_section')),
              matching: find.byType(Scrollable),
            )
            .first;
        final webDavToggle = find.byKey(const Key('vela_webdav_toggle'));
        await tester.scrollUntilVisible(
          webDavToggle,
          200,
          scrollable: backupScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(webDavToggle);
        await tester.pumpAndSettle();

        final uploadBtn = find.byKey(const Key('vela_webdav_upload_btn'));
        await tester.scrollUntilVisible(
          uploadBtn,
          200,
          scrollable: backupScrollable,
        );
        await tester.pumpAndSettle();

        final passphraseFinder = find.byKey(
          const Key('vela_webdav_passphrase_field'),
        );
        expect(passphraseFinder, findsOneWidget);
        expect(uploadBtn, findsOneWidget);

        final passphraseRect = tester.getRect(passphraseFinder);
        final uploadRect = tester.getRect(uploadBtn);
        expect(passphraseRect.bottom, lessThanOrEqualTo(uploadRect.top));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '16. [Wave 7.6 收口] 手动停止生成静默收回不报完成；正常生成完成触发「演绎已完成」轻闪；桌面 1280px 外观页隐藏状态栏开关',
      (tester) async {
        // A. 390×844 窄屏：验证手动停止生成静默收回 vs 正常生成完成轻闪
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _ControllableIslandGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        final pillFinder = find.byKey(const Key('vela_dynamic_island_pill'));

        // 1. 发起生成 -> 展开灵动岛（校验遮罩 opaque）-> 点击停止生成 -> 静默收回，绝不出现「演绎已完成」
        gw.sendGate = Completer<void>();
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '先试探一下灯塔回音。',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(pillFinder, findsOneWidget);

        await tester.tap(pillFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        final scrim = tester.widget<GestureDetector>(
          find.byKey(const Key('vela_dynamic_island_scrim')),
        );
        expect(scrim.behavior, HitTestBehavior.opaque);

        await tester.tap(
          find.byKey(const Key('vela_dynamic_island_stop_gen')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(find.text('演绎已完成'), findsNothing);
        expect(pillFinder, findsNothing);

        // 释放已被取消的旧请求，确保迟到返回不会误触轻闪
        gw.sendGate!.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('演绎已完成'), findsNothing);
        expect(pillFinder, findsNothing);

        // 2. 再次发起正常生成并放行 -> 灵动岛切换为翠绿轻闪「演绎已完成」并自动收回
        gw.sendGate = Completer<void>();
        await tester.enterText(
          find.byKey(const Key('vela_stage_input_field')),
          '推门步入雾港灯塔。',
        );
        await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(pillFinder, findsOneWidget);

        gw.sendGate!.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(pillFinder, findsOneWidget);
        expect(
          find.descendant(of: pillFinder, matching: find.text('演绎已完成')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: pillFinder,
            matching: find.byIcon(Icons.check_circle_rounded),
          ),
          findsOneWidget,
        );

        await tester.pump(const Duration(milliseconds: 1900));
        await tester.pumpAndSettle();
        expect(pillFinder, findsNothing);

        // B. 1280×860 桌面宽屏（Linux 桌面平台）：外观与阅读页不呈现移动端「隐藏顶部状态栏」开关
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        tester.view.physicalSize = const Size(1280, 860);
        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_appearanceAndReading')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_reduce_motion_switch')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_appearance_hide_status_bar')),
          findsNothing,
        );
        debugDefaultTargetPlatformOverride = null;
        expect(tester.takeException(), isNull);
      },
    );
  });
}
