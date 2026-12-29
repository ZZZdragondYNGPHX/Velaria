import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/pages/settings/settings_page.dart';
import 'package:velaria/state/llm_endpoint_preview.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/state/velaria_backend.dart';

import 'native_library.dart';

void main() {
  Future<void> openModelsSection(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('vela_nav_settings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vela_settings_models_section')), findsOneWidget);
  }

  Future<void> openBackupSection(
    WidgetTester tester, {
    bool isMobile = false,
  }) async {
    await tester.tap(find.byKey(const Key('vela_nav_settings')));
    await tester.pumpAndSettle();
    final tab = find.byKey(const Key('vela_settings_tab_backupAndStorage'));
    if (isMobile) {
      await tester.ensureVisible(tab);
    }
    await tester.tap(tab);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vela_settings_backup_section')), findsOneWidget);
  }

  group('Wave 11B · API 预设复制、Model 拉取与 GitHub Releases 更新检查', () {
    testWidgets('模型方案卡片点「复制」生成非默认副本、保留密钥状态并立即打开副本编辑抽屉', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = DemoVelariaGateway();
      final source = (await gw.listProviders())
          .where((p) => p.kind == ProviderKind.llm)
          .first;
      expect(source.hasApiKey, isTrue);
      expect(source.isDefault, isTrue);

      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();
      await openModelsSection(tester);

      final dupBtn = find.byKey(Key('vela_llm_profile_duplicate_${source.id}'));
      expect(dupBtn, findsOneWidget);
      await tester.tap(dupBtn);
      await tester.pumpAndSettle();

      // 副本已生成且立即打开编辑抽屉，默认用途为空且保留已存密钥提示
      final providersAfterDup = (await gw.listProviders())
          .where((p) => p.kind == ProviderKind.llm)
          .toList();
      final copy = providersAfterDup.firstWhere(
        (p) => p.id != source.id && p.name == '${source.name}（副本）',
      );
      expect(copy.hasApiKey, isTrue);
      expect(copy.isDefault, isFalse);
      expect(find.text('已复制「${copy.name}」'), findsOneWidget);
      expect(find.byKey(const Key('vela_provider_name_input')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('vela_provider_name_input')))
            .controller!
            .text,
        copy.name,
      );
      expect(find.text('API 密钥（已保存，留空不改）'), findsOneWidget);

      // 直接在副本编辑器中改名与切换模型并保存
      await tester.enterText(
        find.byKey(const Key('vela_provider_name_input')),
        '备用推理方案',
      );
      await tester.enterText(
        find.byKey(const Key('vela_provider_model_input')),
        'gpt-4.1-mini',
      );
      await tester.ensureVisible(
        find.byKey(const Key('vela_provider_save_confirm')),
      );
      await tester.tap(find.byKey(const Key('vela_provider_save_confirm')));
      await tester.pumpAndSettle();

      final latest = (await gw.listProviders())
          .where((p) => p.kind == ProviderKind.llm)
          .toList();
      final updatedCopy = latest.firstWhere((p) => p.id == copy.id);
      expect(updatedCopy.name, '备用推理方案');
      expect(updatedCopy.modelId, 'gpt-4.1-mini');
      expect(updatedCopy.hasApiKey, isTrue);
      expect(updatedCopy.isDefault, isFalse);
      // 原方案默认正文状态保持不变
      final originalStillDefault = latest.firstWhere((p) => p.id == source.id);
      expect(originalStillDefault.isDefault, isTrue);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('编辑器点「拉取模型」透传草稿参数、搜索筛选回填、空列表与失败保留手填内容', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final calls = <Map<String, Object?>>[];
      var mode = 'success';
      final gw = DemoVelariaGateway(
        onListProviderModels: ({
          required LlmBackendKindVm backend,
          required String baseUrl,
          String? profileId,
          String? apiKey,
          required Map<String, String> extraHeaders,
        }) async {
          calls.add(<String, Object?>{
            'backend': backend,
            'baseUrl': baseUrl,
            'profileId': profileId,
            'apiKey': apiKey,
            'extraHeaders': Map<String, String>.from(extraHeaders),
          });
          return switch (mode) {
            'empty' => const <ProviderModelOptionVm>[],
            'error' => throw const FormatException('401 鉴权失败，请检查密钥'),
            _ => const <ProviderModelOptionVm>[
              ProviderModelOptionVm(id: 'gpt-4.1', label: 'GPT-4.1 Flagship'),
              ProviderModelOptionVm(
                id: 'claude-sonnet-4-5',
                label: 'Claude Sonnet 4.5',
              ),
              ProviderModelOptionVm(
                id: 'deepseek-reasoner',
                label: 'DeepSeek R1',
              ),
            ],
          };
        },
      );

      // 先保存一个含脱敏鉴权头的已存方案，验证编辑态保留 [redacted]
      final savedWithHeader = await gw.saveProvider(
        const ProviderVm(
          id: 'llm_header_probe',
          kind: ProviderKind.llm,
          name: '带鉴权头方案',
          presetKey: 'open_ai_compat',
          endpoint: 'https://relay.example.com/v1',
          modelId: 'gpt-4.1',
          hasApiKey: true,
          apiKeyMask: '系统凭据已存',
          extraHeaders: <String, String>{
            'Authorization': savedAuthHeader,
            'X-Title': 'Velaria',
          },
        ),
      );

      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();
      await openModelsSection(tester);

      // 1. 打开已保存方案，修改未保存的草稿 URL 与 Key，点击拉取模型
      final editBtn = find.byKey(Key('vela_llm_edit_${savedWithHeader.id}'));
      final modelsScrollable = find
          .descendant(
            of: find.byKey(const Key('vela_settings_models_section')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        editBtn,
        200,
        scrollable: modelsScrollable,
      );
      await tester.tap(editBtn);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('vela_provider_endpoint_input')),
        'https://draft-proxy.example.com/v1',
      );
      await tester.enterText(
        find.byKey(const Key('vela_provider_key_input')),
        'sk-draft-unsaved-key',
      );
      await tester.tap(find.byKey(const Key('vela_llm_fetch_models_btn')));
      await tester.pumpAndSettle();

      expect(calls, hasLength(1));
      expect(calls.single['backend'], LlmBackendKindVm.openAiCompat);
      expect(calls.single['baseUrl'], 'https://draft-proxy.example.com/v1');
      expect(calls.single['profileId'], savedWithHeader.id);
      expect(calls.single['apiKey'], 'sk-draft-unsaved-key');
      expect(calls.single['extraHeaders'], <String, String>{
        'Authorization': savedAuthHeader,
        'X-Title': 'Velaria',
      });

      // 模型选择器已打开，当前模型高亮，支持按 id / label 不区分大小写筛选
      expect(find.byKey(const Key('vela_provider_model_picker')), findsOneWidget);
      expect(find.text('当前'), findsOneWidget);
      expect(find.text('共 3 个模型'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('vela_provider_model_search')),
        'R1',
      );
      await tester.pumpAndSettle();
      expect(find.text('命中 1 / 3'), findsOneWidget);
      expect(
        find.byKey(const Key('vela_provider_model_option_deepseek-reasoner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('vela_provider_model_option_gpt-4.1')),
        findsNothing,
      );

      // 点击回填并关闭弹窗
      await tester.tap(
        find.byKey(const Key('vela_provider_model_option_deepseek-reasoner')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_provider_model_picker')), findsNothing);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('vela_provider_model_input')),
            )
            .controller!
            .text,
        'deepseek-reasoner',
      );

      // 2. 空列表提示，不清空已填模型
      mode = 'empty';
      await tester.tap(find.byKey(const Key('vela_llm_fetch_models_btn')));
      await tester.pumpAndSettle();
      expect(find.text('未拉取到可用模型，请手动填写'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('vela_provider_model_input')),
            )
            .controller!
            .text,
        'deepseek-reasoner',
      );

      // 3. 拉取失败时就地提示错误，不清空手填内容且仍可手动保存
      mode = 'error';
      await tester.enterText(
        find.byKey(const Key('vela_provider_model_input')),
        'custom-manual-model',
      );
      await tester.tap(find.byKey(const Key('vela_llm_fetch_models_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_llm_fetch_models_error')), findsOneWidget);
      expect(find.textContaining('401 鉴权失败'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('vela_provider_model_input')),
            )
            .controller!
            .text,
        'custom-manual-model',
      );

      // 恢复同源地址后保存不受拉取失败阻断
      await tester.enterText(
        find.byKey(const Key('vela_provider_endpoint_input')),
        'https://relay.example.com/v1',
      );
      await tester.ensureVisible(
        find.byKey(const Key('vela_provider_save_confirm')),
      );
      await tester.tap(find.byKey(const Key('vela_provider_save_confirm')));
      await tester.pumpAndSettle();
      final afterSave = (await gw.listProviders())
          .firstWhere((p) => p.id == savedWithHeader.id);
      expect(afterSave.modelId, 'custom-manual-model');
      await tester.pump(const Duration(seconds: 4));
    });

    test('syncGeminiEndpointModel 同步替换路径模型并保留方法尾缀与非 alt 参数，带 # 锁定不改写', () {
      final replaced = syncGeminiEndpointModel(
        'https://generativelanguage.googleapis.com/v1beta/models/old:generateContent?route=a&alt=sse',
        'new',
      );
      expect(replaced.updated, isTrue);
      expect(replaced.lockedDirectWithModel, isFalse);
      expect(
        replaced.baseUrl,
        'https://generativelanguage.googleapis.com/v1beta/models/new:generateContent?route=a',
      );

      final streamReplaced = syncGeminiEndpointModel(
        'https://proxy.example.com/custom/v1beta/models/old:streamGenerateContent?route=a',
        'models/gemini-2.5-pro',
      );
      expect(streamReplaced.updated, isTrue);
      expect(
        streamReplaced.baseUrl,
        'https://proxy.example.com/custom/v1beta/models/gemini-2.5-pro:streamGenerateContent?route=a',
      );

      final bareModel = syncGeminiEndpointModel(
        'https://generativelanguage.googleapis.com/v1beta/models/old',
        'new',
      );
      expect(bareModel.updated, isTrue);
      expect(
        bareModel.baseUrl,
        'https://generativelanguage.googleapis.com/v1beta/models/new',
      );

      final locked = syncGeminiEndpointModel(
        'https://generativelanguage.googleapis.com/v1beta/models/old:generateContent?route=a#',
        'new',
      );
      expect(locked.updated, isFalse);
      expect(locked.lockedDirectWithModel, isTrue);
      expect(
        locked.baseUrl,
        'https://generativelanguage.googleapis.com/v1beta/models/old:generateContent?route=a#',
      );

      final plainBase = syncGeminiEndpointModel(
        'https://generativelanguage.googleapis.com/v1beta',
        'new',
      );
      expect(plainBase.updated, isFalse);
      expect(plainBase.lockedDirectWithModel, isFalse);
    });

    testWidgets('Gemini 粘贴完整端点拉取选新模型同步改写路径，末尾带 # 锁定时不改写并提示', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = DemoVelariaGateway(
        onListProviderModels: ({
          required LlmBackendKindVm backend,
          required String baseUrl,
          String? profileId,
          String? apiKey,
          required Map<String, String> extraHeaders,
        }) async => const <ProviderModelOptionVm>[
          ProviderModelOptionVm(id: 'new', label: 'Gemini New'),
          ProviderModelOptionVm(id: 'new-2', label: 'Gemini New 2'),
        ],
      );
      final geminiProfile = await gw.saveProvider(
        const ProviderVm(
          id: 'llm_gemini_sync_probe',
          kind: ProviderKind.llm,
          name: 'Gemini 完整路径测试',
          presetKey: 'gemini',
          endpoint:
              'https://generativelanguage.googleapis.com/v1beta/models/old:generateContent?route=a',
          modelId: 'old',
          hasApiKey: true,
          apiKeyMask: '系统凭据已存',
        ),
      );

      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();
      await openModelsSection(tester);

      final editBtn = find.byKey(Key('vela_llm_edit_${geminiProfile.id}'));
      final modelsScrollable = find
          .descendant(
            of: find.byKey(const Key('vela_settings_models_section')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        editBtn,
        200,
        scrollable: modelsScrollable,
      );
      await tester.tap(editBtn);
      await tester.pumpAndSettle();

      // 1. 不带 #：选中 new 后 _modelCtrl 与 _endpointCtrl 同步更新
      await tester.tap(find.byKey(const Key('vela_llm_fetch_models_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_provider_model_option_new')));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('vela_provider_model_input')),
            )
            .controller!
            .text,
        'new',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('vela_provider_endpoint_input')),
            )
            .controller!
            .text,
        'https://generativelanguage.googleapis.com/v1beta/models/new:generateContent?route=a',
      );

      // 2. 带 # 直发锁定：选中 new-2 后仅更新模型 ID，不篡改地址并弹提示
      const lockedUrl =
          'https://generativelanguage.googleapis.com/v1beta/models/old:generateContent?route=a#';
      await tester.enterText(
        find.byKey(const Key('vela_provider_endpoint_input')),
        lockedUrl,
      );
      await tester.tap(find.byKey(const Key('vela_llm_fetch_models_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('vela_provider_model_option_new-2')),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('vela_provider_model_input')),
            )
            .controller!
            .text,
        'new-2',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('vela_provider_endpoint_input')),
            )
            .controller!
            .text,
        lockedUrl,
      );
      expect(
        find.text('地址末尾带 # 已锁定直发，若路径包含模型名请手动修改'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('拉取模型期间修改草稿或关闭抽屉时静默丢弃过期结果并解除加载态', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var pending = Completer<List<ProviderModelOptionVm>>();
      final gw = DemoVelariaGateway(
        onListProviderModels: ({
          required LlmBackendKindVm backend,
          required String baseUrl,
          String? profileId,
          String? apiKey,
          required Map<String, String> extraHeaders,
        }) => pending.future,
      );
      final source = (await gw.listProviders())
          .where((p) => p.kind == ProviderKind.llm)
          .first;

      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();
      await openModelsSection(tester);

      await tester.tap(find.byKey(Key('vela_llm_edit_${source.id}')));
      await tester.pumpAndSettle();

      // 1. 拉取期间修改接口地址 -> 过期结果被静默丢弃，不弹出旧模型列表且按钮恢复可点
      await tester.tap(find.byKey(const Key('vela_llm_fetch_models_btn')));
      await tester.pump();
      expect(find.text('拉取中'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('vela_provider_endpoint_input')),
        'https://changed-while-fetching.example.com/v1',
      );
      await tester.pump();

      pending.complete(const <ProviderModelOptionVm>[
        ProviderModelOptionVm(id: 'stale-model', label: 'Stale Model'),
      ]);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_provider_model_picker')), findsNothing);
      expect(find.text('拉取模型'), findsOneWidget);

      // 2. 拉取期间关闭抽屉 -> 迟到响应静默丢弃且无异常
      pending = Completer<List<ProviderModelOptionVm>>();
      await tester.tap(find.byKey(const Key('vela_llm_fetch_models_btn')));
      await tester.pump();
      expect(find.text('拉取中'), findsOneWidget);

      Navigator.of(
        tester.element(find.byKey(const Key('vela_provider_endpoint_input'))),
      ).pop();
      await tester.pumpAndSettle();

      pending.complete(const <ProviderModelOptionVm>[
        ProviderModelOptionVm(id: 'late-model', label: 'Late Model'),
      ]);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_provider_model_picker')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('版本与更新：默认不联网，手动点击覆盖 updateAvailable(含 Android APK 匹配)/upToDate/noRelease/失败态', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final openedUrls = <Uri>[];
      debugLaunchExternalUrl = (uri) async {
        openedUrls.add(uri);
        return true;
      };
      addTearDown(() => debugLaunchExternalUrl = null);

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        var checkCount = 0;
        var scenario = 'available';
        final gw = DemoVelariaGateway(
          onCheckAppUpdate: () async {
            checkCount += 1;
            return switch (scenario) {
              'available' => const AppUpdateInfoVm(
                status: AppUpdateStatusVm.updateAvailable,
                hasUpdate: true,
                currentVersion: '0.1.0',
                latestVersion: '0.3.0',
                releaseName: 'Velaria v0.3.0',
                notes: '- 支持模型一键复制\n- 支持远端模型列表拉取\n- 支持 GitHub Releases 更新检查',
                releaseUrl:
                    'https://github.com/ZZZdragondYNGPHX/Velaria/releases/tag/v0.3.0',
                publishedAt: '2026-12-27T10:00:00Z',
                assets: <AppUpdateAssetVm>[
                  AppUpdateAssetVm(
                    name: 'velaria-linux-x64.AppImage',
                    downloadUrl:
                        'https://github.com/ZZZdragondYNGPHX/Velaria/releases/download/v0.3.0/velaria-linux-x64.AppImage',
                    size: 42000000,
                  ),
                  AppUpdateAssetVm(
                    name: 'velaria-android-arm64.apk',
                    downloadUrl:
                        'https://github.com/ZZZdragondYNGPHX/Velaria/releases/download/v0.3.0/velaria-android-arm64.apk',
                    size: 28000000,
                  ),
                  AppUpdateAssetVm(
                    name: 'velaria-windows-x64.zip',
                    downloadUrl:
                        'https://github.com/ZZZdragondYNGPHX/Velaria/releases/download/v0.3.0/velaria-windows-x64.zip',
                    size: 36000000,
                  ),
                ],
              ),
              'upToDate' => const AppUpdateInfoVm(
                status: AppUpdateStatusVm.upToDate,
                hasUpdate: false,
                currentVersion: '0.1.0',
                latestVersion: '0.1.0',
                notes: '',
                releaseUrl:
                    'https://github.com/ZZZdragondYNGPHX/Velaria/releases/tag/v0.1.0',
                assets: <AppUpdateAssetVm>[],
              ),
              'noRelease' => const AppUpdateInfoVm(
                status: AppUpdateStatusVm.noRelease,
                hasUpdate: false,
                currentVersion: '0.1.0',
                notes: '',
                releaseUrl:
                    'https://github.com/ZZZdragondYNGPHX/Velaria/releases',
                assets: <AppUpdateAssetVm>[],
              ),
              _ => throw const FormatException('无法连接 GitHub，请检查网络后重试。'),
            };
          },
        );

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();
        await openBackupSection(tester);

        // 滚动到版本与更新卡片，默认绝不自动发起更新检查
        final checkBtn = find.byKey(const Key('vela_check_app_update_btn'));
        final backupScrollable = find
            .descendant(
              of: find.byKey(const Key('vela_settings_backup_section')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          checkBtn,
          240,
          scrollable: backupScrollable,
        );
        await tester.pumpAndSettle();
        expect(checkCount, 0);
        expect(find.textContaining('v0.1.0'), findsWidgets);

        // 1. updateAvailable + Android 优先匹配 .apk 资产 + 查看发布页次按钮
        await tester.tap(checkBtn);
        await tester.pumpAndSettle();
        expect(checkCount, 1);
        expect(find.text('v0.1.0 → v0.3.0'), findsOneWidget);
        expect(find.text('发布于 2026-12-27'), findsOneWidget);
        expect(find.textContaining('支持模型一键复制'), findsOneWidget);

        final downloadBtn = find.byKey(
          const Key('vela_app_update_download_btn'),
        );
        await tester.ensureVisible(downloadBtn);
        await tester.tap(downloadBtn);
        await tester.pumpAndSettle();
        expect(
          openedUrls.last.toString(),
          'https://github.com/ZZZdragondYNGPHX/Velaria/releases/download/v0.3.0/velaria-android-arm64.apk',
        );

        final releaseBtn = find.byKey(const Key('vela_app_update_release_btn'));
        expect(releaseBtn, findsOneWidget);
        await tester.tap(releaseBtn);
        await tester.pumpAndSettle();
        expect(
          openedUrls.last.toString(),
          'https://github.com/ZZZdragondYNGPHX/Velaria/releases/tag/v0.3.0',
        );

        // 2. upToDate
        scenario = 'upToDate';
        await tester.tap(checkBtn);
        await tester.pumpAndSettle();
        expect(checkCount, 2);
        expect(find.text('当前已是最新版本（v0.1.0）'), findsOneWidget);

        // 3. noRelease
        scenario = 'noRelease';
        await tester.tap(checkBtn);
        await tester.pumpAndSettle();
        expect(checkCount, 3);
        expect(find.text('仓库尚未发布正式版本'), findsOneWidget);
        expect(
          find.byKey(const Key('vela_app_update_release_btn')),
          findsOneWidget,
        );

        // 4. 失败态
        scenario = 'error';
        await tester.tap(checkBtn);
        await tester.pumpAndSettle();
        expect(checkCount, 4);
        expect(find.byKey(const Key('vela_app_update_error')), findsOneWidget);
        expect(find.text('无法连接 GitHub，请检查网络后重试。'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('AppUpdateInfoVm 平台资产匹配优先级与 HTTPS 链接校验', () {
      const info = AppUpdateInfoVm(
        status: AppUpdateStatusVm.updateAvailable,
        hasUpdate: true,
        currentVersion: '0.1.0',
        latestVersion: '0.2.0',
        notes: '',
        releaseUrl: 'https://github.com/ZZZdragondYNGPHX/Velaria/releases',
        assets: <AppUpdateAssetVm>[
          AppUpdateAssetVm(
            name: 'velaria-insecure.apk',
            downloadUrl: 'http://evil.example.com/velaria.apk',
            size: 100,
          ),
          AppUpdateAssetVm(
            name: 'velaria-android.apk',
            downloadUrl: 'https://github.com/example/velaria-android.apk',
            size: 200,
          ),
          AppUpdateAssetVm(
            name: 'velaria-win.msi',
            downloadUrl: 'https://github.com/example/velaria-win.msi',
            size: 300,
          ),
          AppUpdateAssetVm(
            name: 'velaria-win.zip',
            downloadUrl: 'https://github.com/example/velaria-win.zip',
            size: 350,
          ),
          AppUpdateAssetVm(
            name: 'velaria-linux.deb',
            downloadUrl: 'https://github.com/example/velaria-linux.deb',
            size: 400,
          ),
          AppUpdateAssetVm(
            name: 'velaria-linux.AppImage',
            downloadUrl: 'https://github.com/example/velaria-linux.AppImage',
            size: 450,
          ),
        ],
      );

      expect(
        info.preferredAssetFor(TargetPlatform.android)?.name,
        'velaria-android.apk',
      );
      expect(
        info.preferredAssetFor(TargetPlatform.windows)?.name,
        'velaria-win.zip',
      );
      expect(
        info.preferredAssetFor(TargetPlatform.linux)?.name,
        'velaria-linux.AppImage',
      );
      expect(info.preferredAssetFor(TargetPlatform.iOS), isNull);
      expect(isSafeHttpsUrl('https://github.com/a/b'), isTrue);
      expect(isSafeHttpsUrl('http://github.com/a/b'), isFalse);
      expect(isSafeHttpsUrl('file:///etc/passwd'), isFalse);
      expect(isSafeHttpsUrl('https://user:pass@github.com/a'), isFalse);

      // 通用压缩包按文件名平台关键字过滤，避免跨平台误选
      const mixedAssets = AppUpdateInfoVm(
        status: AppUpdateStatusVm.updateAvailable,
        hasUpdate: true,
        currentVersion: '0.1.0',
        latestVersion: '0.2.0',
        notes: '',
        releaseUrl: 'https://github.com/ZZZdragondYNGPHX/Velaria/releases',
        assets: <AppUpdateAssetVm>[
          AppUpdateAssetVm(
            name: 'velaria-linux.zip',
            downloadUrl: 'https://github.com/example/velaria-linux.zip',
            size: 100,
          ),
          AppUpdateAssetVm(
            name: 'velaria-darwin-arm64.zip',
            downloadUrl: 'https://github.com/example/velaria-darwin-arm64.zip',
            size: 120,
          ),
          AppUpdateAssetVm(
            name: 'velaria-win.msi',
            downloadUrl: 'https://github.com/example/velaria-win.msi',
            size: 200,
          ),
        ],
      );
      expect(
        mixedAssets.preferredAssetFor(TargetPlatform.windows)?.name,
        'velaria-win.msi',
      );
      expect(
        mixedAssets.preferredAssetFor(TargetPlatform.linux)?.name,
        'velaria-linux.zip',
      );

      const linuxOnlyZip = AppUpdateInfoVm(
        status: AppUpdateStatusVm.updateAvailable,
        hasUpdate: true,
        currentVersion: '0.1.0',
        latestVersion: '0.2.0',
        notes: '',
        releaseUrl: 'https://github.com/ZZZdragondYNGPHX/Velaria/releases',
        assets: <AppUpdateAssetVm>[
          AppUpdateAssetVm(
            name: 'velaria-linux.zip',
            downloadUrl: 'https://github.com/example/velaria-linux.zip',
            size: 100,
          ),
          AppUpdateAssetVm(
            name: 'velaria-darwin.zip',
            downloadUrl: 'https://github.com/example/velaria-darwin.zip',
            size: 120,
          ),
        ],
      );
      expect(linuxOnlyZip.preferredAssetFor(TargetPlatform.windows), isNull);
    });

    testWidgets('390px 移动端窄屏下复制模型、拉取模型与版本更新卡片均无布局溢出', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = DemoVelariaGateway(
        onCheckAppUpdate: () async => const AppUpdateInfoVm(
          status: AppUpdateStatusVm.updateAvailable,
          hasUpdate: true,
          currentVersion: '0.1.0',
          latestVersion: '0.3.0',
          notes: '移动端窄屏更新说明验证，支持长文本滚动不撑爆布局。',
          releaseUrl:
              'https://github.com/ZZZdragondYNGPHX/Velaria/releases/tag/v0.3.0',
          publishedAt: '2026-12-27T08:00:00Z',
          assets: <AppUpdateAssetVm>[
            AppUpdateAssetVm(
              name: 'velaria-android-arm64-v8a-release.apk',
              downloadUrl:
                  'https://github.com/ZZZdragondYNGPHX/Velaria/releases/download/v0.3.0/velaria-android-arm64-v8a-release.apk',
              size: 29500000,
            ),
          ],
        ),
      );
      final longProfile = await gw.saveProvider(
        const ProviderVm(
          id: 'llm_mobile_long',
          kind: ProviderKind.llm,
          name: '超长模型方案名称测试移动端窄屏绝不溢出',
          presetKey: 'open_ai_compat',
          endpoint: 'https://api.example.com/v1',
          modelId: 'very-long-model-identifier-2026-preview',
          hasApiKey: true,
          apiKeyMask: '系统凭据已存',
        ),
      );

      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();

      // 进入设置目录 -> 模型与媒体
      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_settings_tab_modelsAndMedia')));
      await tester.pumpAndSettle();

      final dupBtn = find.byKey(
        Key('vela_llm_profile_duplicate_${longProfile.id}'),
      );
      final mobileModelsScrollable = find
          .descendant(
            of: find.byKey(const Key('vela_settings_models_section')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        dupBtn,
        200,
        scrollable: mobileModelsScrollable,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 复制并打开编辑器 -> 拉取模型并打开选择器
      await tester.tap(dupBtn);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('vela_llm_fetch_models_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_provider_model_picker')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(
        find.byKey(const Key('vela_provider_model_option_gpt-4.1')),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('vela_provider_save_confirm')),
      );
      await tester.tap(find.byKey(const Key('vela_provider_save_confirm')));
      await tester.pumpAndSettle();

      // 返回设置目录 -> 备份与存储 -> 版本与更新
      await tester.tap(find.byKey(const Key('vela_settings_mobile_back')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('vela_settings_tab_backupAndStorage')),
      );
      await tester.pumpAndSettle();

      final checkBtn = find.byKey(const Key('vela_check_app_update_btn'));
      final mobileBackupScrollable = find
          .descendant(
            of: find.byKey(const Key('vela_settings_backup_section')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        checkBtn,
        240,
        scrollable: mobileBackupScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(checkBtn);
      await tester.pumpAndSettle();
      expect(find.text('v0.1.0 → v0.3.0'), findsOneWidget);
      expect(find.byKey(const Key('vela_app_update_download_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  final library = nativeTestLibraryPath();

  group('Wave 11B · 原生 Rust 端到端验证', () {
    test(
      'NativeVelariaGateway.duplicateModelProfile 独立留存密钥并可供 listProviderModels 复用',
      () async {
        final tmp = await Directory.systemTemp.createTemp('velaria-wave11-');
        addTearDown(() => tmp.delete(recursive: true));
        final gw = await NativeVelariaGateway.open(
          libraryPath: library,
          databasePath: '${tmp.path}/test.db',
          startBackgroundEventLoop: false,
          registerMemoryPressureObserver: false,
        );
        addTearDown(gw.dispose);

        final receivedAuthHeaders = <String?>[];
        final receivedApiKeys = <String?>[];
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          receivedAuthHeaders.add(request.headers.value('authorization'));
          receivedApiKeys.add(request.headers.value('x-api-key'));
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode(<String, Object?>{
              'data': <Map<String, Object?>>[
                <String, Object?>{'id': 'native-model-a'},
                <String, Object?>{'id': 'native-model-b'},
              ],
            }),
          );
          await request.response.close();
        });

        final baseUrl = 'http://127.0.0.1:${server.port}/v1';
        final saved = await gw.saveProvider(
          ProviderVm(
            id: '',
            kind: ProviderKind.llm,
            name: '原生主方案',
            presetKey: 'open_ai_compat',
            endpoint: baseUrl,
            modelId: 'native-model-a',
            isDefault: true,
            extraHeaders: const <String, String>{
              'X-Api-Key': 'custom-header-secret-77',
            },
          ),
          apiKeyPlaintext: 'sk-native-origin-secret-99',
        );
        addTearDown(() async {
          try {
            await gw.deleteProvider(saved.id);
          } catch (_) {}
        });
        expect(saved.hasApiKey, isTrue);
        expect(saved.isDefault, isTrue);
        expect(saved.extraHeaders['X-Api-Key'], savedAuthHeader);

        // 复制出副本：独立 ID、非默认正文、保留密钥与脱敏鉴权头
        final copy = await gw.duplicateModelProfile(saved.id);
        addTearDown(() async {
          try {
            await gw.deleteProvider(copy.id);
          } catch (_) {}
        });
        expect(copy.id, isNot(saved.id));
        expect(copy.name, '原生主方案（副本）');
        expect(copy.isDefault, isFalse);
        expect(copy.hasApiKey, isTrue);
        expect(copy.extraHeaders['X-Api-Key'], savedAuthHeader);

        // 删除原方案，验证副本密钥与自定义鉴权头已完全独立留存
        await gw.deleteProvider(saved.id);

        final models = await gw.listProviderModels(
          backend: LlmBackendKindVm.openAiCompat,
          baseUrl: baseUrl,
          profileId: copy.id,
          extraHeaders: copy.extraHeaders,
        );
        expect(models.map((m) => m.id).toList(), <String>[
          'native-model-a',
          'native-model-b',
        ]);
        expect(receivedApiKeys.single, 'custom-header-secret-77');

        // 去掉自定义鉴权头后，直接通过副本自身 secret_ref 复用主 API Key
        final modelsViaKey = await gw.listProviderModels(
          backend: LlmBackendKindVm.openAiCompat,
          baseUrl: baseUrl,
          profileId: copy.id,
        );
        expect(modelsViaKey, hasLength(2));
        expect(
          receivedAuthHeaders.last,
          'Bearer sk-native-origin-secret-99',
        );
      },
      skip: File(library).existsSync()
          ? false
          : '未找到原生库 $library，请设置 VELARIA_NATIVE_LIBRARY',
    );

    test(
      '复制非默认 LLM 方案后仅改名保存，仍保持非默认且不抢占默认正文',
      () async {
        final tmp = await Directory.systemTemp.createTemp('velaria-wave11-h2-');
        addTearDown(() => tmp.delete(recursive: true));
        final gw = await NativeVelariaGateway.open(
          libraryPath: library,
          databasePath: '${tmp.path}/test.db',
          startBackgroundEventLoop: false,
          registerMemoryPressureObserver: false,
        );
        addTearDown(gw.dispose);

        final mainProfile = await gw.saveProvider(
          const ProviderVm(
            id: '',
            kind: ProviderKind.llm,
            name: '原生默认正文',
            presetKey: 'open_ai_compat',
            endpoint: 'https://chat.example.com/v1',
            modelId: 'gpt-4.1',
            isDefault: true,
          ),
        );
        final origin = await gw.saveProvider(
          const ProviderVm(
            id: '',
            kind: ProviderKind.llm,
            name: '原生向量方案',
            presetKey: 'open_ai_compat',
            endpoint: 'https://embed.example.com/v1',
            modelId: 'text-embedding-3-small',
            isDefault: false,
          ),
          apiKeyPlaintext: 'sk-embed-secret-01',
        );
        addTearDown(() async {
          try {
            await gw.deleteProvider(origin.id);
          } catch (_) {}
          try {
            await gw.deleteProvider(mainProfile.id);
          } catch (_) {}
        });

        final copy = await gw.duplicateModelProfile(origin.id);
        addTearDown(() async {
          try {
            await gw.deleteProvider(copy.id);
          } catch (_) {}
        });
        expect(copy.isDefault, isFalse);

        final renamed = await gw.saveProvider(
          copy.copyWith(name: '原生向量方案-改名副本'),
        );
        expect(renamed.id, copy.id);
        expect(renamed.name, '原生向量方案-改名副本');
        expect(renamed.isDefault, isFalse);

        final profiles = await gw.client.listLlmProfiles(
          page: const sdk.Page(limit: 100),
        );
        final persistedCopy = profiles.firstWhere((p) => p.id == copy.id);
        final persistedMain = profiles.firstWhere((p) => p.id == mainProfile.id);
        expect(persistedCopy.isDefault, isFalse);
        expect(persistedMain.isDefault, isTrue);
      },
      skip: File(library).existsSync()
          ? false
          : '未找到原生库 $library，请设置 VELARIA_NATIVE_LIBRARY',
    );
  });
}
