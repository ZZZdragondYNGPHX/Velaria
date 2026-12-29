import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/theme.dart';
import 'package:velaria/design/design.dart';
import 'package:velaria/pages/library/scenario_files.dart';
import 'package:velaria/pages/settings/extensions_scripts_section.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/micro_frontend_bridge.dart';
import 'package:velaria/widgets/extension_slot_sheet.dart';

import 'design/test_helpers.dart';

const _id = 'ink.notes';
const _dir = '/dev/notes';

String _packPayload(String version) => jsonEncode({
  'pluginId': _id,
  'name': '墨迹',
  'version': version,
  'author': '小满',
  'description': '随手记下舞台片段',
  'updateUrl': 'https://notes.example/latest',
  'hasUi': true,
  'hookCount': 1,
  'quickActionCount': 1,
  'modelSlotCount': 0,
  'assetCount': 0,
  'totalAssetBytes': 0,
  'entryHtml': '<main/>',
  'script': 'e => ({})',
});

File _writePluginFile(Directory dir, String name, String version) {
  final file = File('${dir.path}/$name.velaplugin');
  file.writeAsStringSync(_packPayload(version));
  return file;
}

class _Files extends FileSelectorPlatform {
  XFile? selection;
  File? output;
  String? suggested;
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => selection;

  @override
  Future<String?> getDirectoryPathWithOptions(
    FileDialogOptions options,
  ) async => _dir;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    suggested = options.suggestedName;
    return FileSaveLocation(output!.path);
  }
}

class _Gateway extends DemoVelariaGateway {
  final imports = <String>[];
  final toggles = <(String, bool)>[];
  final reloads = <(String?, String)>[];
  final removals = <(String, bool)>[];
  final checks = <String>[];
  final applies = <(String, String)>[];
  final cancels = <(String, String)>[];
  Completer<void>? waiting;
  Completer<void>? inspectStarted;
  Completer<void>? inspectWaiting;
  bool forceSupersededOnCheck = false;
  PluginGroup? plugin;
  String? devDir;
  int logReads = 0;
  bool failLogs = false;
  int _tokenSeq = 0;

  @override
  Future<List<ChangeLog>> listChangeLogs({int? limit}) async {
    if (failLogs) throw const FormatException('读取失败');
    logReads++;
    return [
      ChangeLog(
        id: '$logReads',
        createdAt: 1,
        kind: sdk.ResourceKind.plugin,
        resourceId: _id,
        summary: '记录 $logReads',
        source: 'import',
      ),
    ];
  }

  @override
  Future<List<PluginGroup>> listPlugins() async => [?plugin];

  Map<String, dynamic> _decodeFile(String path) =>
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

  Future<PluginGroup> _installFromMap(Map<String, dynamic> data) async {
    final enabled = !safeMode && (plugin?.enabled ?? false);
    final version = data['version'] as String;
    final name = data['name'] as String;
    final pluginId = data['pluginId'] as String;
    plugin = PluginGroup(
      pluginId: pluginId,
      name: name,
      version: version,
      author: data['author'] as String? ?? '',
      description: data['description'] as String? ?? '',
      hasUi: data['hasUi'] as bool? ?? true,
      slot: sdk.ExtensionSlot.sidebarPage,
      extensionId: 'panel',
      hookCount: data['hookCount'] as int? ?? 1,
      hookIds: const ['hook'],
      updateUrl: data['updateUrl'] as String?,
      devDir: devDir,
      enabled: enabled,
    );
    await saveExtension(
      ExtensionPackVm(
        id: 'panel',
        pluginId: pluginId,
        name: name,
        version: version,
        updatedAt: imports.length + applies.length + reloads.length,
        entryHtml: data['entryHtml'] as String? ?? '<main/>',
        enabled: enabled,
      ),
    );
    await saveLifecycleHook(
      LifecycleHookVm(
        id: 'hook',
        pluginId: pluginId,
        name: '记录',
        transport: HookTransportVm.script,
        script: data['script'] as String? ?? 'e => ({})',
        enabled: enabled,
      ),
    );
    return plugin!;
  }

