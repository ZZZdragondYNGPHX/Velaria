import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/app.dart';
import 'package:velaria/design/vela_rail_shell.dart';
import 'package:velaria/pages/library/authoring_fields.dart';
import 'package:velaria/pages/library/scenario_files.dart';
import 'package:velaria/pages/library/scenario_workspace_page.dart';
import 'package:velaria/pages/stage/backstage_drawer.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';
import 'package:velaria/widgets/extension_slot_sheet.dart';

import 'design/test_helpers.dart';

class _SpyAssetGateway extends DemoVelariaGateway {
  final List<String> readBytesIds = <String>[];

  @override
  Future<Uint8List?> readAssetBytes(String assetId) {
    readBytesIds.add(assetId);
    return super.readAssetBytes(assetId);
  }
}

class _SinglePickFiles extends FileSelectorPlatform {
  XFile? selection;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => selection;
}

class _ImportNoticeGateway extends DemoVelariaGateway {
  _ImportNoticeGateway(this.preview);
  final ScenarioPackagePreview preview;
  Completer<void>? importGate;

  @override
  Future<ScenarioPackagePreview> inspectScenarioPackage(String path) async =>
      preview;

  @override
  Future<Scenario> importScenarioPackage(
    String path, {
    ScenarioImportMode mode = ScenarioImportMode.copy,
    String? targetScenarioId,
  }) async {
    await importGate?.future;
    return putScenario(
      Scenario(
        workId: preview.workId,
        title: preview.title,
        version: preview.version,
        summary: preview.summary,
        openings: const ['深海声呐发出第一声回响。'],
      ),
    );
  }
}

