import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/app.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';

/// 可控故障注入网关：覆盖 Wave 8C 保存/删除/修图失败保留现场、删当前 LLM 回落与恢复空快照清舞台。
class _Wave8CFaultGateway extends DemoVelariaGateway {
  bool failDeleteProvider = false;
  bool failSaveTtsProfile = false;
  bool failSaveImagePromptPreset = false;
  bool failSaveImageStyle = false;
  bool failRefineIllustration = false;
  bool restoreToEmptySnapshot = false;

  @override
  Future<void> deleteProvider(String providerId) async {
    if (failDeleteProvider) {
      throw StateError('模拟删除模型失败');
    }
    return super.deleteProvider(providerId);
  }

  @override
  Future<TtsProfileVm> saveTtsProfile(
    TtsProfileVm profile, {
    String? secretPlaintext,
  }) async {
    if (failSaveTtsProfile) {
      throw StateError('模拟保存语音方案失败');
    }
    return super.saveTtsProfile(profile, secretPlaintext: secretPlaintext);
  }

  @override
  Future<ImagePromptPresetVm> saveImagePromptPreset(
    ImagePromptPresetVm preset,
  ) async {
    if (failSaveImagePromptPreset) {
      throw StateError('模拟保存提示词预设失败');
    }
    return super.saveImagePromptPreset(preset);
  }

  @override
  Future<ImageStylePresetVm> saveImageStyle(ImageStylePresetVm preset) async {
    if (failSaveImageStyle) {
      throw StateError('模拟保存画风预设失败');
    }
    return super.saveImageStyle(preset);
  }

  @override
  Future<StageStateVm> refineIllustration(
    String sessionId, {
    required String illustrationId,
    required String parentCandidateId,
    required String promptDraft,
    required String modelName,
    required String styleName,
    required bool hasMask,
    Uint8List? maskPngBytes,
    String? referenceAssetId,
  }) async {
    if (failRefineIllustration) {
      throw StateError('模拟修图失败');
    }
    return super.refineIllustration(
      sessionId,
      illustrationId: illustrationId,
      parentCandidateId: parentCandidateId,
      promptDraft: promptDraft,
      modelName: modelName,
      styleName: styleName,
      hasMask: hasMask,
      maskPngBytes: maskPngBytes,
      referenceAssetId: referenceAssetId,
    );
  }

  @override
  Future<String> restoreWebDavSnapshot(
    String snapshotId, {
    String? passphrase,
  }) async {
    if (restoreToEmptySnapshot) {
      final all = await listSessions();
      for (final s in all) {
        await deleteSession(s.id);
      }
      return '已恢复空快照';
    }
    return super.restoreWebDavSnapshot(snapshotId, passphrase: passphrase);
  }
}

