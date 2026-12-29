import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/app.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/pages/library/library_page.dart';
import 'package:velaria/pages/library/scenario_files.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<void> _library(
  WidgetTester t,
  DemoVelariaGateway g, {
  double width = 1280,
}) async {
  t.view.physicalSize = Size(width, 850);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  addTearDown(g.dispose);
  await t.pumpWidget(VelaApp(gateway: g));
  await t.pumpAndSettle();
  await _tap(t, find.byKey(const Key('vela_nav_library')));
}

class _LibraryFiles extends FileSelectorPlatform {
  XFile? selection;
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => selection;
}

class _PackageTestGateway extends DemoVelariaGateway {
  final Map<String, Scenario> _packs = <String, Scenario>{};
  Completer<void>? inspectStarted;
  Completer<void>? inspectGate;
  final List<(ScenarioImportMode, String?)> importCalls = [];

  @override
  Future<PackageExportResult> exportScenarioPackage({
    required String outputPath,
    String? scenarioId,
    Scenario? scenario,
  }) async {
    final target =
        scenario ?? (await listScenarios()).firstWhere((s) => s.id == scenarioId);
    final file = File(outputPath);
    if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
    final bytes = utf8.encode(jsonEncode(target.toJson()));
    file.writeAsBytesSync(bytes, flush: true);
    _packs[file.path] = target;
    return PackageExportResult(
      path: file.path,
      assetCount: target.assetIds.length,
      byteSize: bytes.length,
    );
  }

  @override
  Future<ScenarioPackagePreview> inspectScenarioPackage(String path) async {
    inspectStarted?.complete();
    await inspectGate?.future;
    final incoming = _packs[path] ??
        Scenario.fromJson(
          (jsonDecode(File(path).readAsStringSync()) as Map)
              .cast<String, Object?>(),
        );
    final all = await listScenarios();
    final matched = incoming.workId.isEmpty
        ? const <Scenario>[]
        : all.where((s) => s.workId == incoming.workId).toList().reversed.toList();
    return ScenarioPackagePreview(
      title: incoming.title,
      workId: incoming.workId,
      version: incoming.version,
      summary: incoming.summary,
      hasUi: incoming.uiBundleAssetId != null,
      assetCount: incoming.assetIds.length,
      existingScenarioId: matched.firstOrNull?.id,
      existingTitle: matched.firstOrNull?.title,
      existingVersion: matched.firstOrNull?.version,
      existingMatches: [
        for (var i = 0; i < matched.length; i++)
          ScenarioPackageMatch(
            scenarioId: matched[i].id,
            title: matched[i].title,
            version: matched[i].version,
            updatedAt: 1735000000 - i * 3600,
          ),
      ],
    );
  }

  @override
  Future<Scenario> importScenarioPackage(
    String path, {
    ScenarioImportMode mode = ScenarioImportMode.copy,
    String? targetScenarioId,
  }) async {
    importCalls.add((mode, targetScenarioId));
    final incoming = _packs[path] ??
        Scenario.fromJson(
          (jsonDecode(File(path).readAsStringSync()) as Map)
              .cast<String, Object?>(),
        );
    final all = await listScenarios();
    final matched = incoming.workId.isEmpty
        ? const <Scenario>[]
        : all.where((s) => s.workId == incoming.workId).toList();
    var resolvedId = '';
    if (mode == ScenarioImportMode.upgrade) {
      if (matched.length > 1 && (targetScenarioId == null || targetScenarioId.isEmpty)) {
        throw StateError('存在多个同作品副本，必须指定 targetScenarioId');
      }
      resolvedId = targetScenarioId ?? matched.firstOrNull?.id ?? '';
    }
    return putScenario(Scenario.fromJson({...incoming.toJson(), 'id': resolvedId}));
  }
}