void main() {
  testWidgets('安全模式门控阻止舞台与工作台挂载剧本 HTML，点击前往关闭直达扩展与脚本设置', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gw = DemoVelariaGateway();
    addTearDown(gw.dispose);
    expect(gw.safeMode, isTrue);

    await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
    await tester.pumpAndSettle();

    // 1. 舞台安全模式占位：不挂载 MicroFrontendCardHost，保留原生状态条，显示直达按钮
    expect(find.byType(MicroFrontendCardHost), findsNothing);
    expect(find.byKey(const Key('vela_tracker_hud_strip')), findsOneWidget);
    expect(find.byKey(const Key('vela_safe_mode_html_placeholder')), findsOneWidget);
    expect(find.text('互动界面已暂停'), findsOneWidget);
    expect(find.text('当前处于安全模式，仅显示原生状态条。'), findsOneWidget);

    await tester.tap(find.byKey(const Key('vela_safe_mode_open_settings_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vela_settings_extensions_section')), findsOneWidget);

    // 2. 工作台实时预览同样受安全模式门控，点击「前往关闭」原位弹窗一步关闭而不退出工作台也不丢草稿
    await tester.tap(find.byKey(const Key('vela_nav_library')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建剧本'));
    await tester.pumpAndSettle();
    expect(find.byType(ScenarioWorkspacePage), findsOneWidget);

    await tester.enterText(find.byKey(const Key('draft.title')), '未保存草稿');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('node_3')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('draft.html')),
      '<main>preview</main>',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('draft_preview')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('draft_preview')));
    await tester.pumpAndSettle();

    expect(find.byType(MicroFrontendCardHost), findsNothing);
    expect(find.byKey(const Key('vela_safe_mode_html_placeholder')), findsOneWidget);
    await tester.tap(find.byKey(const Key('vela_safe_mode_open_settings_btn')));
    await tester.pumpAndSettle();
    expect(
      find.text('关闭安全模式后即可运行剧本互动界面与扩展，是否关闭？'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('vela_confirm_ok')));
    await tester.pumpAndSettle();

    // 留在工作台且安全模式已关闭，实时预览原位挂载，草稿未丢
    expect(gw.safeMode, isFalse);
    expect(find.byType(ScenarioWorkspacePage), findsOneWidget);
    expect(find.byType(MicroFrontendCardHost), findsOneWidget);

    // 3. 试演（Sandbox）模式下开启安全模式，点击占位卡同样原位弹窗关闭、不退出试演
    await gw.setSafeMode(true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('试演草稿'));
    await tester.pumpAndSettle();
    expect(find.text('试演模式 · 退出即清理，不写入正式列表'), findsOneWidget);
    expect(find.byKey(const Key('vela_safe_mode_html_placeholder')), findsOneWidget);
    await tester.tap(find.byKey(const Key('vela_safe_mode_open_settings_btn')));
    await tester.pumpAndSettle();
    expect(
      find.text('关闭安全模式后即可运行剧本互动界面与扩展，是否关闭？'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('vela_confirm_ok')));
    await tester.pumpAndSettle();
    expect(gw.safeMode, isFalse);
    expect(find.text('试演模式 · 退出即清理，不写入正式列表'), findsOneWidget);
    expect(find.byKey(const Key('vela_safe_mode_html_placeholder')), findsNothing);
    expect(find.byKey(const Key('vela_micro_frontend_toggle')), findsOneWidget);
    await tester.tap(find.byKey(const Key('vela_micro_frontend_toggle')));
    await tester.pumpAndSettle();
    expect(find.byType(MicroFrontendCardHost), findsOneWidget);
  });

  testWidgets('安全模式下侧栏与舞台顶栏保留带锁冻结扩展入口，点击弹窗一键直达设置', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gw = DemoVelariaGateway();
    addTearDown(gw.dispose);
    await gw.saveExtension(
      const ExtensionPackVm(
        id: 'ext_sidebar',
        name: '侧栏工具',
        slot: ExtensionSlotVm.sidebarPage,
        enabled: true,
        entryHtml: '<main>side</main>',
      ),
    );
    await gw.saveExtension(
      const ExtensionPackVm(
        id: 'ext_stage',
        name: '舞台插件',
        slot: ExtensionSlotVm.stagePanel,
        enabled: true,
        entryHtml: '<main>stage</main>',
      ),
    );
    await gw.setSafeMode(true);

    await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
    await tester.pumpAndSettle();

    // 侧栏与舞台顶栏均保留冻结入口与明确 tooltip
    final railBtn = find.byKey(const Key('vela_rail_extensions_btn'));
    final stageBtn = find.byKey(const Key('vela_stage_extensions_btn'));
    expect(railBtn, findsOneWidget);
    expect(stageBtn, findsOneWidget);
    expect(find.byTooltip('安全模式已暂停扩展，点击前往设置'), findsNWidgets(2));

    // 点击舞台冻结入口 -> 弹直达引导框 -> 一键跳转至设置「扩展与脚本」
    await tester.tap(stageBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vela_safe_mode_guide_modal')), findsOneWidget);
    await tester.tap(find.byKey(const Key('vela_safe_mode_goto_settings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vela_settings_extensions_section')), findsOneWidget);
  });

  testWidgets('插件扩展抽屉支持标准 540 与宽屏切换并记住会话偏好', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gw = DemoVelariaGateway();
    await gw.setSafeMode(false);
    addTearDown(gw.dispose);
    final shell = AppShellController(gateway: gw);
    addTearDown(shell.dispose);
    final settings = SettingsController(gateway: gw, shell: shell);
    addTearDown(settings.dispose);

    const ext = ExtensionPackVm(
      id: 'ext_wide',
      name: '宽屏面板',
      slot: ExtensionSlotVm.sidebarPage,
      enabled: true,
      entryHtml: '<main>hello</main>',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showExtensionSlotSheet(
                context: ctx,
                settingsController: settings,
                extensions: const [ext],
              ),
              child: const Text('打开扩展'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开扩展'));
    await tester.pumpAndSettle();

    final toggle = find.byKey(const Key('vela_ext_sheet_width_toggle'));
    expect(toggle, findsOneWidget);
    expect(find.byTooltip('切换宽屏'), findsOneWidget);
    final standardWidth = tester
        .getSize(find.byKey(const Key('vela_extension_slot_sheet')))
        .width;
    expect(standardWidth, closeTo(540, 1));

    // 切换宽屏：min(1400 * 0.85, 1080) = 1080
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(settings.extensionSheetWide, isTrue);
    expect(find.byTooltip('切换标准宽度'), findsOneWidget);
    final wideWidth = tester
        .getSize(find.byKey(const Key('vela_extension_slot_sheet')))
        .width;
    expect(wideWidth, closeTo(1080, 1));

    // 关闭重开后仍记住宽屏偏好
    Navigator.of(tester.element(toggle)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开扩展'));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const Key('vela_extension_slot_sheet'))).width,
      closeTo(1080, 1),
    );
  });

  testWidgets('工作台贴图超过 8 张虚拟化、超过 12 张支持搜索过滤且零溢出', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gw = DemoVelariaGateway();
    addTearDown(gw.dispose);
    final assets = <ScenarioUiAsset>[
      for (var i = 0; i < 14; i++)
        ScenarioUiAsset(
          name: i == 13 ? 'boss_bg' : 'tile_$i',
          imageAssetId: (i + 1).toRadixString(16).padLeft(64, '0'),
        ),
    ];
    await gw.putScenario(
      Scenario(title: '大贴图剧本', openings: const ['开始'], uiAssets: assets),
    );

    await tester.pumpWidget(VelaApp(gateway: gw));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vela_nav_library')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('node_3')));
    await tester.pumpAndSettle();

    final listFinder = find.byKey(const Key('ui_assets_list'));
    await tester.ensureVisible(listFinder);
    await tester.pumpAndSettle();
    expect(listFinder, findsOneWidget);
    expect(tester.getSize(listFinder).height, lessThanOrEqualTo(360));
    expect(find.byKey(const Key('ui_assets_search')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('ui_assets_search')), 'boss');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('uiAssets[13].name')), findsOneWidget);
    expect(find.byKey(const Key('uiAssets[0].name')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('舞台快速配置一键直达导演席，且桌面幕后抽屉宽度跨切局记忆', (tester) async {
    tester.view.physicalSize = const Size(1360, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gw = DemoVelariaGateway();
    addTearDown(gw.dispose);
    await gw.saveNarrativePolicy(const NarrativePolicyVm(enableDirector: true));

    await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
    await tester.pumpAndSettle();

    // 打开快速配置 -> 开启本局片场导演 -> 点击「打开导演席」
    await tester.tap(find.byKey(const Key('vela_stage_config_pill')));
    await tester.pumpAndSettle();
    final directorToggle = find.byKey(const Key('vela_session_director_toggle'));
    await tester.ensureVisible(directorToggle);
    await tester.pumpAndSettle();
    await tester.tap(directorToggle);
    await tester.pumpAndSettle();

    final openDeskBtn = find.byKey(
      const Key('vela_quick_config_open_director_desk'),
    );
    expect(openDeskBtn, findsOneWidget);
    await tester.tap(openDeskBtn);
    await tester.pumpAndSettle();

    // 快速配置已关闭，幕后抽屉已展开并停在导演席 Tab
    expect(find.byKey(const Key('vela_stage_quick_config')), findsNothing);
    expect(find.byKey(const Key('vela_backstage_drawer')), findsOneWidget);
    final stageCtrl = tester
        .widget<StagePage>(find.byType(StagePage))
        .stageController;
    expect(stageCtrl.backstageTabIndex, kBackstageDirectorTabIndex);

    // 调整抽屉宽度后切回开场页再打开另一局，抽屉宽度保持记忆
    stageCtrl.setBackstageWidth(460);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const Key('vela_backstage_drawer'))).width,
      closeTo(460, 1),
    );
    await tester.tap(find.byKey(const Key('vela_stage_back_landing')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vela_recent_session_sess_bailu_1')));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const Key('vela_backstage_drawer'))).width,
      closeTo(460, 1),
    );
  });

  testWidgets('1152–1280 桌面宽区点击快速配置「打开导演席」正常以侧抽屉打开并停在导演席 Tab', (
    tester,
  ) async {
    // 窗口宽 1180 >= 1120，但扣除左侧导航栏后 StagePage 内容宽 < 1120（无法停靠）
    tester.view.physicalSize = const Size(1180, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gw = DemoVelariaGateway();
    addTearDown(gw.dispose);
    await gw.saveNarrativePolicy(const NarrativePolicyVm(enableDirector: true));

    await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('vela_stage_config_pill')));
    await tester.pumpAndSettle();
    final directorToggle = find.byKey(const Key('vela_session_director_toggle'));
    await tester.ensureVisible(directorToggle);
    await tester.pumpAndSettle();
    await tester.tap(directorToggle);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('vela_quick_config_open_director_desk')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('vela_stage_quick_config')), findsNothing);
    expect(find.byKey(const Key('vela_backstage_drawer')), findsOneWidget);
    final stageCtrl = tester
        .widget<StagePage>(find.byType(StagePage))
        .stageController;
    expect(stageCtrl.backstageTabIndex, kBackstageDirectorTabIndex);
  });

  testWidgets('工作台资产区搜索改名不丢焦点，提交失焦后再过滤，新增资产自动清筛选', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gw = DemoVelariaGateway();
    addTearDown(gw.dispose);
    final pngId = await gw.uploadAsset(kTestPngRed, 'image/png');
    final assets = <ScenarioUiAsset>[
      for (var i = 0; i < 14; i++)
        ScenarioUiAsset(
          name: i == 13 ? 'boss_bg' : 'tile_$i',
          imageAssetId: pngId,
        ),
    ];
    await gw.putScenario(
      Scenario(title: '搜索改名剧本', openings: const ['开始'], uiAssets: assets),
    );

    final prevFiles = FileSelectorPlatform.instance;
    final files = _SinglePickFiles();
    FileSelectorPlatform.instance = files;
    addTearDown(() => FileSelectorPlatform.instance = prevFiles);

    await tester.pumpWidget(VelaApp(gateway: gw));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vela_nav_library')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('node_3')));
    await tester.pumpAndSettle();

    final searchField = find.byKey(const Key('ui_assets_search'));
    await tester.ensureVisible(searchField);
    await tester.pumpAndSettle();
    await tester.enterText(searchField, 'boss');
    await tester.pumpAndSettle();

    final targetField = find.byKey(const Key('uiAssets[13].name'));
    expect(targetField, findsOneWidget);

    // 聚焦编辑并改为不再匹配筛选词的名称，仍保持可见不失焦
    await tester.tap(targetField);
    await tester.pumpAndSettle();
    await tester.enterText(targetField, 'hero_bg');
    await tester.pumpAndSettle();
    expect(targetField, findsOneWidget);
    expect(
      tester.widget<TextField>(targetField).controller!.text,
      'hero_bg',
    );

    // 提交/失焦后按原筛选词重新过滤隐藏
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(targetField, findsNothing);

    // 新增资产自动清空筛选词并展示新行
    files.selection = XFile.fromData(kTestPngRed, path: 'new_item.png');
    await tester.tap(find.text('上传贴图'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(searchField).controller!.text,
      isEmpty,
    );
    expect(find.text('界面贴图资产（15）'), findsOneWidget);
  });

  testWidgets('工作台非位图资产（音频/JSON/SVG）绝不走图片解码，仅位图渲染 AssetPortrait', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gw = _SpyAssetGateway();
    addTearDown(gw.dispose);
    final pngId = await gw.uploadAsset(kTestPngRed, 'image/png');
    final flacId = await gw.uploadAsset(
      Uint8List.fromList([0x66, 0x4C, 0x61, 0x43, 1, 2, 3, 4]),
      'audio/flac',
    );
    final jsonId = await gw.uploadAsset(
      Uint8List.fromList(utf8.encode('{"k":1}')),
      'application/json',
    );
    final svgId = await gw.uploadAsset(
      Uint8List.fromList(utf8.encode('<svg/>')),
      'image/svg+xml',
    );
    await gw.putScenario(
      Scenario(
        title: '混合资产剧本',
        openings: const ['开始'],
        uiAssets: [
          ScenarioUiAsset(name: 'cover_png', imageAssetId: pngId),
          ScenarioUiAsset(name: 'bgm_flac', imageAssetId: flacId),
          ScenarioUiAsset(name: 'cfg_json', imageAssetId: jsonId),
          ScenarioUiAsset(name: 'icon_svg', imageAssetId: svgId),
        ],
      ),
    );

    await tester.pumpWidget(VelaApp(gateway: gw));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vela_nav_library')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('node_3')));
    await tester.pumpAndSettle();

    expect(find.byType(AssetPortrait), findsOneWidget);
    expect(find.byKey(Key('ui_asset_non_bitmap_$flacId')), findsOneWidget);
    expect(find.byKey(Key('ui_asset_non_bitmap_$jsonId')), findsOneWidget);
    expect(find.byKey(Key('ui_asset_non_bitmap_$svgId')), findsOneWidget);
    expect(find.text('FLAC'), findsOneWidget);
    expect(find.text('JSON'), findsOneWidget);
    expect(find.text('SVG'), findsOneWidget);

    expect(gw.readBytesIds, contains(pngId));
    expect(gw.readBytesIds, isNot(contains(flacId)));
    expect(gw.readBytesIds, isNot(contains(jsonId)));
    expect(gw.readBytesIds, isNot(contains(svgId)));
  });

  test('Android SAF pickDocument 按原始文件名校验后缀，不匹配时立即清理临时文件', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = Directory.systemTemp.createTempSync('velaria-saf-pick-');
    addTearDown(() => dir.deleteSync(recursive: true));

    final validTemp = File('${dir.path}/cache_123.tmp')..writeAsBytesSync([1, 2]);
    final invalidTemp = File('${dir.path}/cache_456.tmp')..writeAsBytesSync([3, 4]);
    var nextResp = <String, dynamic>{
      'path': validTemp.path,
      'name': 'story.vela',
    };

    const channel = MethodChannel('app.velaria/files');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickDocument') {
        expect(call.arguments, {'maxBytes': 300 * 1024 * 1024});
        return nextResp;
      }
      return null;
    });
    debugForceAndroidDocumentPicker = true;
    addTearDown(() {
      debugForceAndroidDocumentPicker = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    final picked = await pickScenarioPackagePath();
    expect(picked, isNotNull);
    expect(picked!.path, validTemp.path);
    await picked.cleanup?.call();
    expect(validTemp.existsSync(), isFalse);

    nextResp = {'path': invalidTemp.path, 'name': 'wrong.zip'};
    await expectLater(
      pickScenarioPackagePath(),
      throwsA(isA<FormatException>()),
    );
    expect(invalidTemp.existsSync(), isFalse);
  });

  testWidgets('导入剧本成功提示条自动消失，点击立即登台或切入舞台后立即关闭且绝不遮挡舞台输入区与发送按钮', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('velaria-import-snack-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final packFile = File('${dir.path}/sub.vela')..writeAsBytesSync([1, 2, 3]);

    final prevFiles = FileSelectorPlatform.instance;
    final files = _SinglePickFiles()
      ..selection = XFile(packFile.path, name: 'sub.vela');
    FileSelectorPlatform.instance = files;
    addTearDown(() => FileSelectorPlatform.instance = prevFiles);

    final gw = _ImportNoticeGateway(
      const ScenarioPackagePreview(
        title: '深海潜艇',
        workId: 'sub_notice_test',
        version: '1.0.0',
        summary: '用于验证导入轻提示自动消失与切入舞台零遮挡。',
      ),
    );
    addTearDown(gw.dispose);

    await tester.pumpWidget(VelaApp(gateway: gw));
    await tester.pumpAndSettle();

    Future<void> importOnce() async {
      await tester.tap(find.byKey(const Key('vela_nav_library')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入 .vela'));
      await tester.pumpAndSettle();
      final confirmBtn = find.byKey(const Key('scenario_import_confirm'));
      if (confirmBtn.evaluate().isNotEmpty) {
        await tester.tap(confirmBtn);
      } else {
        await tester.tap(find.byKey(const Key('scenario_import_copy')));
      }
      await tester.pumpAndSettle();
      if (gw.importGate == null) {
        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.text('已导入「深海潜艇」'), findsOneWidget);
      }
    }

    // 1. 导入成功后提示条不再永久悬停，约 5 秒自动消失
    await importOnce();
    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.persist, isFalse);
    expect(snackBar.duration, const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    // 2. 再次导入并点击提示条的「立即登台」-> 提示条立即关闭，登台进入舞台后输入框与发送按钮完全可见可点
    await importOnce();
    await tester.tap(find.widgetWithText(SnackBarAction, '立即登台'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    await tester.tap(find.text('登台'));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    final inputField = find.byKey(const Key('vela_stage_input_field'));
    final sendBtn = find.byKey(const Key('vela_stage_send_btn'));
    expect(inputField, findsOneWidget);
    expect(sendBtn, findsOneWidget);
    await tester.enterText(inputField, '检查声呐读数');
    await tester.pumpAndSettle();
    await tester.tap(sendBtn);
    await tester.pumpAndSettle();
    expect(find.text('检查声呐读数', findRichText: true), findsOneWidget);

    // 3. 切回资源库再次导入，直接通过左侧导航切入舞台 -> 提示条同样立即清除，不遮挡底部输入区
    await importOnce();
    await tester.tap(find.byKey(const Key('vela_nav_stage')));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(inputField.hitTestable(), findsOneWidget);
    expect(sendBtn.hitTestable(), findsOneWidget);

    // 等待导入时切走，已保活的剧本页不能清空新分区筛选或显示旧提示。
    gw.importGate = Completer<void>();
    await importOnce();
    final page = tester.widget<StagePage>(
      find.byType(StagePage, skipOffstage: false),
    );
    final lib = page.libraryController;
    page.shellController.selectDestination(VelaDestination.stage);
    await tester.pumpAndSettle();
    lib.setGroup('侦探');
    lib.setSearchQuery('密室');
    gw.importGate!.complete();
    await tester.pumpAndSettle();
    expect(lib.selectedGroup, '侦探');
    expect(lib.searchQuery, '密室');
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('立即登台'), findsNothing);
  });
}