  @override
  Future<PluginPackagePreview> inspectPluginPackage(String path) async {
    inspectStarted?.complete();
    await inspectWaiting?.future;
    final data = _decodeFile(path);
    return PluginPackagePreview(
      pluginId: data['pluginId'] as String,
      name: data['name'] as String,
      version: data['version'] as String,
      description: data['description'] as String? ?? '',
      hasUi: data['hasUi'] as bool? ?? true,
      hookCount: data['hookCount'] as int? ?? 1,
      quickActionCount: data['quickActionCount'] as int? ?? 0,
      modelSlotCount: data['modelSlotCount'] as int? ?? 0,
      assetCount: data['assetCount'] as int? ?? 0,
      totalAssetBytes: data['totalAssetBytes'] as int? ?? 0,
      existingVersion:
          plugin != null && plugin!.pluginId == data['pluginId']
          ? plugin!.version
          : null,
    );
  }

  @override
  Future<PluginGroup> importPluginPackage(String path) async {
    imports.add(path);
    final data = _decodeFile(path);
    return _installFromMap(data);
  }

  @override
  Future<void> togglePlugin(String pluginId, bool enabled) async {
    toggles.add((pluginId, enabled));
    plugin = PluginGroup.fromJson({...plugin!.toJson(), 'enabled': enabled});
    await saveExtension(
      (await listExtensions()).single.copyWith(enabled: enabled),
    );
    await saveLifecycleHook(
      (await listLifecycleHooks()).single.copyWith(enabled: enabled),
    );
  }

  @override
  Future<void> uninstallPlugin(String pluginId, {bool clearKv = false}) async {
    removals.add((pluginId, clearKv));
    plugin = null;
    await deleteExtension('panel');
    await deleteLifecycleHook('hook');
  }

  @override
  Future<PluginGroup> reloadPluginFromDir(
    String? pluginId,
    String dir, {
    bool replaceExisting = false,
  }) async {
    reloads.add((pluginId, dir));
    if (plugin != null && pluginId == null && !replaceExisting) {
      throw const sdk.ApiFailure(
        sdk.ApiError(code: 'plugin.exists', message: '已安装'),
      );
    }
    devDir = dir;
    final data =
        jsonDecode(_packPayload('dev.${reloads.length}'))
            as Map<String, dynamic>;
    return _installFromMap(data);
  }

  @override
  Future<PackageExportResult> exportPluginPackage(
    String pluginId, {
    required String outputPath,
  }) async {
    final content = _packPayload(plugin!.version);
    final file = File(outputPath);
    file.writeAsStringSync(content);
    return PackageExportResult(
      path: file.path,
      assetCount: plugin!.assetCount,
      byteSize: utf8.encode(content).length,
    );
  }

  @override
  Future<PluginUpdatePreview> checkPluginUpdate(String pluginId) async {
    checks.add(pluginId);
    await waiting?.future;
    if (forceSupersededOnCheck) {
      throw const sdk.ApiFailure(
        sdk.ApiError(code: 'plugin.superseded', message: '已被新检查覆盖'),
      );
    }
    final hasUpdate = plugin!.version != '2';
    return PluginUpdatePreview(
      pluginId: pluginId,
      currentVersion: plugin!.version,
      latestVersion: '2',
      hasUpdate: hasUpdate,
      host: 'notes.example',
      description: '支持段落导出',
      stagedToken: hasUpdate ? 'token_${++_tokenSeq}' : '',
      addedHooks: const ['new'],
      removedHooks: const ['old'],
      changedHooks: const ['edit'],
      uiChanged: true,
      assetsChanged: true,
      nextUpdateUrl: 'https://new.example/latest',
    );
  }

  @override
  Future<PluginGroup> applyPluginUpdate(
    String pluginId,
    String stagedToken,
  ) async {
    applies.add((pluginId, stagedToken));
    return _installFromMap(
      jsonDecode(_packPayload('2')) as Map<String, dynamic>,
    );
  }

  @override
  Future<void> cancelPluginUpdate(String pluginId, String stagedToken) async {
    cancels.add((pluginId, stagedToken));
  }
}

Finder key(String name) => find.byKey(Key('vela_$name'));

