import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/app.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/design/vela_controls.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';

class _RemoteCacheGateway extends DemoVelariaGateway {
  _RemoteCacheGateway(this._stats);
  RemoteMediaCacheStats _stats;
  bool failStats = false;
  int loadStatsCalls = 0;
  int clearCalls = 0;

  @override
  Future<RemoteMediaCacheStats> loadRemoteMediaCacheStats() async {
    loadStatsCalls++;
    if (failStats) throw StateError('cache dir unreadable');
    return _stats;
  }

  @override
  Future<RemoteMediaCacheStats> clearRemoteMediaCache() async {
    clearCalls++;
    final cleared = _stats;
    _stats = const RemoteMediaCacheStats(fileCount: 0, totalBytes: 0);
    return cleared;
  }
}

void main() {
  group('域 3 · 设置工坊（真工坊材质分化、模型预设、阅读外观、安全 GC、加密备份与 WebDAV）', () {
    testWidgets('进入设置自动呈现石膏工坊材质，支持一键添加 LLM 预设与角色标记', (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(VelaApp(gateway: DemoVelariaGateway()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vela_settings_page')), findsOneWidget);
      expect(find.byKey(const Key('vela_settings_models_section')), findsOneWidget);

      // 确认处于浅色石膏工坊材质
      final settingsCtx = tester.element(
        find.byKey(const Key('vela_settings_models_section')),
      );
      expect(VelaTheme.of(settingsCtx).kind, VelaMaterialKind.workshopLight);
      expect(VelaTheme.of(settingsCtx).canvas, const Color(0xFFECEAE5));

      // 点击 Gemini 一键预设并保存
      await tester.tap(find.byKey(const Key('vela_llm_preset_gemini')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('vela_provider_save_confirm')));
      await tester.tap(find.byKey(const Key('vela_provider_save_confirm')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Gemini · gemini-2.5-pro'), findsOneWidget);
    });

    testWidgets('叙事与视角开关 + 外观切换暗场剧幕（工坊同步切入黑曜石暗底）', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(VelaApp(gateway: DemoVelariaGateway()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();

      // 1. 叙事与视角
      await tester.tap(
        find.byKey(const Key('vela_settings_tab_memoryAndNarrative')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_settings_memory_section')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('vela_policy_director')), findsNothing);
      await tester.tap(find.text('前往管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_policy_director')));
      await tester.pumpAndSettle();

      // 2. 外观与阅读 -> 切至暗场剧幕
      await tester.tap(
        find.byKey(const Key('vela_settings_tab_appearanceAndReading')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('vela_settings_appearance_section')),
        findsOneWidget,
      );
      await tester.tap(find.text(VelaL10n.workshop.darkCurtain));
      await tester.pumpAndSettle();

      final darkCtx = tester.element(
        find.byKey(const Key('vela_settings_appearance_section')),
      );
      expect(VelaTheme.of(darkCtx).kind, VelaMaterialKind.workshopDark);
      expect(VelaTheme.of(darkCtx).canvas, const Color(0xFF0E1015));
    });

    testWidgets('备份与存储：一键安全 GC、口令端到端加密校验与导出、WebDAV 云端快照上传与恢复', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(VelaApp(gateway: DemoVelariaGateway()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('vela_settings_tab_backupAndStorage')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_settings_backup_section')), findsOneWidget);

      // 1. 一键安全 GC 清理可回收缓存（先确认再清理）
      expect(find.textContaining('31.0 MB'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_storage_gc_btn')));
      await tester.pumpAndSettle();
      expect(find.text('一键安全清理？'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_confirm_ok')));
      await tester.pumpAndSettle();
      expect(find.textContaining('可回收缓存 0 B'), findsOneWidget);

      // 2. 端到端加密全量备份口令校验 -> 失败提示 -> 合法口令导出成功
      await tester.enterText(
        find.byKey(const Key('vela_backup_passphrase_field')),
        '123',
      );
      await tester.tap(find.byKey(const Key('vela_backup_encrypted_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_backup_encrypt_error')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('vela_backup_passphrase_field')),
        'vela-secret-2026',
      );
      await tester.enterText(
        find.byKey(const Key('vela_backup_passphrase_confirm')),
        'vela-secret-2026',
      );
      await tester.tap(find.byKey(const Key('vela_backup_encrypted_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_backup_encrypt_error')), findsNothing);
      expect(find.textContaining('.vela.enc'), findsWidgets);

      // 3. 展开 WebDAV 折叠区 -> 上传新云端加密快照 -> 点击恢复
      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_webdav_toggle')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_webdav_toggle')));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_webdav_upload_btn')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_webdav_upload_btn')));
      await tester.pumpAndSettle();
      expect(find.text('velaria-cloud-now.vela.enc'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const Key('vela_webdav_restore_snap_1')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_webdav_restore_snap_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_confirm_ok')));
      await tester.pumpAndSettle();
      expect(find.textContaining('velaria-20261224-full.vela.enc'), findsWidgets);
    });

    testWidgets('备份与存储：远程图床缓存按需加载、清缓存返回删除量后刷新为真实剩余 0 项、失败显暂不可用', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gateway = _RemoteCacheGateway(
        const RemoteMediaCacheStats(
          fileCount: 12,
          totalBytes: 1887437,
        ),
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(VelaApp(gateway: gateway));
      await tester.pumpAndSettle();

      // 启动阶段绝不扫描远程图床缓存目录
      expect(gateway.loadStatsCalls, 0);

      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();
      expect(gateway.loadStatsCalls, 0);

      await tester.tap(
        find.byKey(const Key('vela_settings_tab_backupAndStorage')),
      );
      await tester.pumpAndSettle();

      // 进入「备份与存储」后按需加载
      expect(gateway.loadStatsCalls, 1);
      expect(find.byKey(const Key('vela_remote_media_cache_row')), findsOneWidget);
      expect(find.text('远程图床缓存'), findsOneWidget);
      expect(
        find.byKey(const Key('vela_remote_media_cache_stats')),
        findsOneWidget,
      );
      expect(find.text('12 项 · 1.8 MB'), findsOneWidget);

      final clearBtnFinder = find.byKey(
        const Key('vela_remote_media_cache_clear_btn'),
      );
      expect(tester.widget<VelaPillButton>(clearBtnFinder).onPressed, isNotNull);

      // 一键清理：后端返回本次删除量 (12, 1.8 MB)，提示释放量，界面立即刷新为真实剩余 0 项并禁用按钮
      await tester.tap(clearBtnFinder);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(gateway.clearCalls, 1);
      expect(gateway.loadStatsCalls, 2);
      expect(find.text('已清理 12 项（释放 1.8 MB）'), findsOneWidget);
      expect(find.text('0 项'), findsOneWidget);
      expect(tester.widget<VelaPillButton>(clearBtnFinder).onPressed, isNull);

      // IndexedStack 保活跨域往返：切去舞台加载新图床资源后再回设置，自动刷新最新统计
      gateway._stats = const RemoteMediaCacheStats(
        fileCount: 3,
        totalBytes: 512 * 1024,
      );
      await tester.tap(find.byKey(const Key('vela_nav_stage')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();

      expect(gateway.loadStatsCalls, 3);
      expect(
        find.text('3 项 · ${StorageStatsVm.formatBytes(512 * 1024)}'),
        findsOneWidget,
      );
      expect(tester.widget<VelaPillButton>(clearBtnFinder).onPressed, isNotNull);

      // 统计查询失败时明确显示「暂不可用」而非误导性的 0 项
      gateway.failStats = true;
      await tester.tap(
        find.byKey(const Key('vela_settings_tab_modelsAndMedia')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('vela_settings_tab_backupAndStorage')),
      );
      await tester.pumpAndSettle();

      expect(find.text('暂不可用'), findsOneWidget);
      expect(tester.widget<VelaPillButton>(clearBtnFinder).onPressed, isNull);
    });
  });
}
