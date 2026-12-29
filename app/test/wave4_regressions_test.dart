import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'design/test_helpers.dart';

/// 可控延迟/失败包装网关：专门用于验证跨会话隔离、取消重发与异常恢复。
class _ControllableGateway extends DemoVelariaGateway {
  Completer<void>? nextSendGate;
  bool failNextSend = false;
  String? lastBackupPassphrase;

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
    final gate = nextSendGate;
    nextSendGate = null;
    if (gate != null) {
      await gate.future;
    }
    if (failNextSend) {
      failNextSend = false;
      throw StateError('模拟网络超时');
    }
    return super.sendMessage(sessionId, text, onStream: onStream);
  }

  @override
  Future<String> createLocalBackup({
    required bool encrypted,
    String? passphrase,
    String? outputPath,
  }) async {
    lastBackupPassphrase = passphrase;
    return super.createLocalBackup(
      encrypted: encrypted,
      passphrase: passphrase,
      outputPath: outputPath,
    );
  }
}

void main() {
  group('Wave 4 · 5 条重点回归与高风险不变量验收', () {
    testWidgets('回归 1：分叉、续写再切回主线 100% 完整恢复原世界线与书签；删除全部世界后可无世界开局', (
      tester,
    ) async {
      final gw = DemoVelariaGateway();
      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      final lib = LibraryController(gateway: gw, shell: shell);
      try {
        await lib.loadAll();
        await stage.loadSessions(openLatest: true);

        final initialMain = stage.activeStage!;
        expect(initialMain.session.activeBranchName, 'main');
        expect(initialMain.passages.length, 4);
        final mainPassageIds = initialMain.passages.map((p) => p.id).toList();
        final mainTrust = initialMain.trackers
            .firstWhere((t) => t.defId == 'tr_trust')
            .numericValue;
        final mainBranchId = initialMain.branches
            .firstWhere((b) => b.name == 'main')
            .id;

        // 1. 存书签 -> 从第 2 层分叉 -> 在新分支续写消息 -> 轨道与正文独立变化
        await stage.createBookmark('主线第4层快照');
        final bookmarkId = stage.activeStage!.branches
            .firstWhere((b) => b.isBookmark && b.name == '主线第4层快照')
            .id;

        await stage.branchFromPassage('p_2', '试探分支');
        expect(stage.activeStage!.session.activeBranchName, '试探分支');
        expect(stage.activeStage!.passages.length, 2);

        await stage.sendMessage('我直接在柜台前质问她火漆印的事。');
        expect(stage.activeStage!.passages.length, 4);
        expect(
          stage.activeStage!.passages.map((p) => p.id).toList(),
          isNot(equals(mainPassageIds)),
        );

        // 2. 切回 main -> 必须 100% 恢复原 4 层正文、信任值与事实
        await stage.switchBranch(mainBranchId);
        final restoredMain = stage.activeStage!;
        expect(restoredMain.session.activeBranchName, 'main');
        expect(
          restoredMain.passages.map((p) => p.id).toList(),
          mainPassageIds,
        );
        expect(
          restoredMain.trackers
              .firstWhere((t) => t.defId == 'tr_trust')
              .numericValue,
          mainTrust,
        );

        // 3. 读档书签 -> 完整恢复第 4 层书签快照，且不破坏 main
        await stage.switchBranch(bookmarkId);
        expect(
          stage.activeStage!.passages.map((p) => p.id).toList(),
          mainPassageIds,
        );

        // 4. 删除全部世界后直接开局 -> 绝不抛 StateError，安全无世界（自由舞台）开局
        final allWorldIds = lib.worlds.map((w) => w.id).toList();
        await gw.deleteWorlds(allWorldIds);
        await lib.loadAll();
        expect(lib.worlds, isEmpty);

        await stage.startNewSession(characterId: 'char_shen');
        expect(stage.activeStage, isNotNull);
        expect(stage.activeStage!.session.worldId, isNull);
        expect(stage.activeStage!.session.worldName, '自由舞台');
      } finally {
        stage.dispose();
        lib.dispose();
        shell.dispose();
        await gw.dispose();
      }
    });

    testWidgets('回归 2：批量移组 + 同期编辑无关角色与已移角色 + 撤销仅恢复旧 group；筛选变更清隐藏多选', (
      tester,
    ) async {
      final gw = DemoVelariaGateway();
      final shell = AppShellController(gateway: gw);
      final lib = LibraryController(gateway: gw, shell: shell);
      try {
        await lib.loadAll();

        lib.setSection(LibrarySection.characters);
        // 勾选白露（纯文学）批量移至「雾港」
        lib.toggleBatchMode();
        lib.toggleSelectItem('char_bailu');
        await lib.batchMoveToGroup('雾港');
        expect(
          lib.characters.firstWhere((c) => c.id == 'char_bailu').group,
          '雾港',
        );
        expect(shell.activeUndo, isNotNull);

        // 撤销前：修改无关角色沈清梧的名字，并修改白露的副标题与清空微前端
        final shen = lib.characters.firstWhere((c) => c.id == 'char_shen');
        await lib.saveCharacter(
          shen.copyWith(name: '沈清梧·已修订', clearUiBundleHtml: true),
        );
        final bailuMoved =
            lib.characters.firstWhere((c) => c.id == 'char_bailu');
        await lib.saveCharacter(bailuMoved.copyWith(subtitle: '老街灯匠·修订版'));

        // 触发撤销（仅恢复白露的 group，绝不覆盖沈清梧的修订与白露的副标题）
        shell.triggerUndo();
        await tester.pumpAndSettle();

        final shenAfter =
            lib.characters.firstWhere((c) => c.id == 'char_shen');
        final bailuAfter =
            lib.characters.firstWhere((c) => c.id == 'char_bailu');
        expect(shenAfter.name, '沈清梧·已修订');
        expect(shenAfter.uiBundleHtml, isNull);
        expect(bailuAfter.group, '纯文学');
        expect(bailuAfter.subtitle, '老街灯匠·修订版');

        // 筛选条件变化自动清除隐藏多选，防止误删不可见项
        lib.toggleBatchMode();
        lib.toggleSelectItem('char_bailu');
        lib.toggleSelectItem('char_shen');
        expect(
          lib.selectedIds,
          containsAll(<String>['char_bailu', 'char_shen']),
        );
        lib.setGroup('雾港');
        expect(lib.selectedIds, contains('char_shen'));
        expect(lib.selectedIds, isNot(contains('char_bailu')));
      } finally {
        lib.dispose();
        shell.dispose();
        await gw.dispose();
      }
    });

    testWidgets('回归 3：390px 窄屏纯触控直达单图工坊 + 软键盘避让 + 遮罩涂抹擦空导出 + 灯箱角色选择与 NSFW 护栏', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = DemoVelariaGateway();
      await gw.saveNarrativePolicy(
        const NarrativePolicyVm(enableIllustrations: true),
      );
      // 添加一个超长模型名测试 390px 顶栏零溢出
      await gw.saveProvider(
        const ProviderVm(
          id: 'llm_deepseek',
          kind: ProviderKind.llm,
          name: 'DeepSeek-V3-Ultra-Long-Model-Display-Name-2026',
          presetKey: 'deepseek',
          endpoint: 'https://api.deepseek.com/v1',
          modelId: 'deepseek-chat',
          isDefault: true,
        ),
      );

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 滚回第 1 层插画卡（纯触控，无鼠标悬停！）
      await tester.drag(
        find.byKey(const Key('vela_stage_reading_stream')),
        const Offset(0, 1400),
      );
      await tester.pumpAndSettle();

      // 纯触控点击图片进入灯箱 -> 顶部栏直达「单图工坊」
      await tester.tap(find.byKey(const Key('vela_inline_illus_image_illus_1')));
      await tester.pumpAndSettle();
      expect(find.byType(LightboxCurtainView), findsOneWidget);
      expect(find.byKey(const Key('vela_lightbox_workshop')), findsOneWidget);

      // 灯箱「设为头像」弹出目标角色选择器（绝不盲改首位角色）
      await tester.tap(find.byKey(const Key('vela_lightbox_set_avatar')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_character_picker_modal')), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_char_picker_char_lu')));
      await tester.pumpAndSettle();
      expect(
        (await gw.listCharacters())
            .firstWhere((c) => c.id == 'char_lu')
            .avatarAssetId,
        'shen_lantern_study',
      );

      // 从灯箱直达「单图工坊」并模拟软键盘弹出（viewInsets.bottom = 280）零溢出
      await tester.tap(find.byKey(const Key('vela_lightbox_workshop')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_image_workshop_sheet')), findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('vela_workshop_submit')), findsOneWidget);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();

      // 切到资源库 390px 窄屏与设置 390px 零溢出（Wave 7 舞台内自动隐藏底栏，先返回开场页再切换域）
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_image_workshop_sheet')), findsNothing);
      expect(find.byType(LightboxCurtainView), findsNothing);
      expect(find.byKey(const Key('vela_narrow_bottom_bar')), findsNothing);

      await tester.tap(find.byKey(const Key('vela_stage_back_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_narrow_bottom_bar')), findsOneWidget);

      await tester.tap(find.byKey(const Key('vela_nav_library')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // ImageMaskController 涂抹 -> 真实 PNG 导出 -> 橡皮彻底擦空 -> hasMask == false
      final maskCtrl = ImageMaskController();
      addTearDown(maskCtrl.dispose);
      maskCtrl.setBrushRadius(0.10);
      maskCtrl.begin(const Offset(0.5, 0.5), 1);
      maskCtrl.finish();
      expect(maskCtrl.hasMask, isTrue);

      final pngBytes = await maskCtrl.exportMaskPngBytes(width: 64, height: 64);
      expect(pngBytes, isNotNull);
      expect(pngBytes!.sublist(0, 8), <int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      ]);

      maskCtrl.setMode(ImageMaskMode.erase);
      maskCtrl.setBrushRadius(0.14);
      maskCtrl.begin(const Offset(0.5, 0.5), 2);
      maskCtrl.finish();
      expect(maskCtrl.hasMask, isFalse);
      expect(
        await maskCtrl.exportMaskPngBytes(width: 64, height: 64),
        isNull,
      );
    });

    testWidgets('回归 3B：灯箱 NSFW 折叠态隐藏设头像/设参考图/修图，掀开后恢复', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapVelaTestApp(
          LightboxCurtainView(
            items: <LightboxImageItem>[
              LightboxImageItem(
                id: 'nsfw_1',
                image: MemoryImage(kTestPngRed),
                isNsfw: true,
              ),
            ],
            onOpenWorkshop: (_) {},
            onSetAsAvatar: (_) {},
            onSetAsReference: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 折叠态护栏：隐藏敏感操作
      expect(find.byKey(const Key('vela_nsfw_veil')), findsOneWidget);
      expect(find.byKey(const Key('vela_lightbox_set_avatar')), findsNothing);
      expect(find.byKey(const Key('vela_lightbox_set_reference')), findsNothing);
      expect(find.byKey(const Key('vela_lightbox_workshop')), findsNothing);

      // 掀开后恢复显示
      await tester.tap(find.byKey(const Key('vela_nsfw_reveal')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_lightbox_set_avatar')), findsOneWidget);
      expect(
        find.byKey(const Key('vela_lightbox_set_reference')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('vela_lightbox_workshop')), findsOneWidget);
    });

    testWidgets('回归 4：延迟返回切会话隔离 + 取消重发 + 异常恢复 + 切域保稿 + 上翻不抢条 + 星图迷雾防泄漏 + B 层桥有界清理 + 口令不 trim', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _ControllableGateway();
      final shell = AppShellController(gateway: gw);
      final stage = StageSessionController(gateway: gw, shell: shell);
      addTearDown(() {
        stage.dispose();
        shell.dispose();
        gw.dispose();
      });

      await stage.loadSessions(openLatest: true);
      expect(stage.activeStage!.session.id, 'sess_wugang_1');

      // 1. 延迟返回切会话隔离：A 会话发消息挂起 -> 切到 B 会话 -> A 迟到结果绝不污染 B
      final gateA = Completer<void>();
      gw.nextSendGate = gateA;
      final pendingA = stage.sendMessage('发给雾港的消息');
      expect(stage.isGenerating, isTrue);

      await stage.openSession('sess_bailu_1');
      expect(stage.activeStage!.session.id, 'sess_bailu_1');
      expect(stage.isGenerating, isFalse);
      final bailuCountBefore = stage.activeStage!.passages.length;

      gateA.complete();
      await pendingA;
      expect(stage.activeStage!.session.id, 'sess_bailu_1');
      expect(stage.activeStage!.passages.length, bailuCountBefore);
      expect(stage.isGenerating, isFalse);

      // 2. 取消生成后可立刻重发
      final gateCancel = Completer<void>();
      gw.nextSendGate = gateCancel;
      final cancelledFuture = stage.sendMessage('将被取消的消息');
      expect(stage.isGenerating, isTrue);
      stage.stopGenerating();
      expect(stage.isGenerating, isFalse);
      gateCancel.complete();
      await cancelledFuture;

      await stage.sendMessage('取消后正常重发');
      expect(
        stage.activeStage!.passages.any((p) => p.content == '取消后正常重发'),
        isTrue,
      );

      // 3. 异常时 try/finally 必释忙态
      gw.failNextSend = true;
      await stage.sendMessage('会触发异常的请求');
      expect(stage.isGenerating, isFalse);
      expect(shell.statusToast, contains('模拟网络超时'));

      // 4. 严格视角星图迷雾防泄漏：点击迷雾节点不可选中，召回透视迷雾项不可跳转
      await stage.openSession('sess_wugang_1');
      stage.selectStarNode('n_rift_raid');
      expect(stage.selectedStarNodeId, isNull);
      final foggedCand = stage.activeStage!.recallXRay.candidates.firstWhere(
        (c) => !c.knownToActor,
      );
      stage.triggerRecallRipple(foggedCand, focusStarMap: true);
      expect(stage.selectedStarNodeId, isNull);

      // 5. B 层桥动作日志有界上限 50 条，切会话清空
      final bridge = VelariaCardBridgeController(
        elapsed: () => tester.binding.clock.now().difference(DateTime(2000)),
      );
      addTearDown(bridge.dispose);
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(seconds: 2));
        bridge.sendAction('act_$i');
      }
      expect(bridge.actionHistory.length, 50);
      expect(bridge.actionHistory.first, 'act_30');
      bridge.resetForSession();
      expect(bridge.actionHistory, isEmpty);
      expect(bridge.lastDispatchedAction, isNull);

      // 6. 舞台跨楼自动连播：当前楼播完自动切入下一楼
      stage.toggleSpeakPassage('p_1');
      await tester.pump();
      expect(stage.speakingPassageId, 'p_1');
      stage.karaokeClock.advanceBy(const Duration(seconds: 10));
      await tester.pump(const Duration(milliseconds: 159));
      expect(stage.speakingPassageId, 'p_1');
      await tester.pump(const Duration(milliseconds: 1));
      expect(stage.speakingPassageId, 'p_2');
      stage.stopAudio();

      // 7. 完整 UI：切域保稿 + 上翻阅读历史不抢滚动条 + 加密口令不 trim + Ctrl+Shift+D 诊断面板
      final uiGw = _ControllableGateway();
      await tester.pumpWidget(VelaApp(gateway: uiGw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('vela_stage_input_field')),
        '尚未发出的草稿文本',
      );
      await tester.tap(find.byKey(const Key('vela_nav_library')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_nav_stage')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
            .controller!
            .text,
        '尚未发出的草稿文本',
      );

      // 上翻阅读历史再发消息：绝不强抢滚动条，弹出「↓ 舞台有了新进展」胶囊
      final streamFinder = find.byKey(const Key('vela_stage_reading_stream'));
      await tester.drag(streamFinder, const Offset(0, 1200));
      await tester.pumpAndSettle();
      final scrollableBefore = tester.state<ScrollableState>(
        find.descendant(
          of: streamFinder,
          matching: find.byType(Scrollable),
        ).first,
      );
      final pixelsBefore = scrollableBefore.position.pixels;

      await tester.tap(find.byKey(const Key('vela_stage_send_btn')));
      await tester.pumpAndSettle();
      expect(scrollableBefore.position.pixels, closeTo(pixelsBefore, 2.0));
      expect(find.byKey(const Key('vela_new_progress_pill')), findsOneWidget);

      // 设置 -> 备份与存储：加密口令严禁 .trim()
      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('vela_settings_tab_backupAndStorage')),
      );
      await tester.pumpAndSettle();

      const spacedPass = '  vela-pass-2026  ';
      await tester.enterText(
        find.byKey(const Key('vela_backup_passphrase_field')),
        spacedPass,
      );
      await tester.enterText(
        find.byKey(const Key('vela_backup_passphrase_confirm')),
        spacedPass,
      );
      await tester.tap(find.byKey(const Key('vela_backup_encrypted_btn')));
      await tester.pumpAndSettle();
      expect(uiGw.lastBackupPassphrase, spacedPass);

      // 快捷键 Ctrl+Shift+D 打开开发者诊断面板
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_dev_diagnostics_sheet')), findsOneWidget);
    });

    testWidgets('回归 5：Ctrl+K 真按键 + 中文 IME 组字态拦截 + 跨筛选复位直达目标角色', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        VelaApp(gateway: DemoVelariaGateway(), openLatestOnStart: true),
      );
      await tester.pumpAndSettle();

      // 1. 先切到资源库并筛选「雾港」，隐藏位于「纯文学」的白露
      await tester.tap(find.byKey(const Key('vela_nav_library')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('素材库'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_lib_group_雾港')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_lib_char_card_char_bailu')), findsNothing);

      // 2. 在搜索框内模拟中文 IME 组字态 -> 按真 Ctrl+K 绝不误弹快速直达面板
      final searchField = find.byKey(const Key('vela_lib_search_field'));
      await tester.tap(searchField);
      await tester.pump();
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: searchField,
          matching: find.byType(EditableText),
        ),
      );
      editable.updateEditingValue(
        const TextEditingValue(
          text: 'bailu',
          selection: TextSelection.collapsed(offset: 5),
          composing: TextRange(start: 0, end: 5),
        ),
      );
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_search_palette')), findsNothing);

      // 3. 结束中文 IME 组字态 -> 按真 Ctrl+K 精准弹开 -> 搜索并直达被隐藏的「白露」
      editable.updateEditingValue(
        const TextEditingValue(
          text: '',
          selection: TextSelection.collapsed(offset: 0),
          composing: TextRange.empty,
        ),
      );
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_search_palette')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('vela_search_palette_input')),
        '白露',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_palette_item_char_char_bailu')));
      await tester.pumpAndSettle();

      // 分组与搜索自动复位，白露立刻可见并被选中
      expect(
        find.byKey(const Key('vela_lib_char_card_char_bailu')),
        findsOneWidget,
      );
    });
  });
}