Future<void> tap(WidgetTester t, String name) async {
  final finder = key(name);
  await Scrollable.ensureVisible(t.element(finder), alignment: 0.5);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<SettingsController> _open(
  WidgetTester t,
  _Gateway g, {
  bool safe = false,
  bool mobile = false,
}) async {
  t.view.physicalSize = mobile ? const Size(390, 844) : const Size(960, 850);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  addTearDown(g.dispose);
  await g.setSafeMode(safe);
  final shell = AppShellController(gateway: g);
  shell.selectDestination(VelaDestination.settings);
  addTearDown(shell.dispose);
  final c = SettingsController(gateway: g, shell: shell);
  c.setSection(SettingsSection.extensionsAndScripts);
  addTearDown(c.dispose);
  await c.loadAll();
  await t.pumpWidget(
    wrapVelaTestApp(
      Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (_, _) => ExtensionsScriptsSection(
            settingsController: c,
            isMobileCompact: mobile,
          ),
        ),
      ),
      theme: mobile ? VelaTheme.workshopDark : VelaTheme.workshopLight,
      reduceMotion: mobile,
    ),
  );
  await t.pumpAndSettle();
  return c;
}

_Files _files() {
  final old = FileSelectorPlatform.instance;
  final selector = _Files();
  FileSelectorPlatform.instance = selector;
  addTearDown(() => FileSelectorPlatform.instance = old);
  return selector;
}

