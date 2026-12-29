import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/pages/settings/settings_page.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';

class _Gateway extends DemoVelariaGateway {
  final events = StreamController<GatewayBackgroundEvent>.broadcast();
  @override
  Stream<GatewayBackgroundEvent> get backgroundEvents => events.stream;
  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }

  int actors = 0, sessions = 0, stages = 0, webDav = 0;
  @override
  Future<List<CharacterVm>> listCharacters() {
    actors++;
    return super.listCharacters();
  }

  @override
  Future<List<SessionSummaryVm>> listSessions() {
    sessions++;
    return super.listSessions();
  }

  @override
  Future<StageStateVm> loadSession(String sessionId) {
    stages++;
    return super.loadSession(sessionId);
  }

  @override
  Future<WebDavConfigVm> loadWebDavConfig({bool includeSnapshots = true}) {
    if (includeSnapshots) webDav++;
    return super.loadWebDavConfig(includeSnapshots: includeSnapshots);
  }

  final changes = [
    for (final id in ['a', 'b'])
      ChangeLog(
        createdAt: 123456,
        id: id,
        kind: sdk.ResourceKind.character,
        resourceId: id,
        source: 'put',
        summary: '记录 $id',
      ),
  ];
  final calls = <String>[];
  bool hosting = false;
  @override
  Future<List<ChangeLog>> listChangeLogs({int? limit}) async =>
      changes.take(limit ?? 100).toList();
  @override
  Future<void> undoChangeLog(String id, {bool force = false}) async {
    calls.add('$id/$force');
    if (id == 'b' && !force) {
      throw const sdk.ApiFailure(
        sdk.ApiError(code: 'undo.conflict', message: '内容已更改'),
      );
    }
    changes.removeWhere((item) => item.id == id);
  }

  @override
  Future<LanSyncHostStatus> startLanSyncHost({
    String? deviceName,
    int? port,
  }) async {
    hosting = true;
    return getLanSyncStatus();
  }

  @override
  Future<LanSyncHostStatus> getLanSyncStatus() async {
    if (!hosting) return super.getLanSyncStatus();
    return LanSyncHostStatus(
      active: true,
      addresses: const ['192.168.1.5', '172.17.0.1'],
      attemptsRemaining: 3,
      deviceName: '本机',
      port: 4381,
      pairingCode: '001234',
      expiresAt: DateTime.now().millisecondsSinceEpoch + 120000,
    );
  }

  @override
  Future<void> stopLanSyncHost() async {
    hosting = false;
  }

  @override
  Future<List<LanSyncPeer>> discoverLanSyncPeers({int? timeoutMs}) async =>
      const [LanSyncPeer(address: '192.168.1.8', deviceName: '书房', port: 5678)];

  @override
  Future<LanSyncSummary> runLanSync({
    required String address,
    required String pairingCode,
    required LanSyncDirection direction,
  }) async {
    calls.add('$address/$pairingCode/${direction.name}');
    return LanSyncSummary(
      conflictBranches: const ['sync-书房-1'],
      direction: direction,
      peerName: '书房',
      pulledSessions: 1,
      pushedSessions: 0,
      transferredAssets: 2,
      transferredBytes: 350,
      updatedResources: 3,
    );
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _key(String key) => find.byKey(Key(key));
Future<_Gateway> _settings(
  WidgetTester tester,
  String tab, {
  bool mobile = false,
}) async {
  tester.view.physicalSize = mobile
      ? const Size(390, 844)
      : const Size(1280, 920);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final gateway = _Gateway();
  addTearDown(gateway.dispose);
  await gateway.setSafeMode(false);
  await tester.pumpWidget(
    VelaApp(gateway: gateway, openLatestOnStart: tab == 'modelsAndMedia'),
  );
  await tester.pumpAndSettle();
  await _tap(tester, _key('vela_nav_settings'));
  await _tap(tester, _key('vela_settings_tab_$tab'));
  return gateway;
}

void main() {
  for (final skill in [false, true]) {
    testWidgets('同步删除正在编辑的${skill ? "技艺" : "风格"}后保留草稿并允许保存', (tester) async {
      final gateway = await _settings(tester, 'extensionsAndScripts');
      await _tap(tester, _key('vela_nav_library'));
      await _tap(tester, find.text('素材库'));
      await _tap(tester, find.text(VelaL10n.library.stylesAndSkills));
      if (skill) await _tap(tester, find.text(VelaL10n.library.skills));
      final field = find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            w.decoration?.labelText == (skill ? '名称' : '风格名称'),
      );
      await tester.enterText(field, '尚未保存的草稿');
      final controller = tester.widget<TextField>(field).controller;
      final id = skill
          ? (await gateway.listSkills()).first.id
          : (await gateway.listStyles()).first.id;
      if (skill) {
        await gateway.deleteSkills([id]);
      } else {
        await gateway.deleteStyles([id]);
      }
      gateway.events.add(const GatewayBackgroundEvent(kind: 'synced'));
      await tester.pumpAndSettle();
      final kind = skill ? 'skill' : 'style';
      expect(_key('vela_${kind}_card_$id'), findsNothing);
      expect(tester.widget<TextField>(field).controller, same(controller));
      expect(controller!.text, '尚未保存的草稿');
      await _tap(tester, _key('vela_${kind}_save_btn'));
      final saved = skill
          ? (await gateway.listSkills()).first.name
          : (await gateway.listStyles()).first.name;
      expect(saved, '尚未保存的草稿');
    });
  }

  testWidgets('内置 JS 脚本默认两秒，可保存后再次编辑', (tester) async {
    final gateway = await _settings(tester, 'extensionsAndScripts');
    await _tap(tester, _key('vela_plugins_advanced'));
    await _tap(tester, _key('vela_hook_add_btn'));
    await tester.enterText(_key('vela_hook_name_field'), '脚本 A');
    await _tap(tester, _key('vela_hook_transport_script'));
    expect(
      find.text('function handle(event, api) { return {}; }'),
      findsOneWidget,
    );
    const code = 'function handle() { return {text:"ok"}; }';
    await tester.enterText(_key('vela_hook_script_field'), code);
    await _tap(tester, _key('vela_hook_save_confirm'));
    final hook = (await gateway.listLifecycleHooks()).single;
    expect(hook.transport, HookTransportVm.script);
    expect(hook.timeoutMs, 2000);
    expect(hook.script, code);
    await _tap(tester, _key('vela_hook_edit_${hook.id}'));
    expect(find.text(code), findsOneWidget);
    await tester.enterText(_key('vela_hook_timeout_field'), '5001');
    await _tap(tester, _key('vela_hook_save_confirm'));
    expect(_key('vela_hook_save_error'), findsOneWidget);
  });

  testWidgets('撤销按三路校验，取消冲突不改数据，确认后强制还原', (tester) async {
    final gateway = await _settings(tester, 'extensionsAndScripts');
    await _tap(tester, _key('vela_change_logs'));
    final before = (gateway.actors, gateway.webDav, gateway.sessions);
    await _tap(tester, _key('vela_undo_a'));
    expect(
      (gateway.actors, gateway.webDav, gateway.sessions),
      (before.$1 + 1, before.$2, before.$3),
    );
    expect(find.text('记录 a'), findsNothing);
    await _tap(tester, _key('vela_undo_b'));
    await _tap(tester, find.text('取消'));
    expect(gateway.changes, hasLength(1));
    await _tap(tester, _key('vela_undo_b'));
    await _tap(tester, find.text('强制还原'));
    expect(gateway.calls, ['a/false', 'b/false', 'b/false', 'b/true']);
    expect(find.text('暂无记录'), findsOneWidget);
  });

  testWidgets('只收到入库事件也刷新外观、资源和活动舞台，保留输入中的媒体设置', (tester) async {
    final gateway = await _settings(tester, 'modelsAndMedia');
    await tester.scrollUntilVisible(
      _key('vela_media_settings_toggle'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await _tap(tester, _key('vela_media_settings_toggle'));
    await tester.enterText(_key('vela_ms_context_msgs'), '17');
    final before = (
      gateway.actors,
      gateway.sessions,
      gateway.stages,
      gateway.webDav,
    );
    await gateway.saveAppearance(const ReadingAppearanceVm(isDark: true));
    await gateway.saveMediaSettings(
      const MediaSettingsVm(contextPreviousMessages: 9),
    );
    gateway.events.add(const GatewayBackgroundEvent(kind: 'synced'));
    await tester.pumpAndSettle();
    final page = tester.widget<SettingsPage>(find.byType(SettingsPage));
    expect(page.shellController.appearance.isDark, isTrue);
    expect(page.settingsController.mediaSettings.contextPreviousMessages, 9);
    expect(find.text('17'), findsOneWidget);
    expect(gateway.actors, greaterThan(before.$1));
    expect(gateway.sessions, greaterThan(before.$2));
    expect(gateway.stages, greaterThan(before.$3));
    expect(gateway.webDav, before.$4);
  });

  testWidgets('可依次展开全部 100 条撤销记录', (tester) async {
    final gateway = await _settings(tester, 'extensionsAndScripts');
    for (var n = 3; n <= 100; n++) {
      gateway.changes.add(
        ChangeLog(
          createdAt: 1,
          id: '$n',
          kind: sdk.ResourceKind.character,
          resourceId: '$n',
          source: 'put',
          summary: '记录 $n',
        ),
      );
    }
    await _tap(tester, _key('vela_change_logs'));
    for (var n = 20; n < 100; n += 20) {
      expect(find.text('记录 $n'), findsOneWidget);
      expect(find.text('记录 100'), findsNothing);
      await _tap(tester, _key('vela_change_logs_more'));
    }
    expect(find.text('记录 100'), findsOneWidget);
    expect(_key('vela_change_logs_more'), findsNothing);
  });

  for (final mobile in [false, true]) {
    testWidgets('局域网接收、扫描、方向与摘要 mobile=$mobile', (tester) async {
      final gateway = await _settings(
        tester,
        'backupAndStorage',
        mobile: mobile,
      );
      await tester.dragUntilVisible(
        _key('vela_lan_toggle'),
        _key('vela_settings_backup_section'),
        const Offset(0, -220),
      );
      await _tap(tester, _key('vela_lan_toggle'));
      expect(find.text('001234'), findsOneWidget);
      expect(find.text('192.168.1.5:4381'), findsOneWidget);
      expect(find.byTooltip('复制地址'), findsOneWidget);
      await _tap(tester, find.text('其他地址（1）'));
      expect(find.text('172.17.0.1:4381'), findsOneWidget);
      await _tap(tester, _key('vela_lan_toggle'));
      expect(find.text('001234'), findsNothing);
      await _tap(tester, _key('vela_lan_scan'));
      await _tap(tester, find.text('书房'));
      expect(find.text('192.168.1.8:5678'), findsNWidgets(2));
      await tester.enterText(_key('vela_lan_code'), '00a3456');
      await _tap(tester, find.text('仅拉取'));
      await _tap(tester, _key('vela_lan_run'));
      expect(gateway.calls, ['192.168.1.8:5678/003456/pull']);
      expect(find.textContaining('拉取 1 局'), findsOneWidget);
      expect(find.textContaining('新增资产 2 个'), findsOneWidget);
      expect(find.textContaining('sync-书房-1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