void main() {
  group('Wave 8B · 防误操作容错、补齐删除入口、键盘回车流与柔和微转场', () {
    testWidgets(
      '1. 未保存改动拦截：未改静默关闭；修改后点遮罩/关闭弹确认框，「继续编辑」保输入、「放弃改动」才关闭；正常保存不误弹',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        // 进入设置 -> 打开第一条 LLM 编辑弹窗
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        final llm = (await gw.listProviders()).firstWhere(
          (p) => p.kind == ProviderKind.llm,
        );

        // 1A. 未改动直接点遮罩 -> 静默关闭，零确认弹窗
        await tester.tap(find.byKey(Key('vela_llm_edit_${llm.id}')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_provider_name_input')), findsOneWidget);

        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsNothing);
        expect(find.byKey(const Key('vela_provider_name_input')), findsNothing);

        // 1B. 修改文本后点遮罩 -> 弹「放弃未保存的改动？」，点「继续编辑」完整保留输入
        await tester.tap(find.byKey(Key('vela_llm_edit_${llm.id}')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_provider_name_input')),
          '未保存的新模型名',
        );
        await tester.pumpAndSettle();

        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        expect(find.byKey(const Key('vela_confirm_cancel')), findsOneWidget);
        expect(find.byKey(const Key('vela_confirm_ok')), findsOneWidget);

        // 点「继续编辑」留在表单并完整保留用户输入
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsNothing);
        expect(
          tester
              .widget<TextField>(
                find.byKey(const Key('vela_provider_name_input')),
              )
              .controller!
              .text,
          '未保存的新模型名',
        );

        // 点右上角「关闭」再次弹确认框 -> 点「放弃改动」才关闭
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_provider_name_input')), findsNothing);
        // 网关数据未被修改
        final unchanged = (await gw.listProviders()).firstWhere(
          (p) => p.id == llm.id,
        );
        expect(unchanged.name, llm.name);

        // 1C. 修改文本后正常点「保存」-> 先 markClean 再关闭，绝不误弹放弃确认框
        await tester.tap(find.byKey(Key('vela_llm_edit_${llm.id}')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_provider_name_input')),
          '正式保存的模型名',
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('vela_provider_save_confirm')));
        await tester.tap(find.byKey(const Key('vela_provider_save_confirm')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsNothing);
        expect(find.byKey(const Key('vela_provider_name_input')), findsNothing);
        final updated = (await gw.listProviders()).firstWhere(
          (p) => p.id == llm.id,
        );
        expect(updated.name, '正式保存的模型名');

        // 1D. 生图模型方案内联编辑页：修改后点「返回」先确认，点「继续编辑」保留输入，点「放弃改动」才回列表
        final settingsScroll = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_image_profile_card_nai-5')),
          220,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_image_profile_card_nai-5')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_img_prof_name')),
          'NAI V5 临时改动',
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('vela_image_profile_back')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_image_profile_back')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);

        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_image_profile_editor')), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_img_prof_name')))
              .controller!
              .text,
          'NAI V5 临时改动',
        );

        await tester.ensureVisible(
          find.byKey(const Key('vela_image_profile_back')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_image_profile_back')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_image_profile_editor')), findsNothing);
        expect(find.byKey(const Key('vela_image_profiles_list')), findsOneWidget);

        // 1E. 窄屏角色编辑抽屉 SideSheet：未改静默关闭；改动后拦截确认
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        final firstChar = (await gw.listCharacters()).first;

        await tester.tap(find.byKey(Key('vela_lib_char_card_${firstChar.id}')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_char_name_field')), findsOneWidget);
        // 未改动点关闭静默退出
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsNothing);
        expect(find.byKey(const Key('vela_char_name_field')), findsNothing);

        // 改动后再点关闭弹确认框
        await tester.tap(find.byKey(Key('vela_lib_char_card_${firstChar.id}')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_char_name_field')),
          '沈清梧（草稿）',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_char_name_field')), findsNothing);

        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets(
      '2. 高危操作确认与补齐删除入口：LLM 删除、生图方案删除、WebDAV 恢复/删除、扩展/Hook 删除均先确认（取消保留、确认生效）',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        await gw.setSafeMode(false);
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        final settingsScroll = find.byType(Scrollable).first;

        // 2A. 补齐的 LLM 删除入口（含编辑弹窗内先脏后删，确认后不误弹放弃框）
        final initialLlms = (await gw.listProviders())
            .where((p) => p.kind == ProviderKind.llm)
            .toList();
        expect(initialLlms.length, greaterThanOrEqualTo(2));
        final victimLlm = initialLlms.last;

        await tester.tap(find.byKey(Key('vela_llm_edit_${victimLlm.id}')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_provider_delete_btn')), findsOneWidget);

        // 先改一点文本，再点删除 -> 先点取消保留
        await tester.enterText(
          find.byKey(const Key('vela_provider_name_input')),
          '即将删除的模型',
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('vela_provider_delete_btn')),
        );
        await tester.tap(find.byKey(const Key('vela_provider_delete_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_confirm_ok')), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(
          (await gw.listProviders()).any((p) => p.id == victimLlm.id),
          isTrue,
        );

        // 再次点删除 -> 点确认，彻底删除并关闭弹窗且不误弹放弃确认框
        await tester.tap(find.byKey(const Key('vela_provider_delete_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsNothing);
        expect(find.byKey(const Key('vela_provider_name_input')), findsNothing);
        expect(
          (await gw.listProviders()).any((p) => p.id == victimLlm.id),
          isFalse,
        );

        // 2B. 生图模型方案删除确认（先取消保留，再确认删除）
        final profilesBefore = await gw.listImageProfiles();
        expect(profilesBefore.length, greaterThan(1));
        final delProfId = profilesBefore.last.id;
        await tester.scrollUntilVisible(
          find.byKey(Key('vela_delete_image_profile_$delProfId')),
          220,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(Key('vela_delete_image_profile_$delProfId')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_confirm_ok')), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(
          (await gw.listImageProfiles()).any((p) => p.id == delProfId),
          isTrue,
        );

        await tester.tap(
          find.byKey(Key('vela_delete_image_profile_$delProfId')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(
          (await gw.listImageProfiles()).any((p) => p.id == delProfId),
          isFalse,
        );

        // 2C. WebDAV 恢复轻确认 & 补齐的云端快照删除入口
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_backupAndStorage')),
        );
        await tester.pumpAndSettle();
        final backupScroll = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_webdav_toggle')),
          220,
          scrollable: backupScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_webdav_toggle')));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_webdav_restore_snap_1')),
          220,
          scrollable: backupScroll,
        );
        await tester.pumpAndSettle();

        // 点恢复 -> 验证弹窗标题与说明，先点取消不恢复，再点确认才恢复
        await tester.tap(find.byKey(const Key('vela_webdav_restore_snap_1')));
        await tester.pumpAndSettle();
        expect(find.text('恢复云端快照？'), findsOneWidget);
        expect(find.text('确认恢复'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_backup_result_text')), findsNothing);

        await tester.tap(find.byKey(const Key('vela_webdav_restore_snap_1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_backup_result_text')), findsOneWidget);

        // 点云端快照删除图标 -> 先取消保留，再确认删除
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_webdav_delete_snap_1')),
          220,
          scrollable: backupScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_webdav_delete_snap_1')));
        await tester.pumpAndSettle();
        expect(find.text('删除云端快照？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(
          (await gw.loadWebDavConfig()).snapshots.any((s) => s.id == 'snap_1'),
          isTrue,
        );

        await tester.tap(find.byKey(const Key('vela_webdav_delete_snap_1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(
          (await gw.loadWebDavConfig()).snapshots.any((s) => s.id == 'snap_1'),
          isFalse,
        );

        // 2D. 界面扩展包删除 & 本地脚本 Hook 删除均先确认
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_extensionsAndScripts')),
        );
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(
          tester.element(find.byKey(const Key('vela_plugins_advanced'))),
          alignment: 0.4,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_plugins_advanced')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_ext_load_sample_btn')));
        await tester.pumpAndSettle();
        final ext = (await gw.listExtensions()).first;

        await tester.ensureVisible(
          find.byKey(Key('vela_ext_delete_${ext.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_ext_delete_${ext.id}')));
        await tester.pumpAndSettle();
        expect(find.text('删除界面扩展？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(await gw.listExtensions(), hasLength(1));

        await tester.ensureVisible(
          find.byKey(Key('vela_ext_delete_${ext.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_ext_delete_${ext.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(await gw.listExtensions(), isEmpty);

        // 添加一条 Hook 再测删除确认
        await tester.ensureVisible(find.byKey(const Key('vela_hook_add_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_hook_add_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_hook_name_field')),
          '确认删 Hook',
        );
        await tester.enterText(
          find.byKey(const Key('vela_hook_command_field')),
          'echo',
        );
        await tester.tap(find.byKey(const Key('vela_hook_save_confirm')));
        await tester.pumpAndSettle();
        final hook = (await gw.listLifecycleHooks()).first;

        await tester.ensureVisible(
          find.byKey(Key('vela_hook_delete_${hook.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_hook_delete_${hook.id}')));
        await tester.pumpAndSettle();
        expect(find.text('删除本地脚本 Hook？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(await gw.listLifecycleHooks(), hasLength(1));

        await tester.ensureVisible(
          find.byKey(Key('vela_hook_delete_${hook.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_hook_delete_${hook.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(await gw.listLifecycleHooks(), isEmpty);

        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets('3. 幕后抽屉补齐书签删除入口：先确认（取消保留、确认端到端删除）', (tester) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = DemoVelariaGateway();
      addTearDown(gw.dispose);

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      // 打开幕后抽屉 -> 分支与插画 Tab
      await tester.tap(find.byKey(const Key('vela_stage_backstage_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_backstage_tab_3')));
      await tester.pumpAndSettle();

      // 存一个新书签
      await tester.tap(find.byKey(const Key('vela_create_bookmark_btn')));
      await tester.pumpAndSettle();

      final stageAfterCreate = await gw.loadSession('sess_wugang_1');
      final createdBookmark = stageAfterCreate.branches.firstWhere(
        (b) => b.isBookmark,
      );
      final delKey = Key('vela_bookmark_delete_${createdBookmark.id}');
      expect(find.byKey(delKey), findsOneWidget);

      // 点删除书签 -> 先取消保留
      await tester.tap(find.byKey(delKey));
      await tester.pumpAndSettle();
      expect(find.text('删除书签？'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(delKey), findsOneWidget);

      // 再点删除书签 -> 确认后端到端消失
      await tester.tap(find.byKey(delKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_confirm_ok')));
      await tester.pumpAndSettle();
      expect(find.byKey(delKey), findsNothing);
      final stageAfterDel = await gw.loadSession('sess_wugang_1');
      expect(
        stageAfterDel.branches.any((b) => b.id == createdBookmark.id),
        isFalse,
      );

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
      '4. 键盘回车流：搜索面板回车直达首条命中结果；加密备份确认口令回车触发校验与导出',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        // 4A. 全局搜索面板输入「备份」并按搜索回车 -> 直接打开「设置 → 备份与存储」
        await tester.tap(find.byKey(const Key('vela_rail_search_btn')));
        await tester.pumpAndSettle();
        final searchField = find.byKey(const Key('vela_search_palette_input'));
        expect(
          tester.widget<TextField>(searchField).textInputAction,
          TextInputAction.search,
        );
        await tester.enterText(searchField, '备份与存储');
        await tester.pumpAndSettle();
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('vela_search_palette')), findsNothing);
        expect(
          find.byKey(const Key('vela_settings_backup_section')),
          findsOneWidget,
        );

        // 4B. 加密口令第一栏 next，确认口令 done + 回车先触发短口令校验，再触发合法口令导出
        final pass1 = find.byKey(const Key('vela_backup_passphrase_field'));
        final pass2 = find.byKey(const Key('vela_backup_passphrase_confirm'));
        expect(
          tester.widget<TextField>(pass1).textInputAction,
          TextInputAction.next,
        );
        expect(
          tester.widget<TextField>(pass2).textInputAction,
          TextInputAction.done,
        );

        await tester.enterText(pass1, '123');
        await tester.enterText(pass2, '123');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_backup_encrypt_error')), findsOneWidget);

        await tester.enterText(pass1, 'wave8b-strong-pass');
        await tester.enterText(pass2, 'wave8b-strong-pass');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_backup_encrypt_error')), findsNothing);
        expect(find.byKey(const Key('vela_backup_result_text')), findsOneWidget);
        expect(find.textContaining('.vela.enc'), findsWidgets);

        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets(
      '5. 页面微转场：设置一级 ↔ 二级、开场 ↔ 活跃舞台、资源库 4-Tab 在 reduceMotion=false 与 true 下均无异常无溢出',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        Future<void> exerciseTransitions() async {
          // 开场页 -> 活跃舞台 -> 返回开场页
          await tester.tap(
            find.byKey(const Key('vela_recent_session_sess_wugang_1')),
          );
          await tester.pump(const Duration(milliseconds: 80));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('vela_stage_reading_stream')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const Key('vela_stage_back_btn')));
          await tester.pump(const Duration(milliseconds: 80));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);
          expect(tester.takeException(), isNull);

          // 资源库 4-Tab 淡入微转场
          await tester.tap(find.byKey(const Key('vela_nav_library')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('素材库'));
          await tester.pumpAndSettle();
          for (final tab in const <String>[
            'vela_lib_tab_worlds',
            'vela_lib_tab_stylesAndSkills',
            'vela_lib_tab_media',
            'vela_lib_tab_characters',
          ]) {
            await tester.tap(find.byKey(Key(tab)));
            await tester.pump(const Duration(milliseconds: 80));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }

          // 设置一级目录 <-> 二级详情页（3% 水平滑移 + 淡入）
          await tester.tap(find.byKey(const Key('vela_nav_settings')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('vela_settings_mobile_directory')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(const Key('vela_settings_tab_memoryAndNarrative')),
          );
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('vela_settings_memory_section')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const Key('vela_settings_mobile_back')));
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('vela_settings_mobile_directory')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }

        // A. reduceMotion = false
        await exerciseTransitions();

        // 开启减弱动效（reduceMotion = true）
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_appearanceAndReading')),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_reduce_motion_switch')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_reduce_motion_switch')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_settings_mobile_back')));
        await tester.pumpAndSettle();

        // 切回舞台再遍历全部微转场，验证 reduceMotion=true 瞬切零异常零溢出
        await tester.tap(find.byKey(const Key('vela_nav_stage')));
        await tester.pumpAndSettle();
        await exerciseTransitions();
      },
    );

    testWidgets(
      '6. [Wave 8C] 快照比对防误脏：点进输入框不改字直接关闭零误弹；改字后顶栏返回/系统返回/底栏重按/内联切Tab/宽屏资源库切条目均先确认',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        // 6A. LLM 弹窗：点进输入框聚焦移动光标但不改字 -> 关闭零误弹确认；改字后删回原样 -> 同样零误弹
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        final llm = (await gw.listProviders()).firstWhere(
          (p) => p.kind == ProviderKind.llm,
        );

        await tester.tap(find.byKey(Key('vela_llm_edit_${llm.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_provider_name_input')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsNothing);
        expect(find.byKey(const Key('vela_provider_name_input')), findsNothing);

        await tester.tap(find.byKey(Key('vela_llm_edit_${llm.id}')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_provider_name_input')),
          '临时改一下',
        );
        await tester.enterText(
          find.byKey(const Key('vela_provider_name_input')),
          llm.name,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsNothing);
        expect(find.byKey(const Key('vela_provider_name_input')), findsNothing);

        // 6B. 宽屏资源库双栏：未改无缝切条目；改字后切条目或切分区均弹确认
        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        final chars = await gw.listCharacters();
        expect(chars.length, greaterThanOrEqualTo(2));

        // 点进输入框不改字直接切角色 -> 无确认弹框
        await tester.tap(find.byKey(const Key('vela_char_name_field')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_lib_char_card_${chars[1].id}')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsNothing);

        // 改字后切回第一角色 -> 弹确认，点「继续编辑」保留草稿
        await tester.enterText(
          find.byKey(const Key('vela_char_name_field')),
          '未保存角色名',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_lib_char_card_${chars[0].id}')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_char_name_field')))
              .controller!
              .text,
          '未保存角色名',
        );

        // 改字后切「世界」分区 -> 弹确认，点「放弃改动」才切换
        await tester.tap(find.text('世界'));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_world_save_btn')), findsOneWidget);

        // 6C. 手机端设置内联编辑器：重复点击当前 Tab 不清空；改字后切 Tab / 顶栏返回 / 系统返回 / 重按底栏设置 Tab 均弹确认
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_modelsAndMedia')),
        );
        await tester.pumpAndSettle();

        final mobileSettingsScroll = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_image_profile_card_nai-5')),
          220,
          scrollable: mobileSettingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_image_profile_card_nai-5')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_image_profile_editor')), findsOneWidget);

        // 修改方案名称
        await tester.enterText(
          find.byKey(const Key('vela_img_prof_name')),
          'NAI V5 移动端未保存改动',
        );
        await tester.pumpAndSettle();

        // 重复点击当前已选中 Tab（模型方案）-> 直接忽略，不弹框也不清空编辑态
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_atelier_tab_profiles')),
          -200,
          scrollable: mobileSettingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_atelier_tab_profiles')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsNothing);
        expect(find.byKey(const Key('vela_image_profile_editor')), findsOneWidget);

        // 点击其他 Tab（提示词预设）-> 弹确认，点「继续编辑」保现场
        await tester.tap(find.byKey(const Key('vela_atelier_tab_prompts')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_image_profile_editor')), findsOneWidget);

        // 点击设置顶栏返回 -> 弹确认，点「继续编辑」保现场
        await tester.tap(find.byKey(const Key('vela_settings_mobile_back')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_image_profile_editor')), findsOneWidget);

        // 触发系统返回键 -> 弹确认，点「继续编辑」保现场
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_image_profile_editor')), findsOneWidget);

        // 重按底栏「设置」Tab -> 弹确认，点「放弃改动」才退回设置目录
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_mobile_directory')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '7. [Wave 8C] 保存/删除/修图失败保留现场与脏态；删除舞台正在使用的 LLM 后自动回落有效模型；恢复空快照自动清旧舞台',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Wave8CFaultGateway();
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableIllustrations: true),
        );
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 7A. 单图工坊修图失败 -> 保留单图工坊、遮罩与提示词现场不误关
        await tester.drag(
          find.byKey(const Key('vela_stage_reading_stream')),
          const Offset(0, 1400),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('vela_inline_illus_workshop_illus_1')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_image_workshop_sheet')), findsOneWidget);

        await tester.tap(find.byKey(const Key('vela_image_mask_canvas')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_mask_mode_inpaint')), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('vela_workshop_prompt_field')),
          '保留这个失败修图提示词',
        );
        await tester.pumpAndSettle();

        gw.failRefineIllustration = true;
        await tester.tap(find.byKey(const Key('vela_workshop_submit')));
        await tester.pumpAndSettle();
        gw.failRefineIllustration = false;

        // 仍在工坊，且遮罩与提示词完整保留
        expect(find.byKey(const Key('vela_image_workshop_sheet')), findsOneWidget);
        expect(find.byKey(const Key('vela_mask_mode_inpaint')), findsOneWidget);
        expect(
          tester
              .widget<TextField>(
                find.byKey(const Key('vela_workshop_prompt_field')),
              )
              .controller!
              .text,
          '保留这个失败修图提示词',
        );
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();

        // 7B. LLM 删除失败保留弹窗与用户输入；再正常删除舞台当前使用的 LLM -> 舞台自动回落有效模型
        final activeBefore = await gw.loadSession('sess_wugang_1');
        final activeLlmId = activeBefore.activeModelId;
        expect(activeLlmId, isNotEmpty);

        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(Key('vela_llm_edit_$activeLlmId')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_provider_name_input')),
          '删除失败应保留的草稿',
        );
        await tester.pumpAndSettle();

        gw.failDeleteProvider = true;
        await tester.ensureVisible(
          find.byKey(const Key('vela_provider_delete_btn')),
        );
        await tester.tap(find.byKey(const Key('vela_provider_delete_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        gw.failDeleteProvider = false;

        // 失败保留弹窗与输入
        expect(find.byKey(const Key('vela_provider_name_input')), findsOneWidget);
        expect(
          tester
              .widget<TextField>(
                find.byKey(const Key('vela_provider_name_input')),
              )
              .controller!
              .text,
          '删除失败应保留的草稿',
        );

        // 恢复正常删除 -> 删除舞台正在使用的 LLM，关闭弹窗并自动刷新舞台回落至其他有效模型
        await tester.tap(find.byKey(const Key('vela_provider_delete_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_provider_name_input')), findsNothing);

        final activeAfter = await gw.loadSession('sess_wugang_1');
        expect(activeAfter.activeModelId, isNot(activeLlmId));
        expect(activeAfter.activeModelId, isNotEmpty);

        // 7C. 提示词预设 & 画风预设 & TTS 方案保存失败 -> 保留现场与脏态不误关
        final settingsScroll = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_atelier_tab_prompts')),
          220,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_atelier_tab_prompts')));
        await tester.pumpAndSettle();
        final firstPrompt = (await gw.listImagePromptPresets()).first;
        await tester.tap(
          find.byKey(Key('vela_prompt_preset_card_${firstPrompt.id}')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_prompt_name_field')),
          '保存失败的写词预设',
        );
        await tester.pumpAndSettle();

        gw.failSaveImagePromptPreset = true;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_prompt_preset_save_btn')),
          220,
          scrollable: settingsScroll,
        );
        await tester.tap(find.byKey(const Key('vela_prompt_preset_save_btn')));
        await tester.pumpAndSettle();
        gw.failSaveImagePromptPreset = false;

        // 保留现场且脏标记未清（点返回仍会弹确认）
        expect(find.byKey(const Key('vela_prompt_preset_editor')), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_prompt_preset_back')),
          -240,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_prompt_preset_back')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();

        // TTS 保存失败 -> 保留现场与脏态不误关
        final firstTts = (await gw.listTtsProfiles()).first;
        await tester.scrollUntilVisible(
          find.byKey(Key('vela_tts_profile_card_${firstTts.id}')),
          220,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('vela_tts_profile_card_${firstTts.id}')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_tts_name_field')),
          '保存失败的语音方案',
        );
        await tester.pumpAndSettle();

        gw.failSaveTtsProfile = true;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_tts_save_btn')),
          220,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_tts_save_btn')));
        await tester.pumpAndSettle();
        gw.failSaveTtsProfile = false;

        expect(find.byKey(const Key('vela_tts_profile_editor')), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_tts_editor_back')),
          -240,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_tts_editor_back')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();

        // 7D. 恢复空快照 -> 自动清空旧活跃舞台并回到开场页
        gw.restoreToEmptySnapshot = true;
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_backupAndStorage')),
        );
        await tester.pumpAndSettle();
        final backupScroll = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_webdav_toggle')),
          220,
          scrollable: backupScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_webdav_toggle')));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_webdav_restore_snap_1')),
          220,
          scrollable: backupScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_webdav_restore_snap_1')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('vela_nav_stage')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);
        expect(
          find.byKey(const Key('vela_stage_reading_stream')),
          findsNothing,
        );
        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets(
      '8. [Wave 8C] 宽屏重复点击当前设置分区不弹确认不丢脏态；宽屏资源库搜索不销毁右侧编辑中角色且新建先确认',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        // 8A. 宽屏设置：进入生图模型方案编辑并改字 -> 重复点击当前已激活分区「模型与媒体」直接忽略
        await tester.tap(find.byKey(const Key('vela_nav_settings')));
        await tester.pumpAndSettle();
        final settingsScroll = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('vela_image_profile_card_nai-5')),
          220,
          scrollable: settingsScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_image_profile_card_nai-5')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_img_prof_name')),
          '宽屏保留脏态方案名',
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('vela_settings_tab_modelsAndMedia')),
        );
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsNothing);
        expect(find.byKey(const Key('vela_image_profile_editor')), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_img_prof_name')))
              .controller!
              .text,
          '宽屏保留脏态方案名',
        );

        // 切换至其他分区时脏态依然生效 -> 弹出确认框，点放弃离开
        await tester.tap(
          find.byKey(const Key('vela_settings_tab_memoryAndNarrative')),
        );
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pumpAndSettle();

        // 8B. 宽屏资源库：编辑角色期间在左侧输入不匹配搜索词 -> 右侧编辑器仍保留当前角色与输入未丢失
        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('vela_char_name_field')),
          '搜索期间未保存角色名',
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('vela_lib_search_field')),
          '绝对不存在的角色关键字XYZ',
        );
        await tester.pumpAndSettle();
        expect(find.text('当前筛选下没有演员'), findsOneWidget);
        expect(find.byKey(const Key('vela_char_name_field')), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_char_name_field')))
              .controller!
              .text,
          '搜索期间未保存角色名',
        );

        // 点击「新建演员」先弹未保存确认，点继续编辑保留当前输入
        await tester.tap(find.byKey(const Key('vela_lib_new_character')));
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的改动？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('vela_char_name_field')))
              .controller!
              .text,
          '搜索期间未保存角色名',
        );

        await tester.pump(const Duration(seconds: 4));
      },
    );
  });
}