void main() {
  testWidgets('单文件直达导入、确认卡预览、聚合卡片、安全模式、面板卸载和 KV 选择', (t) async {
    final dir = Directory.systemTemp.createTempSync('velaria-plugin-io-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final v1File = _writePluginFile(dir, 'notes_v1', '1');
    final v2File = _writePluginFile(dir, 'notes_v2', '2');

    final g = _Gateway();
    final selector = _files();
    final c = await _open(t, g, safe: true);
    expect(key('hook_add_btn'), findsNothing);
    await tap(t, 'change_logs');
    expect(find.text('记录 1'), findsOneWidget);

    // 取消文件选择不导入
    await tap(t, 'plugin_import');
    expect(g.imports, isEmpty);

    // 选择 .velaplugin -> 展示单张预览确认卡 -> 确认导入
    selector.selection = XFile(v1File.path, name: 'notes_v1.velaplugin');
    await tap(t, 'plugin_import');
    expect(key('plugin_import_preview'), findsOneWidget);
    expect(find.text('导入插件'), findsNWidgets(2));
    expect(find.text('1 个快捷动作'), findsOneWidget);
    await tap(t, 'plugin_import_confirm');
    expect(g.imports, [v1File.path]);
    expect(key('plugin_$_id'), findsOneWidget);
    expect(find.text('墨迹'), findsOneWidget);
    expect(find.textContaining('v1 · 小满'), findsOneWidget);
    for (final label in [
      '随手记下舞台片段',
      '独立扩展页',
      '1 条脚本钩子',
      '0 项资产',
      '请先关闭安全模式',
      '记录 2',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(c.shell.statusToast, contains('默认已停用'));
    expect(c.extensions.single.enabled, isFalse);
    expect(c.lifecycleHooks.single.enabled, isFalse);
    expect(key('plugin_directory'), findsNothing);
    expect(key('plugin_open_$_id'), findsNothing);
    expect(key('plugin_update_$_id'), findsNothing);
    expect(t.widget<Switch>(key('plugin_switch_$_id')).onChanged, isNull);
    await expectLater(c.togglePlugin(_id, true), throwsStateError);
    expect(g.toggles, isEmpty);
    await tap(t, 'safe_mode');
    final logReads = g.logReads;
    await tap(t, 'plugin_switch_$_id');
    expect(g.logReads, logReads);
    expect(g.toggles, [(_id, true)]);
    expect(c.lifecycleHooks.single.enabled, isTrue);
    expect(c.enabledSidebarExtensions, hasLength(1));
    void panel() {
      showExtensionSlotSheet(
        context: t.element(key('plugin_$_id')),
        settingsController: c,
        extensions: c.enabledSidebarExtensions,
      );
    }

    expect(find.text('打开面板'), findsOneWidget);
    await tap(t, 'plugin_open_$_id');
    final bridge = t
        .widget<MicroFrontendCardHost>(find.byType(MicroFrontendCardHost))
        .bridge;
    expect(bridge.getState()['pluginId'], _id);
    expect(bridge.sessionId, _id);
    for (final file in [v2File, v2File]) {
      final host = find.byType(MicroFrontendCardHost);
      final oldState = t.state(host);
      await c.importPluginPackage(file.path);
      await t.pumpAndSettle();
      expect(t.state(host), isNot(same(oldState)));
      expect(oldState.mounted, isFalse);
    }
    await c.togglePlugin(_id, false);
    await t.pumpAndSettle();
    expect(key('extension_slot_sheet'), findsNothing);
    expect(c.enabledSidebarExtensions, isEmpty);
    expect(c.lifecycleHooks.single.enabled, isFalse);
    await tap(t, 'plugin_switch_$_id');
    panel();
    await t.pumpAndSettle();
    await c.uninstallPlugin(_id);
    await t.pumpAndSettle();
    expect(key('extension_slot_sheet'), findsNothing);
    expect(g.removals, [(_id, false)]);
    await c.importPluginPackage(v1File.path);
    await t.pumpAndSettle();
    await tap(t, 'plugin_uninstall_$_id');
    await tap(t, 'plugin_clear_kv');
    await tap(t, 'plugin_uninstall_confirm');
    expect(g.removals.last, (_id, true));
    expect(c.plugins, isEmpty);
    expect(c.lifecycleHooks, isEmpty);
    expect(c.extensions, isEmpty);
    expect(key('plugin_$_id'), findsNothing);
    c.shell.dismissNotice();
  });

  testWidgets('撤销记录读取失败仍能路径式导入与直接导出 .velaplugin，重试可恢复', (t) async {
    final dir = Directory.systemTemp.createTempSync('velaria-plugin-fail-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final v1File = _writePluginFile(dir, 'notes_v1', '1');
    final selector = _files();
    final g = _Gateway()..failLogs = true;
    final c = await _open(t, g, safe: true);
    selector.selection = XFile(v1File.path, name: 'notes_v1.velaplugin');
    await tap(t, 'plugin_import');
    await tap(t, 'plugin_import_confirm');
    expect(c.shell.statusToast, contains('已导入'));
    expect(g.imports, hasLength(1));
    await tap(t, 'change_logs');
    expect(find.textContaining('读取撤销记录失败'), findsOneWidget);
    g.failLogs = false;
    await tap(t, 'change_logs');
    await tap(t, 'change_logs');
    expect(find.text('记录 1'), findsOneWidget);
    expect(find.textContaining('读取撤销记录失败'), findsNothing);
    final outFile = selector.output = File('${dir.path}/exported.velaplugin');
    await tap(t, 'plugin_export_$_id');
    expect(selector.suggested, '$_id.velaplugin');
    expect(outFile.existsSync(), isTrue);
    expect(c.shell.statusToast, '已导出插件');
    c.shell.dismissNotice();
  });

  testWidgets('同 ID 插件预览展示版本对比与覆盖升级，取消更新务必调用 cancelPluginUpdate 清理暂存', (t) async {
    final dir = Directory.systemTemp.createTempSync('velaria-plugin-upd-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final v0File = _writePluginFile(dir, 'v0', '0');
    final v1File = _writePluginFile(dir, 'v1', '1');
    final selector = _files();
    final g = _Gateway();
    final c = await _open(t, g);
    await c.importPluginPackage(v0File.path);
    await t.pumpAndSettle();

    // 选择同 ID 新版：预览展示版本对比并可取消或覆盖升级
    selector.selection = XFile(v1File.path, name: 'v1.velaplugin');
    await tap(t, 'plugin_import');
    expect(find.textContaining('已安装 v0 → v1'), findsOneWidget);
    expect(find.text('覆盖升级'), findsOneWidget);
    await tap(t, 'confirm_cancel');
    expect(c.plugins.single.version, '0');

    await tap(t, 'plugin_import');
    await tap(t, 'plugin_import_confirm');
    expect(c.plugins.single.version, '1');

    // 检查更新 -> 取消确认弹窗 -> 必须调用 cancelPluginUpdate(pluginId, stagedToken)
    await tap(t, 'plugin_update_$_id');
    expect(g.checks.single, _id);
    for (final label in [
      '1 → 2',
      'notes.example',
      '支持段落导出',
      '新增 Hook  new',
      '修改 Hook  edit',
      '移除 Hook  old',
      '界面入口有变更',
      '插件资产有变更',
      'https://new.example/latest',
    ]) {
      expect(find.textContaining(label), findsOneWidget);
    }
    expect(g.applies, isEmpty);
    await tap(t, 'confirm_cancel');
    expect(g.applies, isEmpty);
    expect(g.cancels, [(_id, 'token_1')]);

    // 再次检查更新 -> 确认升级 -> 调用 applyPluginUpdate，不取消
    await tap(t, 'plugin_update_$_id');
    expect(find.text('确认升级'), findsOneWidget);
    await tap(t, 'confirm_ok');
    expect(g.applies, [(_id, 'token_2')]);
    expect(g.cancels, hasLength(1));
    expect(c.plugins.single.version, '2');

    // 已是最新版本
    await tap(t, 'plugin_update_$_id');
    expect(c.shell.statusToast, '已是最新版本');
    expect(find.text('确认升级'), findsNothing);
    expect(g.applies, hasLength(1));
    c.shell.dismissNotice();
  });

  testWidgets('首次选择开发目录撞上相同 ID 时可取消或确认覆盖', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final dir = Directory.systemTemp.createTempSync('velaria-plugin-dev-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final v1File = _writePluginFile(dir, 'v1', '1');
    try {
      _files();
      final g = _Gateway();
      final c = await _open(t, g);
      await c.importPluginPackage(v1File.path);
      await t.pumpAndSettle();
      await tap(t, 'plugin_directory');
      await tap(t, 'confirm_cancel');
      expect(c.plugins.single.version, '1');
      await tap(t, 'plugin_directory');
      await tap(t, 'confirm_ok');
      expect(c.plugins.single.version, 'dev.3');
      c.shell.dismissNotice();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('目录加载、绑定 ID 重载、直出 .velaplugin，迟到的更新结果受安全模式拦截并清理暂存', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final selector = _files();
      final g = _Gateway();
      final c = await _open(t, g);
      await tap(t, 'plugin_directory');
      expect(find.text('本地开发'), findsOneWidget);
      await tap(t, 'plugin_reload_$_id');
      expect(g.reloads, [(null, _dir), (_id, _dir)]);
      expect(c.plugins.single.version, 'dev.2');
      final dir = Directory.systemTemp.createTempSync('velaria-plugin-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = selector.output = File('${dir.path}/test.velaplugin');
      await tap(t, 'plugin_export_$_id');
      expect(c.shell.statusToast, '已导出插件');
      expect(selector.suggested, '$_id.velaplugin');
      expect(file.readAsStringSync(), _packPayload('dev.2'));
      g.waiting = Completer<void>();
      await t.tap(key('plugin_update_$_id'));
      await t.pump();
      await c.setSafeMode(true);
      g.waiting!.complete();
      await t.pumpAndSettle();
      expect(find.text('确认升级'), findsNothing);
      expect(key('plugin_reload_$_id'), findsNothing);
      expect(c.plugins.single.version, 'dev.2');
      expect(g.cancels, [(_id, 'token_1')]);
      c.shell.dismissNotice();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Android 窄屏无开发目录，Hook 保存顺序、归属和触发时机', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final dir = Directory.systemTemp.createTempSync('velaria-plugin-mob-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final v1File = _writePluginFile(dir, 'v1', '1');
    try {
      final g = _Gateway();
      final c = await _open(t, g, mobile: true);
      await c.importPluginPackage(v1File.path);
      await t.pumpAndSettle();
      expect(key('plugin_directory'), findsNothing);
      expect(key('plugin_$_id'), findsOneWidget);
      await tap(t, 'plugins_advanced');
      await tap(t, 'hook_add_btn');
      await t.enterText(key('hook_name_field'), '流式替换');
      await t.enterText(key('hook_plugin_id_field'), _id);
      await t.enterText(key('hook_order_field'), '1.5');
      await tap(t, 'hook_event_onStreamDelta');
      expect(key('hook_transport_http'), findsNothing);
      await t.enterText(key('hook_script_field'), 'e => ({})');
      await tap(t, 'hook_save_confirm');
      expect(key('hook_save_error'), findsOneWidget);
      await t.enterText(key('hook_order_field'), '-8');
      await t.enterText(key('hook_plugin_id_field'), '.bad id');
      await tap(t, 'hook_save_confirm');
      expect(find.textContaining('插件 ID 仅支持'), findsOneWidget);
      await t.enterText(key('hook_plugin_id_field'), _id);
      await tap(t, 'hook_save_confirm');
      final h = c.lifecycleHooks.last;
      expect(h.event, HookEventVm.onStreamDelta);
      expect(h.transport, HookTransportVm.script);
      expect(h.order, -8);
      expect(h.pluginId, _id);
      await tap(t, 'hook_edit_${h.id}');
      expect(find.text('-8'), findsOneWidget);
      await tap(t, 'hook_event_onToolCall');
      expect(find.text('自定义工具调用'), findsOneWidget);
      expect(key('hook_transport_http'), findsNothing);
      await tap(t, 'hook_save_confirm');
      expect(c.lifecycleHooks.last.event, HookEventVm.onToolCall);
      expect(c.lifecycleHooks.last.transport, HookTransportVm.script);
      await tap(t, 'hook_edit_${h.id}');
      await tap(t, 'hook_event_onRecoverableError');
      expect(key('hook_transport_http'), findsOneWidget);
      await tap(t, 'hook_save_confirm');
      expect(c.lifecycleHooks.last.event, HookEventVm.onRecoverableError);
      await tap(t, 'hook_edit_${h.id}');
      await tap(t, 'hook_event_onQuickAction');
      expect(key('hook_transport_http'), findsNothing);
      await tap(t, 'hook_save_confirm');
      expect(c.lifecycleHooks.last.event, HookEventVm.onQuickAction);
      await tap(t, 'hook_edit_${h.id}');
      await tap(t, 'hook_event_beforeDirector');
      expect(find.text('导演决策前'), findsOneWidget);
      expect(find.textContaining('导演模型运行前'), findsOneWidget);
      expect(key('hook_transport_http'), findsOneWidget);
      await tap(t, 'hook_save_confirm');
      expect(c.lifecycleHooks.last.event, HookEventVm.beforeDirector);
      await tap(t, 'hook_edit_${h.id}');
      await tap(t, 'hook_event_afterDirector');
      expect(find.text('导演台本后'), findsOneWidget);
      expect(find.textContaining('导演台本产出后'), findsOneWidget);
      expect(key('hook_transport_http'), findsOneWidget);
      await tap(t, 'hook_save_confirm');
      expect(c.lifecycleHooks.last.event, HookEventVm.afterDirector);
      await tap(t, 'hook_edit_${h.id}');
      await tap(t, 'hook_event_beforeHttpBody');
      expect(find.textContaining('不含鉴权头'), findsOneWidget);
      await t.enterText(key('hook_plugin_id_field'), '');
      await tap(t, 'hook_save_confirm');
      expect(c.lifecycleHooks.last.event, HookEventVm.beforeHttpBody);
      expect(c.lifecycleHooks.last.pluginId, isNull);
      expect(c.lifecycleHooks.last.order, -8);
      c.shell.dismissNotice();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test(
    'toggling safeMode, plugins, or lifecycle hooks clears pending director preview',
    () async {
      final dir = Directory.systemTemp.createTempSync('velaria-plugin-dir-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final v1File = _writePluginFile(dir, 'v1', '1');
      final g = _Gateway();
      addTearDown(g.dispose);
      await g.setSafeMode(false);
      final shell = AppShellController(gateway: g);
      addTearDown(shell.dispose);
      final stage = StageSessionController(gateway: g, shell: shell);
      addTearDown(stage.dispose);
      final settings = SettingsController(
        gateway: g,
        shell: shell,
        stageController: stage,
      );
      addTearDown(settings.dispose);

      await settings.loadAll();
      await stage.loadSessions(openLatest: true);
      await settings.updatePolicy(
        settings.policy.copyWith(enableDirector: true),
      );
      await stage.updateToggles(enableDirector: true, directorPreview: true);
      await settings.importPluginPackage(v1File.path);

      Future<void> openPreview() async {
        await stage.requestDirectorPreview(
          action: DirectorPreviewActionKind.nextTurn,
        );
        expect(stage.pendingDirectorPreview, isNotNull);
        expect(stage.pendingDirectorPreview!.isLoading, isFalse);
      }

      // 1. 启停插件清理旧预审卡
      await openPreview();
      await settings.togglePlugin(_id, true);
      expect(stage.pendingDirectorPreview, isNull);

      // 2. 保存与删除生命周期 Hook 清理旧预审卡
      await openPreview();
      final err = await settings.saveLifecycleHook(
        const LifecycleHookVm(
          id: '',
          name: '导演前注记',
          event: HookEventVm.beforeDirector,
          transport: HookTransportVm.script,
          script: 'e => ({})',
          enabled: true,
        ),
      );
      expect(err, isNull);
      expect(stage.pendingDirectorPreview, isNull);

      final savedHookId = settings.lifecycleHooks
          .firstWhere((h) => h.name == '导演前注记')
          .id;
      await openPreview();
      await settings.deleteLifecycleHook(savedHookId);
      expect(stage.pendingDirectorPreview, isNull);

      // 3. 切换 safeMode 清理旧预审卡
      await openPreview();
      await settings.setSafeMode(true);
      expect(stage.pendingDirectorPreview, isNull);
    },
  );

  testWidgets('切页/切设置分区后不把确认框错弹到其他页，且必清理暂存与临时文件；无更新不 cancel、superseded 静默', (t) async {
    final dir = Directory.systemTemp.createTempSync('velaria-plugin-h4-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final v1File = _writePluginFile(dir, 'v1', '1');
    final v2File = _writePluginFile(dir, 'v2', '2');

    final g = _Gateway();
    final c = await _open(t, g);
    await c.importPluginPackage(v1File.path);
    await t.pumpAndSettle();

    // 1. 检查更新等待期间切去舞台，返回后不弹确认框并清理 stagedToken
    await Scrollable.ensureVisible(
      t.element(key('plugin_update_$_id')),
      alignment: 0.5,
    );
    await t.pumpAndSettle();
    g.waiting = Completer<void>();
    await t.tap(key('plugin_update_$_id'));
    await t.pump();
    c.shell.selectDestination(VelaDestination.stage);
    g.waiting!.complete();
    await t.pumpAndSettle();
    expect(find.text('确认升级'), findsNothing);
    expect(g.cancels, [(_id, 'token_1')]);
    g.waiting = null;

    // 2. 回到设置但切到别的设置分区，也不弹窗并清理 stagedToken
    c.shell.selectDestination(VelaDestination.settings);
    c.setSection(SettingsSection.extensionsAndScripts);
    await t.pumpAndSettle();
    await Scrollable.ensureVisible(
      t.element(key('plugin_update_$_id')),
      alignment: 0.5,
    );
    await t.pumpAndSettle();
    g.waiting = Completer<void>();
    await t.tap(key('plugin_update_$_id'));
    await t.pump();
    c.setSection(SettingsSection.modelsAndMedia);
    g.waiting!.complete();
    await t.pumpAndSettle();
    expect(find.text('确认升级'), findsNothing);
    expect(g.cancels, [(_id, 'token_1'), (_id, 'token_2')]);
    g.waiting = null;

    // 3. 后端返回 plugin.superseded 时静默忽略，不弹失败提示
    c.setSection(SettingsSection.extensionsAndScripts);
    c.shell.dismissNotice();
    await t.pumpAndSettle();
    g.forceSupersededOnCheck = true;
    await tap(t, 'plugin_update_$_id');
    expect(c.shell.statusToast, isNull);
    g.forceSupersededOnCheck = false;

    // 4. 后端返回 !preview.hasUpdate（stagedToken == ''）时不调用 cancelPluginUpdate
    await c.importPluginPackage(v2File.path);
    await t.pumpAndSettle();
    final cancelCountBefore = g.cancels.length;
    await tap(t, 'plugin_update_$_id');
    expect(c.shell.statusToast, '已是最新版本');
    expect(g.cancels.length, cancelCountBefore);

    // 5. Android SAF 导入预览期间切到舞台，不弹窗且 finally 清理临时文件
    final safTemp = File('${dir.path}/plugin_saf.tmp')
      ..writeAsStringSync(_packPayload('2'));
    debugForceAndroidDocumentPicker = true;
    final messenger = t.binding.defaultBinaryMessenger;
    const channel = MethodChannel('app.velaria/files');
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickDocument') {
        return {'path': safTemp.path, 'name': 'notes.velaplugin'};
      }
      return null;
    });
    addTearDown(() {
      debugForceAndroidDocumentPicker = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    await Scrollable.ensureVisible(
      t.element(key('plugin_import')),
      alignment: 0.5,
    );
    await t.pumpAndSettle();
    g.inspectStarted = Completer<void>();
    g.inspectWaiting = Completer<void>();
    await t.tap(key('plugin_import'));
    await t.pump();
    await t.runAsync(() => g.inspectStarted!.future);
    await t.pump();
    c.shell.selectDestination(VelaDestination.stage);
    g.inspectWaiting!.complete();
    await t.pump();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pumpAndSettle();
    expect(key('plugin_import_preview'), findsNothing);
    expect(safTemp.existsSync(), isFalse);
    c.shell.dismissNotice();
  });
}