void main() {
  for (final world in [false, true]) {
    testWidgets('${world ? "世界" : "演员"}删空撤销后编辑首项，退出与批删均保护草稿', (t) async {
      await _library(t, DemoVelariaGateway());
      await _tap(t, find.text('素材库'));
      if (world) await _tap(t, find.text(VelaL10n.library.worlds));
      final lib = t
          .widget<LibraryPage>(find.byType(LibraryPage))
          .libraryController;
      lib.toggleBatchMode();
      for (final id
          in world
              ? lib.worlds.map((w) => w.id)
              : lib.characters.map((c) => c.id)) {
        lib.toggleSelectItem(id);
      }
      await t.pumpAndSettle();
      final delete = find.byKey(const Key('vela_lib_batch_delete'));
      await _tap(t, delete);
      expect(world ? lib.worlds : lib.characters, isEmpty);
      await _tap(t, find.byKey(const Key('vela_undo_action')));
      final id = world ? lib.worlds.first.id : lib.characters.first.id;
      expect(world ? lib.activeWorldId : lib.activeCharacterId, id);
      final field = find.byKey(Key(world ? 'name' : 'vela_char_name_field'));
      await t.enterText(field, '撤销后编辑');
      final app = t.state(find.byType(VelaApp)) as WidgetsBindingObserver;
      final exit = app.didRequestAppExit();
      await t.pumpAndSettle();
      expect(find.text('退出 Velaria？'), findsOneWidget);
      expect(await app.didRequestAppExit(), AppExitResponse.cancel);
      await _tap(t, find.text('继续编辑'));
      expect(await exit, AppExitResponse.cancel);
      await _tap(t, find.byKey(const Key('vela_lib_batch_toggle')));
      await _tap(
        t,
        find.byKey(
          Key(world ? 'vela_lib_world_card_$id' : 'vela_lib_char_card_$id'),
        ),
      );
      await _tap(t, delete);
      await _tap(t, find.text('继续编辑'));
      expect(t.widget<TextField>(field).controller!.text, '撤销后编辑');
    });

    testWidgets('${world ? "世界" : "演员"}分区跨断点保留草稿，批删当前项先确认', (t) async {
      final g = DemoVelariaGateway();
      await _library(t, g);
      await _tap(t, find.text('素材库'));
      if (world) await _tap(t, find.text(VelaL10n.library.worlds));
      final card = find.byKey(
        Key(
          world
              ? 'vela_lib_world_card_world_wugang'
              : 'vela_lib_char_card_char_shen',
        ),
      );
      await _tap(t, card);
      final field = find.byKey(Key(world ? 'name' : 'vela_char_name_field'));
      await t.enterText(field, '从未保存');
      t.view.physicalSize = const Size(680, 850);
      await t.pumpAndSettle();
      expect(field, findsNothing);
      t.view.physicalSize = const Size(1280, 850);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(field).controller!.text, '从未保存');
      await _tap(t, find.byKey(const Key('vela_lib_batch_toggle')));
      await _tap(t, card);
      await _tap(t, find.byKey(const Key('vela_lib_batch_delete')));
      await _tap(t, find.text('继续编辑'));
      expect(t.widget<TextField>(field).controller!.text, '从未保存');
      await _tap(t, find.byKey(const Key('vela_lib_batch_delete')));
      await _tap(t, find.text('放弃改动'));
      expect(card, findsNothing);
    });
  }

  testWidgets('剧本书架默认首屏、路径式 .vela 预览导入、原地升级、另存副本与轻提示直达登台', (t) async {
    final g = _PackageTestGateway();
    final dir = Directory.systemTemp.createTempSync('vela-shelf-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final previous = FileSelectorPlatform.instance;
    final files = _LibraryFiles();
    FileSelectorPlatform.instance = files;
    addTearDown(() => FileSelectorPlatform.instance = previous);
    await _library(t, g);
    expect(find.text('新建剧本'), findsOneWidget);
    expect(find.text('导入 .vela'), findsOneWidget);
    expect(find.text('粘贴 JSON 导入'), findsNothing);

    Future<String> writePack(String name, String version) async {
      final path = '${dir.path}/$name.vela';
      await g.exportScenarioPackage(
        outputPath: path,
        scenario: sdk.Scenario(
          workId: 'unique-id',
          title: '北方来信',
          version: version,
          author: '阿北',
          summary: '雪夜邮差送来一封无名信。',
          openings: const ['冬天', '春天'],
          cast: const [sdk.Character(id: 'a', name: '来客')],
          skills: const [sdk.Skill(name: '示例')],
        ),
      );
      return path;
    }

    // 1. 全新剧本导入直达流
    final v1Path = await writePack('north_v1', '1.0');
    files.selection = XFile(v1Path, name: 'north_v1.vela');
    await _tap(t, find.text('导入 .vela'));
    expect(find.byKey(const Key('scenario_import_preview')), findsOneWidget);
    expect(find.text('北方来信'), findsOneWidget);
    expect(find.text('v1.0'), findsOneWidget);
    expect(find.text('雪夜邮差送来一封无名信。'), findsOneWidget);
    expect(find.byKey(const Key('scenario_import_confirm')), findsOneWidget);
    await _tap(t, find.byKey(const Key('scenario_import_confirm')));
    final original = (await g.listScenarios()).single.id;
    expect(find.byKey(Key('scenario_$original')), findsOneWidget);

    // 2. 同作品再导入：单张卡展示版本对比 + 原地升级（保留存档）+ 另存副本
    final v2Path = await writePack('north_v2', '2.0');
    files.selection = XFile(v2Path, name: 'north_v2.vela');
    await _tap(t, find.text('导入 .vela'));
    expect(find.byKey(const Key('scenario_import_preview')), findsOneWidget);
    expect(find.textContaining('v1.0 → v2.0'), findsOneWidget);
    expect(find.text('另存副本'), findsOneWidget);
    expect(find.text('原地升级（保留存档）'), findsOneWidget);
    await _tap(t, find.byKey(const Key('scenario_import_upgrade')));
    final upgraded = (await g.listScenarios()).single;
    expect(upgraded.id, original);
    expect(upgraded.version, '2.0');
    expect(await g.listTrash(), isEmpty);

    // 3. 轻提示一键「立即登台」
    expect(find.text('已升级「北方来信」'), findsOneWidget);
    await _tap(t, find.text('立即登台').last);
    await _tap(t, find.byType(DropdownButtonFormField<int>));
    await _tap(t, find.text('春天').last);
    await _tap(t, find.text('登台'));
    expect(find.byKey(const Key('vela_stage_reading_stream')), findsOneWidget);
    expect(find.textContaining('春天', findRichText: true), findsWidgets);
  });

  testWidgets('同 workId 多副本升级可精准选目标，另存副本不传 targetScenarioId，切走不错弹且必删临时文件', (t) async {
    final g = _PackageTestGateway();
    final first = await g.putScenario(
      const sdk.Scenario(
        workId: 'multi-work',
        title: '雾港 · 副本甲',
        version: '1.0',
        openings: ['甲开场'],
      ),
    );
    final second = await g.putScenario(
      const sdk.Scenario(
        workId: 'multi-work',
        title: '雾港 · 副本乙',
        version: '1.1',
        openings: ['乙开场'],
      ),
    );
    final dir = Directory.systemTemp.createTempSync('vela-multi-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final v2Path = '${dir.path}/multi_v2.vela';
    await g.exportScenarioPackage(
      outputPath: v2Path,
      scenario: const sdk.Scenario(
        workId: 'multi-work',
        title: '雾港 · 新版',
        version: '2.0',
        openings: ['新开场'],
      ),
    );

    final previous = FileSelectorPlatform.instance;
    final files = _LibraryFiles();
    FileSelectorPlatform.instance = files;
    addTearDown(() => FileSelectorPlatform.instance = previous);
    await _library(t, g);

    // 1. 两个副本时展示升级目标选择器，选择副本甲后原地升级精确传入副本甲 ID
    files.selection = XFile(v2Path, name: 'multi_v2.vela');
    await _tap(t, find.text('导入 .vela'));
    expect(find.byKey(const Key('scenario_import_target_picker')), findsOneWidget);
    expect(find.byKey(Key('scenario_import_target_${first.id}')), findsOneWidget);
    expect(find.byKey(Key('scenario_import_target_${second.id}')), findsOneWidget);

    await _tap(t, find.byKey(Key('scenario_import_target_${first.id}')));
    await _tap(t, find.byKey(const Key('scenario_import_upgrade')));
    expect(g.importCalls.last, (ScenarioImportMode.upgrade, first.id));
    final scenariosAfterUpgrade = await g.listScenarios();
    expect(scenariosAfterUpgrade, hasLength(2));
    expect(
      scenariosAfterUpgrade.singleWhere((s) => s.id == first.id).version,
      '2.0',
    );
    expect(
      scenariosAfterUpgrade.singleWhere((s) => s.id == second.id).version,
      '1.1',
    );

    // 2. 点击另存副本时不传 targetScenarioId
    await _tap(t, find.text('导入 .vela'));
    await _tap(t, find.byKey(const Key('scenario_import_copy')));
    expect(g.importCalls.last, (ScenarioImportMode.copy, null));
    expect(await g.listScenarios(), hasLength(3));

    // 3. Android SAF 临时文件在异步 inspect 期间切到舞台后不弹窗且 finally 必删临时文件
    final safTemp = File('${dir.path}/picked_saf.tmp')
      ..writeAsStringSync(File(v2Path).readAsStringSync());
    debugForceAndroidDocumentPicker = true;
    final messenger = t.binding.defaultBinaryMessenger;
    const channel = MethodChannel('app.velaria/files');
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickDocument') {
        return {'path': safTemp.path, 'name': 'multi_v2.vela'};
      }
      return null;
    });
    addTearDown(() {
      debugForceAndroidDocumentPicker = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    g.inspectStarted = Completer<void>();
    g.inspectGate = Completer<void>();
    await t.tap(find.text('导入 .vela'));
    await t.pump();
    await t.runAsync(() => g.inspectStarted!.future);
    await t.pump();
    await t.tap(find.byKey(const Key('vela_nav_stage')));
    await t.pumpAndSettle();
    g.inspectGate!.complete();
    await t.pump();
    await t.runAsync(() async {
      for (var i = 0; i < 50 && safTemp.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pumpAndSettle();
    expect(find.byKey(const Key('scenario_import_preview')), findsNothing);
    expect(safTemp.existsSync(), isFalse);
  });

  testWidgets('我的身份唯一默认，回收站恢复、单项彻底删除与清空确认', (t) async {
    final g = DemoVelariaGateway();
    await g.putPlayerProfile(
      const sdk.PlayerProfile(id: 'p1', name: '燕', isDefault: true),
    );
    await g.putPlayerProfile(const sdk.PlayerProfile(id: 'p2', name: '风'));
    await g.putScenario(const sdk.Scenario(id: 's1', title: '春信'));
    await _library(t, g, width: 390);
    await _tap(t, find.text('我的身份'));
    await _tap(t, find.byKey(const Key('default_p2')));
    expect(
      (await g.listPlayerProfiles()).where((p) => p.isDefault).single.id,
      'p2',
    );
    await _tap(t, find.byTooltip('移入回收站').first);
    await _tap(t, find.text('回收站'));
    expect(find.textContaining('剩余 30 天'), findsOneWidget);
    await _tap(t, find.byTooltip('恢复'));
    expect(await g.listPlayerProfiles(), hasLength(2));
    await _tap(t, find.text('我的身份'));
    await _tap(t, find.byTooltip('移入回收站').first);
    await g.deleteScenario('s1');
    await _tap(t, find.text('回收站'));
    await _tap(t, find.byTooltip('彻底删除').first);
    await _tap(t, find.text('确认删除'));
    expect((await g.listTrash()).single.kind, sdk.TrashKind.playerProfile);
    await _tap(t, find.text('清空回收站'));
    await _tap(t, find.text('取消'));
    expect(await g.listTrash(), hasLength(1));
    await _tap(t, find.text('清空回收站'));
    await _tap(t, find.text('确认删除'));
    expect(find.text('回收站为空'), findsOneWidget);
    await _tap(t, find.text('我的身份'));
    await _tap(t, find.text('新建身份'));
    await t.enterText(find.byKey(const Key('player.name')), '蕉叶');
    await t.enterText(find.byKey(const Key('player.note')), '旅人');
    await t.enterText(find.byKey(const Key('player.appearance')), '青衫');
    await _tap(t, find.text('保存'));
    final profile = (await g.listPlayerProfiles()).singleWhere(
      (p) => p.name == '蕉叶',
    );
    expect((profile.note, profile.appearance), ('旅人', '青衫'));
  });

  testWidgets('剧本批量移动、筛选及移入回收站', (t) async {
    final g = DemoVelariaGateway();
    await g.putScenario(const sdk.Scenario(id: 'a', title: '古城'));
    await g.putScenario(const sdk.Scenario(id: 'b', title: '旧巷', group: '村落'));
    await _library(t, g);
    Future<void> button(String key) => _tap(t, find.byKey(Key(key)));
    await button('vela_lib_batch_toggle');
    await button('scenario_a');
    await button('vela_lib_batch_move');
    await button('vela_move_group_preset_村落');
    expect((await g.listScenarios()).first.group, '村落');
    await button('vela_lib_group_村落');
    await button('vela_lib_batch_toggle');
    await button('scenario_a');
    await button('scenario_b');
    await button('vela_lib_batch_delete');
    expect(await g.listScenarios(), isEmpty);
    expect(await g.listTrash(), hasLength(2));
  });

  group('域 2 · 资源库（4 分区、批量分组/安全删除 + 5 秒撤销条、媒体引用与灯箱）', () {
    testWidgets('角色分组筛选、AI 共创助手扩写、批量移至分组与安全删除 + 撤销条恢复', (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(VelaApp(gateway: DemoVelariaGateway()));
      await tester.pumpAndSettle();

      // 切换至「资源库」
      await tester.tap(find.byKey(const Key('vela_nav_library')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('素材库'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_library_page')), findsOneWidget);
      expect(
        find.byKey(const Key('vela_lib_char_card_char_shen')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('vela_lib_char_card_char_bailu')),
        findsOneWidget,
      );

      // 单层分组筛选：仅看「纯文学」
      await tester.tap(find.byKey(const Key('vela_lib_group_纯文学')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_lib_char_card_char_bailu')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('vela_lib_char_card_char_shen')),
        findsNothing,
      );

      // 恢复「全部」
      await tester.tap(find.byKey(const Key('vela_lib_group_全部')));
      await tester.pumpAndSettle();

      // 唤出 AI 共创助手并填入草稿
      await tester.tap(find.byKey(const Key('vela_char_cocreator_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_ai_cocreator_sheet')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('vela_cocreator_prompt')),
        '黄铜怀表的来历',
      );
      await tester.tap(find.byKey(const Key('vela_cocreator_run')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_cocreator_apply')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_ai_cocreator_sheet')), findsNothing);

      // 进入「批量整理」模式 -> 勾选白露 -> 移至分组「雾港」-> 点击 5 秒撤销条撤销
      await tester.tap(find.byKey(const Key('vela_lib_batch_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_lib_char_card_char_bailu')));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 项'), findsOneWidget);

      await tester.tap(find.byKey(const Key('vela_lib_batch_move')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_move_group_preset_雾港')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_undo_banner')), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_undo_action')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_undo_banner')), findsNothing);

      // 批量安全删除「陆闻舟」-> 角色消失 -> 点击撤销条立即恢复
      await tester.tap(find.byKey(const Key('vela_lib_batch_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_lib_char_card_char_lu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_lib_batch_delete')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_lib_char_card_char_lu')), findsNothing);
      expect(find.byKey(const Key('vela_undo_banner')), findsOneWidget);

      await tester.tap(find.byKey(const Key('vela_undo_action')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_lib_char_card_char_lu')),
        findsOneWidget,
      );
    });

    testWidgets('世界、风格与技艺（3 字段）、图片与音频（NSFW 零解码护栏、引用关系、灯箱与跳转空间清理）', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(VelaApp(gateway: DemoVelariaGateway()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_nav_library')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('素材库'));
      await tester.pumpAndSettle();

      // 1. 世界分区
      await tester.tap(find.text(VelaL10n.library.worlds));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_lib_world_card_world_wugang')),
        findsOneWidget,
      );

      // 2. 风格与技艺分区 -> 切至 3 字段 Agent 技艺
      await tester.tap(find.text(VelaL10n.library.stylesAndSkills));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_style_card_style_rain_ink')),
        findsOneWidget,
      );
      await tester.tap(find.text(VelaL10n.library.skills));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_skill_card_skill_tide')),
        findsOneWidget,
      );
      expect(find.text('个人全局技艺，所有剧本共用'), findsOneWidget);

      // 3. 图片与音频分区（原画廊收口至此）
      await tester.tap(find.text(VelaL10n.library.media));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_media_grid')), findsOneWidget);
      expect(find.text('角色头像 · 沈清梧'), findsOneWidget);
      // 敏感图折叠态渲染 NsfwFrostedVeil
      expect(find.byKey(const Key('vela_nsfw_veil')), findsOneWidget);

      // 点击普通插画直接进全屏灯箱 LightboxCurtainView
      await tester.tap(find.byKey(const Key('vela_media_card_med_illus_1a')));
      await tester.pumpAndSettle();
      expect(find.byType(LightboxCurtainView), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_lightbox_close')));
      await tester.pumpAndSettle();
      expect(find.byType(LightboxCurtainView), findsNothing);

      // 顶部一键跳转「空间清理」-> 直接进入设置工坊 · 备份与存储
      await tester.tap(find.byKey(const Key('vela_media_storage_cleanup_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_settings_page')), findsOneWidget);
      expect(
        find.byKey(const Key('vela_settings_backup_section')),
        findsOneWidget,
      );
      await _tap(tester, find.text('回收站 · 保留 30 天'));
      expect(find.text('清空回收站'), findsOneWidget);
    });
  });
}
