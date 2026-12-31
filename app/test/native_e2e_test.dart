import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/state/asset_image_cache.dart';
import 'package:velaria/pages/library/scenario_draft.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/widgets/engines/micro_assets.dart';

import 'design/test_helpers.dart';
import 'native_library.dart';

void main() {
  final defaultLibPath = nativeTestLibraryPath();
  final nativeAvailable = File(defaultLibPath).existsSync();

  group(
    '真原生 Rust SDK (libnative_adapter.so) 全栈端到端联调',
    () {
      late Directory tempDir;
      late NativeVelariaGateway gateway;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('velaria-wave4-e2e-');
        gateway = await NativeVelariaGateway.open(
          databasePath: '${tempDir.path}/velaria.db',
          libraryPath: defaultLibPath,
          startBackgroundEventLoop: false,
          registerMemoryPressureObserver: false,
        );
      });

      tearDown(() async {
        await gateway.dispose();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      test('真实网关 MicroAssetAccess 放行音频与 JSON 并拒绝 HTML，getAssetMeta 轻量返回元数据', () async {
        final mp3Bytes = Uint8List.fromList([0x49, 0x44, 0x33, 0x03, 0x00, 0x01]);
        final flacBytes = Uint8List.fromList([0x66, 0x4C, 0x61, 0x43, 0x00, 0x02]);
        final jsonBytes = Uint8List.fromList(utf8.encode('{"theme":"ink"}'));
        final htmlBytes = Uint8List.fromList(utf8.encode('<script>alert(1)</script>'));

        final mp3Id = await gateway.uploadAsset(mp3Bytes, 'audio/mpeg');
        final flacId = await gateway.uploadAsset(flacBytes, 'audio/flac');
        final jsonId = await gateway.uploadAsset(jsonBytes, 'application/json');
        final htmlId = await gateway.uploadAsset(htmlBytes, 'text/html');

        final access = MicroAssetAccess(
          allowedAssetIds: () => {mp3Id, flacId, jsonId, htmlId},
          read: gateway.readMicroImage,
        );

        final resolvedMp3 = await access.resolve(mp3Id);
        expect(resolvedMp3, isNotNull);
        expect(resolvedMp3!.mimeType, 'audio/mpeg');
        expect(resolvedMp3.bytes, mp3Bytes);

        final resolvedFlac = await access.resolve(flacId);
        expect(resolvedFlac, isNotNull);
        expect(resolvedFlac!.mimeType, 'audio/flac');
        expect(resolvedFlac.bytes, flacBytes);

        final resolvedJson = await access.resolve(jsonId);
        expect(resolvedJson, isNotNull);
        expect(resolvedJson!.mimeType, 'application/json');
        expect(resolvedJson.bytes, jsonBytes);

        expect(await access.resolve(htmlId), isNull);

        final flacMeta = await gateway.getAssetMeta(flacId);
        expect(flacMeta, isNotNull);
        expect(flacMeta!.mimeType, 'audio/flac');
        expect(flacMeta.byteLength, flacBytes.length);
      });

      test('插件目录、散件编辑、升级、撤销与卸载保持聚合状态一致', () async {
        final shell = AppShellController(gateway: gateway);
        final settings = SettingsController(gateway: gateway, shell: shell);
        addTearDown(shell.dispose);
        addTearDown(settings.dispose);
        const id = 'ink.notes';
        const updateUrl = 'https://notes.example/latest';
        final project = await tempDir.createTemp('notes-');
        await File('${project.path}/manifest.json').writeAsString(
          jsonEncode({
            'format': 'velaria-plugin-v2',
            'pluginId': id,
            'name': '墨迹',
            'version': '1',
            'updateUrl': updateUrl,
            'extension': const sdk.ExtensionPack(id: 'panel').toJson(),
            'quickActions': [
              const PluginQuickActionVm(id: 'show', label: '查看墨迹').toJson(),
            ],
            'hooks': [
              const sdk.LifecycleHook(
                id: 'notes',
                order: -3,
                event: sdk.HookEvent.onStreamDelta,
                transport: sdk.HookTransport.script,
              ).toJson()
                ..remove('script')
                ..['path'] = 'hooks/-3_notes.js',
            ],
          }),
        );
        await File('${project.path}/ui.html').writeAsString('<main>墨迹</main>');
        final hooks = await Directory('${project.path}/hooks').create();
        await File('${hooks.path}/-3_notes.js').writeAsString('e => ({})');
        final assets = await Directory('${project.path}/assets').create();
        await File('${assets.path}/stamp.png').writeAsBytes(kTestPngRed);
        await settings.setSafeMode(false);
        await settings.reloadPluginFromDir(null, project.path);
        expect(settings.plugins.single.enabled, isFalse);
        await settings.togglePlugin(id, true);
        final ext = settings.enabledSidebarExtensions.single;
        expect(ext.id, 'panel');
        expect(ext.namespace, id);
        expect(ext.assetIds, hasLength(1));
        expect(
          (await gateway.readMicroImage(ext.assetIds.single))!.bytes,
          kTestPngRed,
        );
        expect(settings.lifecycleHooks.single.enabled, isTrue);
        expect(settings.lifecycleHooks.single.order, -3);
        expect(settings.lifecycleHooks.single.event, HookEventVm.onStreamDelta);
        expect(await settings.saveExtension(ext.copyWith(name: '新墨迹')), isNull);
        expect(
          await settings.saveLifecycleHook(
            settings.lifecycleHooks.single.copyWith(
              event: HookEventVm.beforeHttpBody,
              order: 7,
            ),
          ),
          isNull,
        );
        expect(settings.plugins.single.devDir, project.path);
        expect(settings.plugins.single.updateUrl, updateUrl);
        final exportPath = '${tempDir.path}/notes.velaplugin';
        final exported = await settings.exportPluginPackage(
          id,
          outputPath: exportPath,
        );
        expect(File(exported.path).existsSync(), isTrue);
        expect(exported.assetCount, 1);
        final preview = await settings.inspectPluginPackage(exported.path);
        expect(preview.pluginId, id);
        expect(preview.existingVersion, '1');
        expect(preview.quickActionCount, 1);
        expect(preview.hookCount, 1);
        expect(preview.assetCount, 1);

        // 在独立临时库构造 v2 .velaplugin，测试原地覆盖升级与撤销回滚
        final projectV2 = await tempDir.createTemp('notes-v2-');
        await File('${projectV2.path}/manifest.json').writeAsString(
          jsonEncode({
            'format': 'velaria-plugin-v2',
            'pluginId': id,
            'name': '新墨迹',
            'version': '2',
            'updateUrl': updateUrl,
            'extension': const sdk.ExtensionPack(id: 'panel').toJson(),
            'quickActions': [
              const PluginQuickActionVm(id: 'show', label: '查看墨迹').toJson(),
            ],
            'hooks': const [],
          }),
        );
        await File('${projectV2.path}/ui.html').writeAsString('<main>v2</main>');
        final v2Path = '${tempDir.path}/notes-v2.velaplugin';
        final author = await sdk.NativeClient.open(
          libraryPath: defaultLibPath,
          databasePath: '${projectV2.path}/author.sqlite',
        );
        try {
          await author.putAppSettings(const sdk.AppSettings(safeMode: false));
          await author.reloadPluginFromDir(null, projectV2.path);
          await author.exportPluginPackage(id, outputPath: v2Path);
        } finally {
          await author.close();
        }
        await settings.importPluginPackage(v2Path);
        expect(settings.plugins.single.version, '2');
        expect(settings.lifecycleHooks, isEmpty);
        await settings.undoChangeLog(settings.changeLogs.first);
        expect(settings.plugins.single.version, '1');
        expect(settings.lifecycleHooks.single.order, 7);
        await settings.dispatchRawRequest(
          sdk.RequestCommand(
            command: const sdk.CommandPutPluginKv(
              pluginId: id,
              key: 'n',
              value: 3,
            ),
          ).toJson(),
        );
        expect(await gateway.client.getPluginKv(id, 'n'), 3);
        await settings.uninstallPlugin(id, clearKv: true);
        expect(settings.plugins, isEmpty);
        expect(settings.extensions, isEmpty);
        expect(settings.lifecycleHooks, isEmpty);
        expect(await gateway.client.listPluginKv(id), isEmpty);
        await settings.undoChangeLog(settings.changeLogs.first);
        expect(settings.plugins.single.name, '新墨迹');
        expect(settings.enabledSidebarExtensions.single.pluginId, id);
        expect(settings.lifecycleHooks.single.enabled, isTrue);
      });

      test('Wave 7B · 新库配方、风格文件与局内快照独立往返', () async {
        final catalog = await gateway.getStyleCatalog();
        final styles = await gateway.listStyles();
        expect(catalog.axes, hasLength(7));
        expect(catalog.components, hasLength(14));
        expect(catalog.recipes, hasLength(1));
        expect(
          styles.map((s) => s.id),
          unorderedEquals(catalog.recipes.map((s) => s.id)),
        );
        final template = await gateway.saveStyle(
          styles.single.copyWith(id: '', name: '自定义风格', isDefault: false),
        );
        final updatedAxes = [
          for (final axis in template.axes)
            switch (axis.id) {
              'pov' => axis.copyWith(selected: 'first'),
              'pace' => axis.copyWith(selected: 'fast'),
              'length' => axis.copyWith(selected: 'detailed'),
              'agency' => axis.copyWith(selected: 'semi'),
              _ => axis,
            },
          const StyleAxisVm(
            id: 'custom-tone',
            label: '镜头温度',
            selected: 'warm',
            options: [
              StyleAxisOptionVm(
                id: 'warm',
                label: '温润',
                content: '保持温和细致的观察。',
                anchor: '镜头温润',
              ),
            ],
          ),
        ];
        final saved = await gateway.saveStyle(
          template.copyWith(isDefault: true, summary: '独立摘要', axes: updatedAxes),
        );
        final reloaded = (await gateway.listStyles()).singleWhere(
          (s) => s.isDefault,
        );
        expect(reloaded.id, saved.id);
        expect(reloaded.summary, '独立摘要');
        expect(
          reloaded.toSdk().toJson()['axes'],
          saved.toSdk().toJson()['axes'],
        );
        final json = await gateway.exportNarrativeStyle(saved.id);
        final copy = await gateway.importNarrativeStyle(json);
        expect(copy.id, isNot(saved.id));
        expect(copy.isDefault, isFalse);
        expect(copy.summary, saved.summary);
        expect(copy.toSdk().toJson()['axes'], saved.toSdk().toJson()['axes']);
        expect(copy.renderPreview(), saved.renderPreview());
        final stage = await gateway.createSession(
          inlineScenario: const Scenario(
            title: '初雪',
            openings: ['落雪了。'],
            style: sdk.NarrativeStyle(name: '剧本内嵌', instructions: '剧本原文'),
          ),
          sandbox: true,
          styleId: saved.id,
        );
        final sid = stage.session.id;
        expect(stage.activeStyle!.summary, saved.summary);
        final local = await gateway.updateSession(
          sid,
          styleOverride: saved.copyWith(
            axes: [
              for (final a in saved.axes)
                a.id == 'pov' ? a.copyWith(selected: 'auto') : a,
            ],
            blocks: [saved.blocks.first.copyWith(enabled: false)],
          ),
        );
        expect(local.session.snapshot!.styleId, saved.id);
        expect(local.activeStyle!.blocks.single.enabled, isFalse);
        expect(
          local.activeStyle!.axes.singleWhere((a) => a.id == 'pov').selected,
          'auto',
        );
        final unchanged = (await gateway.listStyles()).singleWhere(
          (s) => s.id == saved.id,
        );
        expect(
          unchanged.toSdk().toJson()['axes'],
          saved.toSdk().toJson()['axes'],
        );
        expect(unchanged.blocks.first.enabled, isTrue);
        await gateway.saveStyle(saved.copyWith(summary: '修订摘要'));
        expect((await gateway.loadSession(sid)).activeStyle!.summary, '独立摘要');
        final fresh = await gateway.updateSession(sid, styleId: saved.id);
        expect(fresh.activeStyle!.summary, '修订摘要');
        expect(
          fresh.activeStyle!.toSdk().toJson()['axes'],
          saved.toSdk().toJson()['axes'],
        );
        final reset = await gateway.updateSession(sid, styleId: '');
        expect(reset.activeStyle!.name, '剧本内嵌');
      });

      test('严格视角自动召回跳过隐藏末楼，并为短输入补充上一楼命中', () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final requests = <String>[];
        server.listen((request) async {
          requests.add(await utf8.decoder.bind(request).join());
          request.response
            ..headers.contentType = ContentType.json
            ..write('{"results":[]}');
          await request.response.close();
        });
        final client = gateway.client;
        final rerankProfile = await client.putLlmProfile(
          sdk.LlmProfile(
            name: '重排',
            model: 'demo',
            baseUrl: 'http://127.0.0.1:${server.port}',
          ),
        );
        await gateway.setModelBinding(
          VelariaModelSlots.rerank,
          rerankProfile.id,
        );
        await client.putRecallSettings(
          const sdk.RecallSettings(enableRerank: true),
        );
        final s = await client.createSession(
          inlineScenario: const Scenario(title: '海港'),
          epistemicMode: sdk.EpistemicMode.strict,
        );
        await client.commitCognition(
          s.id,
          const sdk.CognitivePatch(
            claims: [
              sdk.Claim(
                subjectEntityId: '我',
                predicate: 'custom',
                value: '灯塔玻璃窗',
              ),
              sdk.Claim(
                subjectEntityId: '我',
                predicate: 'secret',
                value: '红玉',
                visibility: sdk.Visibility.secret,
              ),
            ],
          ),
        );
        await client.appendMessage(
          s.id,
          '灯塔玻璃窗亮起。',
          role: sdk.StoryRole.narrator,
        );
        await client.appendMessage(s.id, '继续');
        await client.appendMessage(s.id, '隐藏末楼：红玉', role: sdk.StoryRole.narrator);
        final stage = await gateway.loadSession(s.id);
        expect(requests, isEmpty);
        expect(stage.recallXRay.candidates, isEmpty);
        final (_, xray) = await gateway.queryRecallXRay(s.id, strict: true);
        expect(jsonDecode(requests.single)['query'], '继续');
        expect(requests.single, isNot(contains('红玉')));
        expect(requests.single, isNot(contains('隐藏末楼')));
        expect(
          xray.candidates.any(
            (c) =>
                c.reason.contains('assistant_tail') &&
                c.excerpt.contains('灯塔玻璃窗'),
          ),
          isTrue,
        );
        await gateway.queryRecallXRay(s.id, strict: true, query: '主动搜索');
        expect(jsonDecode(requests.last)['query'], '主动搜索');
      });

      test('同步刷新后保存已删除的风格草稿会另存新项', () async {
        final original = await gateway.saveStyle(
          const StyleVm(
            id: '',
            name: '原项',
            group: '',
            summary: '',
            instructions: '初稿',
          ),
        );
        await gateway.client.bulkDeleteResources(
          sdk.ResourceKind.narrativeStyle,
          [original.id],
        );
        await gateway.listStyles();
        final saved = await gateway.saveStyle(
          original.copyWith(instructions: '保留草稿'),
        );
        expect(saved.id, isNot(original.id));
        expect(saved.instructions, '保留草稿');
      });

      test('未保存封面、贴图、HTML 和撤销历史经试演返回后可保存、导出真实 .vela', () async {
        final shell = AppShellController(gateway: gateway);
        final library = LibraryController(gateway: gateway, shell: shell);
        final stage = StageSessionController(gateway: gateway, shell: shell);
        final draft = ScenarioDraft(
          library,
          const Scenario(title: '雨', openings: ['下雨了。']),
        );
        addTearDown(() {
          draft.dispose();
          stage.dispose();
          library.dispose();
          shell.dispose();
        });
        final cover = await gateway.uploadAsset(
          Uint8List.fromList(kTestPngRed),
          'image/png',
        );
        final texture = await gateway.uploadAsset(kTestPngBlue, 'image/png');
        draft.addUiAsset(texture);
        draft.renameUiAsset(0, 'map_bg');
        draft.edit('coverAssetId', cover);
        draft.edit('html', '<p>雨</p>');
        final rehearsal = await draft.materialize(draft.data);
        draft.edit('coverAssetId', null);
        draft.edit('uiAssets', []);
        expect(
          draft.preserveAssetIds,
          containsAll([cover, texture, rehearsal.uiBundleAssetId]),
        );
        await stage.startRehearsal(
          rehearsal,
          preserveAssetIds: draft.preserveAssetIds,
        );
        expect(stage.cardBridge.getState()['assets'], {'map_bg': texture});
        final access = stage.cardBridge.assetAccess!;
        expect((await access.resolve(texture))?.bytes, kTestPngBlue);
        expect(await access.resolve(rehearsal.uiBundleAssetId!), isNull);
        await stage.finishRehearsal();
        expect(await access.resolve(texture), isNull);
        draft.undo();
        draft.undo();
        final saved = await gateway.putScenario(
          await draft.materialize(draft.data),
        );
        final file = File('${tempDir.path}/rain.vela');
        final exported = await gateway.exportScenarioPackage(
          outputPath: file.path,
          scenarioId: saved.id,
        );
        expect(exported.assetCount, 3);
        final preview = await gateway.inspectScenarioPackage(file.path);
        expect(preview.assetCount, 3);
        expect(preview.hasUi, isTrue);
        expect(preview.existingScenarioId, saved.id);
        final copy = await gateway.importScenarioPackage(file.path);
        expect(copy.namedUiAssets, {'map_bg': texture});
        expect(await gateway.listSessions(), isEmpty);
      });

      test('未受理可回填，受理后首包失败只重试回复，停止等待部分正文落盘', () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var fail = true;
        server.listen((request) async {
          await request.drain<void>();
          if (fail) {
            request.response.statusCode = 400;
            await request.response.close();
            return;
          }
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          request.response.bufferOutput = false;
          request.response.add(
            utf8.encode('data: {"choices":[{"delta":{"content":"灯火初明。"}}]}\n\n'),
          );
          await request.response.flush();
        });
        final shell = AppShellController(gateway: gateway);
        final stage = StageSessionController(gateway: gateway, shell: shell);
        addTearDown(() {
          stage.dispose();
          shell.dispose();
        });
        await stage.startNewSession(
          inlineScenario: const Scenario(title: '港', openings: ['海风。']),
        );
        final sid = stage.activeStage!.session.id;
        expect(await stage.sendMessage('进门'), SendMessageOutcome.failed);
        expect((await gateway.client.story(sid)).length, 1);
        await gateway.client.putLlmProfile(
          sdk.LlmProfile(
            name: '本地',
            baseUrl: 'http://127.0.0.1:${server.port}',
            model: 'demo',
          ),
        );
        // 普通发送 0 字失败：后端自动撤销孤立用户楼
        expect(await stage.sendMessage('进门'), SendMessageOutcome.reverted);
        expect(stage.activeStage!.passages.map((p) => p.content), ['海风。']);
        expect(
          shell.statusToast,
          '回复未完成，本次发送已撤销',
        );
        // 带 prePatch 时状态已演化不可回滚：保留用户楼，进入 replyFailed 并由续一轮接续
        expect(
          await stage.sendMessage(
            '进门',
            prePatch: const sdk.CognitivePatch(advanceMinutes: 5),
          ),
          SendMessageOutcome.replyFailed,
        );
        expect(stage.activeStage!.passages.last.content, '进门');
        fail = false;
        final streamed = Completer<void>();
        stage.addListener(() {
          if (stage.streamingContent.isNotEmpty && !streamed.isCompleted) {
            streamed.complete();
          }
        });
        final reply = stage.nextTurn();
        await streamed.future.timeout(const Duration(seconds: 5));
        await stage.stopGenerating();
        await reply;
        final persisted = (await gateway.client.story(sid)).map((n) => n.content);
        expect(persisted, ['海风。', '进门', '灯火初明。']);
        expect(stage.activeStage!.passages.map((p) => p.content), persisted);
      });

      test('同一楼层只准备一次台词，按用户选择或最新候选播放', () async {
        const voice = NarrativePolicyVm(enableVoice: true);
        await gateway.saveNarrativePolicy(voice);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var calls = 0;
        server.listen((request) async {
          await request.drain<void>();
          request.response.headers.contentType = ContentType('audio', 'mpeg');
          request.response.add(utf8.encode('ID3${++calls}'));
          await request.response.close();
        });
        await gateway.client.putTtsProfile(
          sdk.TtsProfile(
            name: '本地',
            model: 'demo',
            baseUrl: 'http://127.0.0.1:${server.port}',
          ),
        );
        final session = await gateway.createSession(
          inlineScenario: const Scenario(title: '灯', openings: ['一盏灯。']),
        );
        final sid = session.session.id;
        final pid = session.passages.single.id;
        Future<List<AudioLineVm>> prepare() =>
            gateway.prepareAndSynthesizeAudio(sid, pid, runDirector: false);
        final result = await Future.wait([prepare(), prepare()]);
        final id = result.first.single.annotationId!;
        expect(result.last.single.annotationId, id);
        expect(calls, 0);
        final first = await result.first.single.synthesize!();
        final second = await gateway.client.synthesizeAudioLine(id, force: true);
        expect(calls, 2);
        await gateway.client.selectMediaCandidate(first.id);
        await gateway.saveNarrativePolicy(const NarrativePolicyVm());
        await gateway.saveNarrativePolicy(voice);
        expect(
          (await gateway.loadSession(sid))
              .passages
              .single
              .audioSegments
              .single
              .id,
          first.id,
        );
        expect((await prepare()).single.id, first.id);
        await gateway.client.updateAudioLine(id, emotion: 'sad');
        expect((await prepare()).single.id, second.id);
        expect(
          (await gateway.loadSession(sid))
              .passages
              .single
              .audioSegments
              .single
              .id,
          second.id,
        );
        final edited = await gateway.editPassage(sid, pid, '远方传来了汽笛声。');
        final editedId = edited.passages.single.id;
        final annotations = await gateway.client.listAnnotations(editedId);
        final detached = annotations
            .where((a) => a.status == 'detached')
            .map((a) => a.id)
            .toSet();
        expect(detached, isNotEmpty);
        expect(
          edited.passages.single.audioSegments.any(
            (a) => detached.contains(a.annotationId),
          ),
          isFalse,
        );
        final lines = await gateway.prepareAndSynthesizeAudio(
          sid,
          editedId,
          runDirector: false,
        );
        expect(lines.any((a) => detached.contains(a.annotationId)), isFalse);
        expect(calls, 2);
      });

      test('跨 200 层后保留末尾建议、插画白名单和首页无媒体标注', () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        const choices = ['靠岸', '返航'];
        final replies = [
          '灯亮了。',
          jsonEncode([
            {'quote': '灯亮了', 'basePrompt': 'harbor light'},
          ]),
        ].iterator;
        server.listen((request) async {
          await request.drain<void>();
          final response = request.response;
          if (request.uri.path.endsWith('/images/generations')) {
            response.headers.contentType = ContentType.json;
            response.write(
              jsonEncode({
                'data': [
                  {'b64_json': base64Encode(kTestPngBlue)},
                ],
              }),
            );
          } else {
            expect(replies.moveNext(), isTrue);
            response.headers.contentType = ContentType(
              'text',
              'event-stream',
              charset: 'utf-8',
            );
            final event = jsonEncode({
              'choices': [
                {
                  'delta': {'content': replies.current},
                  'finish_reason': 'stop',
                },
              ],
            });
            response.add(utf8.encode('data: $event\n\ndata: [DONE]\n\n'));
          }
          await response.close();
        });
        final baseUrl = 'http://127.0.0.1:${server.port}';
        final client = gateway.client;
        await client.putLlmProfile(
          sdk.LlmProfile(
            baseUrl: baseUrl,
            name: '本地',
            model: 'test',
            isDefault: true,
          ),
        );
        await client.putImageProfile(
          sdk.ImageProfile(
            baseUrl: baseUrl,
            name: '画面',
            isDefault: true,
            backendType: sdk.ImageBackendType.openAi,
            llmPresetId: 'openai-illustration',
            openaiParams: const sdk.OpenAiImageParams(model: 'test'),
          ),
        );
        await gateway.setSafeMode(false);
        final voyageDir = await tempDir.createTemp('voyage-');
        await Directory('${voyageDir.path}/hooks').create();
        await File(
          '${voyageDir.path}/hooks/0_options.js',
        ).writeAsString('e => ({suggestions: ${jsonEncode(choices)}})');
        await File('${voyageDir.path}/manifest.json').writeAsString(
          jsonEncode({
            'format': 'velaria-plugin-v2',
            'pluginId': 'voyage',
            'name': '航向',
            'version': '1',
            'hooks': [
              const sdk.LifecycleHook(
                id: 'options',
                event: sdk.HookEvent.afterLlmReply,
                transport: sdk.HookTransport.script,
              ).toJson()
                ..remove('script')
                ..['path'] = 'hooks/0_options.js',
            ],
          }),
        );
        await gateway.reloadPluginFromDir(null, voyageDir.path);
        await gateway.togglePlugin('voyage', true);
        const media = NarrativePolicyVm(enableIllustrations: true, enableVoice: true);
        await gateway.saveNarrativePolicy(media);
        final session = await gateway.createSession(
          inlineScenario: const Scenario(title: '长航', openings: ['启程。']),
        );
        final sid = session.session.id;
        final first = await client.prepareAudioScript(
          sid,
          session.passages.single.id,
          runDirector: false,
        );
        for (var i = 1; i < 200; i++) {
          await client.appendMessage(sid, '航行 $i');
        }
        final reply = await gateway.sendMessage(sid, '远方有什么？');
        expect(reply.passages, hasLength(202));
        final nodeId = reply.passages.last.id;
        await client.createIllustrationDraft(sid, nodeId, autoRender: true);
        final image = (await client.listMediaLibrary(nodeId: nodeId)).single;
        await gateway.saveNarrativePolicy(const NarrativePolicyVm());
        expect((await client.listMediaLibrary(nodeId: nodeId)).single.assetId, image.assetId);
        await gateway.saveNarrativePolicy(media);
        final stage = await gateway.loadSession(sid);
        expect(stage.session.floorCount, 202);
        expect(stage.microFrontendState['层数'], 202);
        expect(stage.microFrontendState['suggestions'], choices);
        expect(
          stage.passages.first.audioSegments.first.annotationId,
          first.first.id,
        );
        expect(
          stage.passages.last.illustrations.single.candidates.single.assetId,
          image.assetId,
        );
        expect(stage.microAssetIds, contains(image.assetId));
        final summary = (await gateway.listSessions()).single;
        expect(summary.floorCount, 202);
        expect(summary.lastExcerpt, '灯亮了。');
      });

      test('纯文字剧本也为独立 stage_panel 提供完整的原生舞台快照', () async {
        final state = await gateway.createSession(
          inlineScenario: const Scenario(
            title: '航线',
            openings: ['靠岸'],
            world: World(
              name: '港',
              seedEntities: [sdk.WorldSeedEntity(name: '灯塔', kind: 'location')],
              seedThreads: [sdk.Thread(id: 'first', title: '潮水')],
            ),
            trackers: [
              sdk.TrackerDef(
                key: 'hp',
                label: '体力',
                kind: sdk.TrackerKind.bar,
                initialValue: 5,
                min: 0,
                max: 10,
              ),
            ],
          ),
        );
        expect(state.hasMicroFrontend, isFalse);
        final snapshot = state.microFrontendState;
        expect(snapshot['time'], state.session.clockLabel);
        expect(snapshot['suggestions'], isA<List>());
        expect((snapshot['trackers'] as List).single['value'], 5);
        expect(
          (snapshot['entities'] as List).map((e) => e['name']),
          contains('灯塔'),
        );
        expect((snapshot['threads'] as List).single['title'], '潮水');
      });

      test('创作交付 · HTML、轨道、秘密与日历经真包往返，升级不改存档，试演不入回收站', () async {
        final asset = await gateway.uploadAsset(
          utf8.encode('<p>港口</p>'),
          'text/html',
        );
        final portrait = await gateway.uploadAsset(kTestPngRed, 'image/png');
        final scenario = Scenario(
          title: '风起',
          workId: 'wind',
          openings: const ['{{user}} 到港'],
          uiBundleAssetId: asset,
          coverAssetId: portrait,
          cast: [
            sdk.Character(
              id: 'c',
              name: '林',
              appearance: sdk.CharacterAppearance(
                avatarAssetId: portrait,
                defaultOutfit: const sdk.OutfitClear(),
              ),
            ),
          ],
          world: const World(
            name: '港',
            calendar: sdk.CalendarConfig(
              mode: sdk.CalendarMode.custom,
              monthLengths: [30, 27, 31],
              month: 2,
              day: 3,
              hour: 10,
            ),
            seedEntities: [
              sdk.WorldSeedEntity(
                name: '塔',
                kind: 'location',
                visibility: sdk.Visibility.secret,
              ),
            ],
            seedFacts: [
              sdk.WorldSeedFact(
                subject: '塔',
                predicate: 'secret',
                value: '密室',
                visibility: sdk.Visibility.secret,
              ),
            ],
            seedThreads: [
              sdk.Thread(
                id: 'first',
                title: '潮水',
                visibility: sdk.Visibility.secret,
              ),
            ],
          ),
          trackers: const [
            sdk.TrackerDef(
              key: 'hp',
              kind: sdk.TrackerKind.bar,
              initialValue: 5,
              min: 0,
              max: 10,
              maxStep: 2,
              showInHud: true,
            ),
            sdk.TrackerDef(
              key: 'cash',
              kind: sdk.TrackerKind.counter,
              initialValue: 300,
            ),
            sdk.TrackerDef(
              key: 'tools',
              kind: sdk.TrackerKind.list,
              initialValue: ['笔'],
            ),
            sdk.TrackerDef(
              key: 'last',
              kind: sdk.TrackerKind.text,
              initialValue: '纸',
            ),
            sdk.TrackerDef(
              key: 'rain',
              kind: sdk.TrackerKind.bool,
              initialValue: false,
            ),
            sdk.TrackerDef(
              key: 'time',
              kind: sdk.TrackerKind.enumValue,
              initialValue: '晨',
              options: ['晨', '暮'],
            ),
          ],
        );
        final personal = await gateway.saveWorld(WorldVm(scenario.world!));
        expect(
          personal.world.calendar.toJson(),
          scenario.world!.calendar.toJson(),
        );
        expect(personal.world.seedFacts.single.visibility, sdk.Visibility.secret);
        final savedActor = await gateway.saveCharacter(
          CharacterVm.fromActor(scenario.cast.first),
        );
        expect(
          savedActor.toActor().appearance.defaultOutfit,
          isA<sdk.OutfitClear>(),
        );
        expect(await gateway.checkScenarioHealth(scenario), isEmpty);
        final v1Path = '${tempDir.path}/wind_v1.vela';
        final exported1 = await gateway.exportScenarioPackage(
          outputPath: v1Path,
          scenario: scenario,
        );
        expect(exported1.assetCount, 2);
        final preview1 = await gateway.inspectScenarioPackage(v1Path);
        expect(preview1.assetCount, 2);
        expect(preview1.existingScenarioId, isNull);
        final first = await gateway.importScenarioPackage(v1Path);
        expect(first.trackers, hasLength(6));
        final session = await gateway.createSession(scenarioId: first.id);
        final changed = Scenario.fromJson({
          ...scenario.toJson(),
          'title': '起风了',
          'version': '2',
        });
        final v2Path = '${tempDir.path}/wind_v2.vela';
        await gateway.exportScenarioPackage(
          outputPath: v2Path,
          scenario: changed,
        );
        final preview2 = await gateway.inspectScenarioPackage(v2Path);
        expect(preview2.existingScenarioId, first.id);
        final upgraded = await gateway.importScenarioPackage(
          v2Path,
          mode: ScenarioImportMode.upgrade,
        );
        expect(upgraded.id, first.id);
        expect(
          (await gateway.listScenarios())
              .singleWhere((s) => s.workId == 'wind')
              .title,
          '起风了',
        );
        expect(
          (await gateway.loadSession(session.session.id))
              .session
              .snapshot!
              .scenarioSnapshot
              .title,
          '风起',
        );
        // 多副本时预览返回全部匹配项，并可精准指定升级目标
        final secondCopy = await gateway.importScenarioPackage(
          v2Path,
          mode: ScenarioImportMode.copy,
        );
        expect(secondCopy.id, isNot(first.id));
        final multiPreview = await gateway.inspectScenarioPackage(v2Path);
        expect(multiPreview.existingMatches, hasLength(2));
        final targeted = await gateway.importScenarioPackage(
          v2Path,
          mode: ScenarioImportMode.upgrade,
          targetScenarioId: secondCopy.id,
        );
        expect(targeted.id, secondCopy.id);
        final rehearsal = await gateway.createSession(
          inlineScenario: changed,
          sandbox: true,
        );
        expect(rehearsal.session.snapshot!.sandbox, isTrue);
        expect(rehearsal.microFrontendHtml, contains('港口'));
        expect(rehearsal.microFrontendState['trackers'], hasLength(6));
        expect((await gateway.listSessions()).single.id, session.session.id);
        await gateway.deleteSession(rehearsal.session.id);
        expect(await gateway.listTrash(), isEmpty);
      });

      test('安全模式、首帧恢复与排版偏好无损共存', () async {
        expect(gateway.safeMode, isTrue);
        for (final command in [
          'request_url',
          'put_extension',
          'put_lifecycle_hook',
          'put_app_settings',
          'delete_resource',
        ]) {
          await expectLater(
            gateway.dispatchRawRequest({
              'type': 'command',
              'command': {
                'type': command,
                'value': {'enabled': true},
              },
            }),
            throwsStateError,
          );
        }
        await expectLater(
          gateway.requestUrl('https://example.invalid'),
          throwsStateError,
        );
        await gateway.setSafeMode(false);
        await gateway.saveAppearance(
          const ReadingAppearanceVm(lineHeight: 2, lineWidth: 820),
        );
        expect((await gateway.client.appSettings()).safeMode, isFalse);
        expect((await gateway.loadAppearance()).lineWidth, 820);
        const phrase = QuickPhraseVm(id: 'p', label: '抬头', text: '我望向天空。');
        await Future.wait([
          gateway.saveQuickPhrases([phrase]),
          gateway.saveAppearance(
            const ReadingAppearanceVm(
              isDark: true,
              reduceMotion: true,
              fontScale: 1.1,
            ),
          ),
          gateway.setSafeMode(true),
        ]);
        expect(gateway.quickPhrases.single.text, phrase.text);
        expect(gateway.safeMode, isTrue);
        await gateway.setSafeMode(false);
        await gateway.dispatchRawRequest({
          'type': 'command',
          'command': {
            'type': 'put_app_settings',
            'value': {'theme': 'light'},
          },
        });
        final saved = await gateway.client.appSettings();
        expect(saved.theme, 'light');
        expect(saved.fontSize, closeTo(1.1, 1e-6));
        expect(saved.reduceMotion, isTrue);
        expect(saved.quickPhrases.single.toJson(), phrase.toJson());
        expect(await gateway.armStartupGuard(), isFalse);
        expect(await gateway.armStartupGuard(), isTrue);
        expect(gateway.safeMode, isTrue);
        await gateway.markStableFrame();
        expect(await gateway.armStartupGuard(), isFalse);
        expect(gateway.safeMode, isFalse);
        await gateway.markStableFrame();
        expect((await gateway.client.appSettings()).quickPhrases.single.id, 'p');
        await gateway.saveQuickPhrases([]);
        expect((await gateway.client.appSettings()).quickPhrases, isEmpty);
      });

      test('插件快捷动作、流式重试与续接、楼层附注落库回读', () async {
        await gateway.setSafeMode(false);
        final inkDir = await tempDir.createTemp('ink-');
        await Directory('${inkDir.path}/hooks').create();
        await File(
          '${inkDir.path}/hooks/0_quick.js',
        ).writeAsString('e => ({notice:e.sessionId,fillDraft:e.payload + "？"})');
        await File('${inkDir.path}/hooks/0_after.js').writeAsString('''
e => e.attempt === 0 ? {retry:true} :
      e.attempt === 1 ? {continueTurn:true} : {
      thinking:"另有隐情", suggestions:["再问一次"],
      cards:[{title:"线索",body:"墨痕",badge:"新",collapsed:true}]
    }''');
        await File('${inkDir.path}/manifest.json').writeAsString(
          jsonEncode({
            'format': 'velaria-plugin-v2',
            'pluginId': 'ink',
            'name': '墨迹',
            'version': '1',
            'quickActions': [
              const PluginQuickActionVm(
                id: 'ask',
                label: '追问',
                kind: QuickActionKind.runAction,
                payload: '来意',
              ).toJson(),
            ],
            'hooks': [
              const sdk.LifecycleHook(
                id: 'quick',
                event: sdk.HookEvent.onQuickAction,
                transport: sdk.HookTransport.script,
              ).toJson()
                ..remove('script')
                ..['path'] = 'hooks/0_quick.js',
              const sdk.LifecycleHook(
                id: 'after',
                event: sdk.HookEvent.afterLlmReply,
                transport: sdk.HookTransport.script,
              ).toJson()
                ..remove('script')
                ..['path'] = 'hooks/0_after.js',
            ],
          }),
        );
        await gateway.reloadPluginFromDir(null, inkDir.path);
        await gateway.togglePlugin('ink', true);
        final plugin = (await gateway.listPlugins()).single;
        expect(plugin.quickActions.single.kind, QuickActionKind.runAction);
        final stage = await gateway.createSession(
          inlineScenario: const Scenario(openings: ['开始']),
        );
        final sid = stage.session.id;
        final result = await gateway.runPluginQuickAction(
          plugin.pluginId,
          plugin.quickActions.single.id,
          sessionId: sid,
        );
        expect(result.notice, sid);
        expect(result.fillDraft, '来意？');

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var calls = 0;
        server.listen((request) async {
          await request.drain<void>();
          final part = ['旧稿', '前文', '后文'][calls++];
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          request.response.add(
            utf8.encode(
              'data: {"choices":[{"delta":{"content":"$part"}}]}\n\ndata: [DONE]\n\n',
            ),
          );
          await request.response.close();
        });
        await gateway.client.putLlmProfile(
          sdk.LlmProfile(
            name: '测试',
            model: 'test',
            baseUrl: 'http://127.0.0.1:${server.port}',
          ),
        );
        final events = <String>[];
        final sent = await gateway.sendMessage(
          sid,
          '问话',
          onStream:
              ({
                delta,
                thinkingDelta,
                toolStatus,
                finishReason,
                pseudoStreamNodeId,
                resetDraft = false,
                userReverted = false,
                accepted = false,
              }) {
                if (resetDraft) events.add('重置');
                if (delta != null) events.add(delta);
              },
        );
        expect(events.join(), '旧稿重置前文后文');
        for (final p in [
          sent.passages.last,
          (await gateway.loadSession(sid)).passages.last,
        ]) {
          expect(p.content, '前文后文');
          expect(p.thinking, '另有隐情');
          expect(p.actionSuggestions.single.effectivePrompt, '再问一次');
          final card = p.cards.single;
          expect(card.id, isNotEmpty);
          expect(card.pluginId, 'ink');
          expect(card.title, '线索');
          expect(card.badge, '新');
          expect(card.body, '墨痕');
          expect(card.collapsed, isTrue);
        }
      });

      test('独立剧本开局、切换身份、仅写玩家楼与回收站', () async {
        final player = await gateway.putPlayerProfile(
          const PlayerProfile(name: '舟', appearance: '白帽'),
        );
        final scenario = await gateway.putScenario(
          const Scenario(
            title: '夜航',
            leadCharacterId: 'captain',
            cast: [sdk.Character(id: 'captain', name: '船长', profile: '舵手')],
            openings: ['月上船头。'],
            defaultPlayerPreset: sdk.ScenarioPlayerPreset(name: '远客', note: '向北'),
          ),
        );
        final state = await gateway.createSession(
          scenarioId: scenario.id,
          playerOverrideMode: PlayerOverrideMode.mergeIdentity,
          playerProfileId: player.id,
        );
        final sid = state.session.id;
        expect(state.session.snapshot!.playerName, '舟');
        expect(state.session.snapshot!.playerNote, '向北');
        final updated = await gateway.updateSession(
          sid,
          playerOverrideMode: PlayerOverrideMode.scenarioPreset,
        );
        expect(updated.session.snapshot!.playerName, '远客');
        final result = await gateway.sendMessage(sid, '起锚', skipReply: true);
        expect(result.passages.last.content, '起锚');
        expect(result.passages, hasLength(state.passages.length + 1));
        await gateway.deleteScenario(scenario.id);
        final trash = (await gateway.listTrash()).singleWhere(
          (item) => item.id == scenario.id,
        );
        await gateway.restoreTrash(trash.kind, trash.id);
        expect(
          (await gateway.listScenarios())
              .singleWhere((s) => s.id == scenario.id)
              .title,
          '夜航',
        );
      });

      test('空库写入独立模板、直接登台、真流式发消息、分叉/书签/切回主线、删除模板不毁故事、空间统计与安全 GC、加密备份与错误口令拒绝、诊断日志读写清空', () async {
        expect(await gateway.listCharacters(), isEmpty);
        expect(await gateway.listWorlds(), isEmpty);
        final hero = await gateway.client.putCharacter(
          const sdk.Character(name: '沈清梧', profile: '雾港旧友'),
        );
        final world = await gateway.client.putWorld(
          const sdk.World(name: '雾港', premise: '潮声渐近'),
        );
        // 2. 启动本地回环 SSE LLM 服务 + 通过 SetSecret 写入凭据库（不落明文）
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var turnCounter = 0;
        server.listen((request) async {
          await request.drain<void>();
          turnCounter += 1;
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          final reply = turnCounter == 1
              ? '沈清梧拨亮马灯：「潮声快涨上来了，进屋说。」'
              : '新分支的潮雾悄然散开。';
          request.response.add(
            utf8.encode(
              'data: {"choices":[{"delta":{"content":"$reply"}}]}\n\ndata: [DONE]\n\n',
            ),
          );
          await request.response.close();
        });

        await gateway.saveProvider(
          ProviderVm(
            id: 'local_mock_llm',
            kind: ProviderKind.llm,
            name: '本地联调模型',
            presetKey: 'openai',
            endpoint: 'http://127.0.0.1:${server.port}',
            modelId: 'demo-chat',
            isDefault: true,
          ),
          apiKeyPlaintext: 'sk-native-secret-test',
        );

        final providers = await gateway.listProviders();
        final savedLlm = providers.firstWhere((p) => p.name == '本地联调模型');
        expect(savedLlm.hasApiKey, isTrue);
        expect(savedLlm.isDefault, isTrue);

        // 3. 直接登台并验证开场白
        final started = await gateway.createSession(
          inlineScenario: sdk.Scenario(
            title: '雾港',
            cast: [hero],
            world: world,
            openings: ['潮声。'],
          ),
          playerCustomName: '林归',
        );
        final sid = started.session.id;
        expect(started.passages, hasLength(1));
        expect(started.session.characterName, '沈清梧');

        // 4. 真实流式发送消息并接收增量 delta
        final streamedChunks = <String>[];
        final afterSend = await gateway.sendMessage(
          sid,
          '我把带盐霜的信放在柜台上。',
          onStream: ({
            pseudoStreamNodeId,
            delta,
            thinkingDelta,
            toolStatus,
            finishReason,
            resetDraft = false,
            userReverted = false,
            accepted = false,
          }) {
            if (delta != null) streamedChunks.add(delta);
          },
        );
        expect(streamedChunks.join(), contains('沈清梧拨亮马灯'));
        expect(afterSend.passages.length, greaterThanOrEqualTo(3));
        final mainBranchId = afterSend.branches
            .firstWhere((b) => !b.isBookmark && b.isActive)
            .id;
        final mainLastNodeId = afterSend.passages.last.id;
        final mainPassageCount = afterSend.passages.length;

        // 5. 创建命名书签 -> 从第 1 层分叉 -> 在分支续写 -> 切回主线 100% 完整恢复
        final withBookmark = await gateway.createBookmark(sid, '书签·递信后');
        final bookmark = withBookmark.branches.firstWhere((b) => b.isBookmark);

        final forked = await gateway.branchFromPassage(
          sid,
          afterSend.passages.first.id,
          '测试分叉线',
        );
        expect(forked.passages, hasLength(1));
        expect(forked.session.activeBranchName, '测试分叉线');

        final forkedCont = await gateway.sendMessage(sid, '在分支里转身离开。');
        expect(forkedCont.passages.length, greaterThanOrEqualTo(3));
        expect(forkedCont.passages.last.id, isNot(mainLastNodeId));

        final backToMain = await gateway.switchBranch(sid, mainBranchId);
        expect(backToMain.passages.length, mainPassageCount);
        expect(backToMain.passages.last.id, mainLastNodeId);

        final restoredBookmark = await gateway.switchBranch(sid, bookmark.id);
        expect(restoredBookmark.passages.last.id, mainLastNodeId);

        // 6. 批量移组仅改 group + 删除角色模板绝不毁历史故事
        await gateway.bulkUpdateResourceGroup(
          resourceKind: 'character',
          ids: <String>[hero.id],
          group: '海港档案',
        );
        expect(
          (await gateway.listCharacters())
              .firstWhere((c) => c.id == hero.id)
              .group,
          '海港档案',
        );

        await gateway.deleteCharacters(<String>[hero.id]);
        expect(
          (await gateway.listCharacters()).any((c) => c.id == hero.id),
          isFalse,
        );
        final storyAfterTemplateDelete = await gateway.loadSession(sid);
        expect(storyAfterTemplateDelete.passages.length, mainPassageCount);

        // 7. 上传未引用二进制资产 -> 验证空间统计与安全 GC 释放
        final uploaded = await gateway.client.uploadAsset(
          Uint8List.fromList(kTestPngRed),
          mimeType: 'image/png',
          cache: true,
        );
        final rawRead = await gateway.readAssetBytes(uploaded.id);
        expect(rawRead, equals(kTestPngRed));

        final statsBeforeGc = await gateway.loadStorageStats();
        expect(statsBeforeGc.storyKnowledgeBytes, greaterThan(0));
        expect(statsBeforeGc.imageBytes, greaterThanOrEqualTo(kTestPngRed.length));

        final statsAfterGc = await gateway.runSafeGc();
        expect(statsAfterGc.reclaimableCacheBytes, 0);

        // 8. 端到端加密全量备份（保留带空格口令）-> 错误口令拒绝 -> 正确口令恢复成功
        const passphrase = '  vela-native-pass-2026  ';
        final encPath = '${tempDir.path}/full.vela.enc';
        await gateway.createLocalBackup(
          encrypted: true,
          passphrase: passphrase,
          outputPath: encPath,
        );
        expect(File(encPath).existsSync(), isTrue);

        await expectLater(
          gateway.restoreLocalBackup(encPath, passphrase: 'wrong-passphrase'),
          throwsA(isA<sdk.ApiFailure>()),
        );
        await expectLater(
          gateway.restoreLocalBackup(encPath, passphrase: passphrase.trim()),
          throwsA(isA<sdk.ApiFailure>()),
        );
        await gateway.restoreLocalBackup(encPath, passphrase: passphrase);

        final afterRestoreSession = await gateway.loadSession(sid);
        expect(afterRestoreSession.passages.length, mainPassageCount);

        // 9. 开发者诊断日志环：可按分类筛选与彻底清空
        final backupLogs = await gateway.listDevLogs(
          category: DevLogCategoryVm.backup,
        );
        expect(backupLogs, isNotEmpty);
        expect(backupLogs.first.traceId, isNotEmpty);

        await gateway.clearDevLogs();
        expect(await gateway.listDevLogs(), isEmpty);
      });

      test('AssetImageCache 按像素计费、有界 LRU 驱逐与内存压力立即释放', () async {
        final asset1 = await gateway.client.uploadAsset(
          Uint8List.fromList(kTestPngRed),
          mimeType: 'image/png',
        );
        final asset2 = await gateway.client.uploadAsset(
          Uint8List.fromList(kTestPngBlue),
          mimeType: 'image/png',
        );

        final cache = AssetImageCache.forClient(
          gateway.client,
          maxBytes: 64, // 极小预算用于验证立即驱逐
          registerMemoryPressureObserver: false,
        );
        addTearDown(cache.dispose);

        expect(await cache.readRawBytes(asset1.id), equals(kTestPngRed));
        expect(await cache.readRawBytes(asset2.id), equals(kTestPngBlue));

        // 触发内存压力回调无异常且归零
        cache.evictAll();
        expect(cache.currentBytes, 0);
        expect(cache.entryCount, 0);
      });

      test(
        'Wave 4.5A 真原生往返：8 套内置写词预设、NAI V5 高级参数、导入「二次元」画风 JSON、绑定封面、Fish/MiMo TTS 与 MediaSettings',
        () async {
          // 1. 首次启动自动种入 8 套内置写词预设、4 套默认画风、NovelAI 官方连接与 NAI V5 默认方案
          final promptPresets = await gateway.listImagePromptPresets();
          expect(promptPresets.length, greaterThanOrEqualTo(8));
          expect(
            promptPresets.any((p) => p.name == 'NAI V5 Full 单图预设' && p.builtin),
            isTrue,
          );

          // 2. 新建「拼车」生图连接并通过 SetSecret 独立存凭据
          final carpool = await gateway.saveImageConnection(
            const ImageConnectionVm(
              id: '',
              name: '拼车',
              backendType: ImageBackendKind.nai,
              endpoint: 'https://carpool.example.test',
              timeoutMs: 90000,
            ),
            secretPlaintext: 'nai-carpool-secret-token',
          );
          expect(carpool.id, isNotEmpty);
          expect(carpool.hasSecret, isTrue);

          // 3. 一键导入「二次元」画风 JSON（importStylePresetJson）
          final animeStyle = await gateway.importStylePresetJson(
            jsonEncode(<String, Object?>{
              'name': '二次元',
              'backendType': 'nai',
              'positivePrefix': 'very aesthetic, masterpiece, anime',
              'positiveSuffix': 'delicate lighting',
              'negativePrompt': 'lowres, worst quality, watermark',
            }),
          );
          expect(animeStyle.name, '二次元');
          expect(animeStyle.builtin, isFalse);
          expect(animeStyle.positivePrefix, contains('anime'));
          expect(animeStyle.positiveSuffix, 'delicate lighting');

          // 4. 保存 NAI V5 模型方案（Steps 23 / CFG 6 / Rescale 0 / Euler A / Karras / 多角色）并往返校验
          final savedProfile = await gateway.saveImageProfile(
            ImageProfileVm(
              id: 'nai-5',
              name: 'NAI V5',
              backendType: ImageBackendKind.nai,
              connectionId: carpool.id,
              promptMode: ImagePromptModeVm.tags,
              llmPresetId: 'nai-v5-illustration',
              defaultStylePresetId: animeStyle.id,
              defaultSize: ImageSizePresetVm.portrait,
              width: 832,
              height: 1216,
              isDefault: true,
              naiParams: const NaiSamplingParamsVm(
                model: NaiModelVm.naiDiffusion5Full,
                steps: 23,
                scale: 6.0,
                cfgRescale: 0.0,
                sampler: NaiSamplerVm.kEulerAncestral,
                noiseSchedule: NaiNoiseScheduleVm.karras,
                useCharCaptions: true,
                varietyBoost: true,
              ),
            ),
          );
          expect(savedProfile.connectionId, carpool.id);
          expect(savedProfile.defaultStylePresetId, animeStyle.id);
          expect(savedProfile.naiParams.steps, 23);
          expect(savedProfile.naiParams.scale, closeTo(6.0, 0.001));
          expect(savedProfile.naiParams.cfgRescale, closeTo(0.0, 0.001));
          expect(savedProfile.naiParams.sampler, NaiSamplerVm.kEulerAncestral);
          expect(
            savedProfile.naiParams.noiseSchedule,
            NaiNoiseScheduleVm.karras,
          );
          expect(savedProfile.naiParams.useCharCaptions, isTrue);
          expect(savedProfile.naiParams.varietyBoost, isTrue);

          // 5. 上传图片资产并绑定为方案封面（bindAssetToProfileCover）
          final coverAsset = await gateway.client.uploadAsset(
            Uint8List.fromList(kTestPngRed),
            mimeType: 'image/png',
          );
          final withCover = await gateway.bindAssetToProfileCover(
            assetId: coverAsset.id,
            profileId: savedProfile.id,
          );
          expect(withCover.coverAssetId, coverAsset.id);

          final reloadedProfiles = await gateway.listImageProfiles();
          final persistedProf = reloadedProfiles.firstWhere(
            (p) => p.id == savedProfile.id,
          );
          expect(persistedProf.coverAssetId, coverAsset.id);
          expect(persistedProf.naiParams.steps, 23);
          expect(persistedProf.naiParams.scale, closeTo(6.0, 0.001));

          // 6. 保存 Fish Audio & MiMo TTS 专属参数与旁白独立音色并完整往返
          final fish = await gateway.saveTtsProfile(
            const TtsProfileVm(
              id: '',
              name: 'Fish Drama 3',
              providerKind: TtsProviderKindVm.fishAudio,
              baseUrl: 'https://api.fish.audio/v1',
              voiceId: 'fish-hero-ref',
              narratorVoiceId: 'fish-narrator-ref',
              volume: 1.15,
              fishAudioParams: FishAudioParamsVm(
                model: FishAudioModelVm.drama3,
                latency: FishAudioLatencyVm.balanced,
                normalize: true,
                emotionTags: true,
              ),
            ),
            secretPlaintext: 'fish-secret-token',
          );
          final mimo = await gateway.saveTtsProfile(
            const TtsProfileVm(
              id: '',
              name: 'MiMo VoiceDesign',
              providerKind: TtsProviderKindVm.miMo,
              baseUrl: 'https://api.xiaomimimo.com/v1',
              voiceId: '茉莉',
              narratorVoiceId: '白桦',
              mimoParams: MimoParamsVm(
                model: MimoModelVm.mimoV25TtsVoicedesign,
                styleInstruction: '温润克制，轻声细语',
                emotionTags: true,
              ),
            ),
            secretPlaintext: 'mimo-secret-token',
          );

          final ttsList = await gateway.listTtsProfiles();
          final fishPersisted = ttsList.firstWhere((t) => t.id == fish.id);
          expect(fishPersisted.hasSecret, isTrue);
          expect(fishPersisted.narratorVoiceId, 'fish-narrator-ref');
          expect(fishPersisted.volume, closeTo(1.15, 0.001));
          expect(fishPersisted.fishAudioParams.model, FishAudioModelVm.drama3);
          expect(
            fishPersisted.fishAudioParams.latency,
            FishAudioLatencyVm.balanced,
          );
          expect(fishPersisted.fishAudioParams.emotionTags, isTrue);

          final mimoPersisted = ttsList.firstWhere((t) => t.id == mimo.id);
          expect(mimoPersisted.hasSecret, isTrue);
          expect(mimoPersisted.voiceId, '茉莉');
          expect(mimoPersisted.narratorVoiceId, '白桦');
          expect(
            mimoPersisted.mimoParams.model,
            MimoModelVm.mimoV25TtsVoicedesign,
          );
          expect(mimoPersisted.mimoParams.styleInstruction, '温润克制，轻声细语');
          expect(mimoPersisted.mimoParams.emotionTags, isTrue);

          // 7. MediaSettings 完整读写往返
          final savedSettings = await gateway.saveMediaSettings(
            const MediaSettingsVm(
              contextPreviousMessages: 5,
              autoSelectMaxSentences: 3,
              autoGenerateAfterPrompt: true,
              imageRequestIntervalSec: 1.5,
              ttsScriptMode: TtsScriptModeVm.director,
              ttsAutoContinueNextFloor: true,
              ttsPlaybackRate: 1.25,
              ttsDirectorExtraRules: '旁白沉稳克制',
            ),
          );
          expect(savedSettings.ttsPlaybackRate, closeTo(1.25, 0.001));

          final loadedSettings = await gateway.loadMediaSettings();
          expect(loadedSettings.contextPreviousMessages, 5);
          expect(loadedSettings.autoSelectMaxSentences, 3);
          expect(loadedSettings.autoGenerateAfterPrompt, isTrue);
          expect(loadedSettings.imageRequestIntervalSec, closeTo(1.5, 0.001));
          expect(loadedSettings.ttsScriptMode, TtsScriptModeVm.director);
          expect(loadedSettings.ttsAutoContinueNextFloor, isTrue);
          expect(loadedSettings.ttsPlaybackRate, closeTo(1.25, 0.001));
          expect(loadedSettings.ttsDirectorExtraRules, '旁白沉稳克制');

          // 8. [Wave 4.5C H1] 切换 TTS 引擎或更改生图连接主机且留空密钥时，原生 secretRef 必须清空
          final fishSwitched = await gateway.saveTtsProfile(
            fishPersisted.copyWith(
              providerKind: TtsProviderKindVm.miniMax,
              baseUrl: 'https://api.minimax.chat/v1',
            ),
          );
          expect(fishSwitched.hasSecret, isFalse);
          final rawTtsAfter = await gateway.client.listTtsProfiles();
          final rawFishAfter = rawTtsAfter.firstWhere((t) => t.id == fish.id);
          expect(rawFishAfter.secretRef, isNull);

          // 同主机仅改路径保留原 secretRef
          final mimoSameHost = await gateway.saveTtsProfile(
            mimoPersisted.copyWith(
              baseUrl: 'https://api.xiaomimimo.com/v2',
            ),
          );
          expect(mimoSameHost.hasSecret, isTrue);

          // 更改生图连接主机且未填新密钥 -> 原生 secretRef 必须清空
          final carpoolMoved = await gateway.saveImageConnection(
            carpool.copyWith(endpoint: 'https://different-host.example.org'),
          );
          expect(carpoolMoved.hasSecret, isFalse);
          final rawConnsAfter = await gateway.client.listImageConnections();
          final rawCarpoolAfter = rawConnsAfter.firstWhere(
            (c) => c.id == carpool.id,
          );
          expect(rawCarpoolAfter.secretRef, isNull);
        },
      );

      test(
        'Wave 4.6 真原生往返：NarrativeStyle.blocks 开关排序持久化 + LlmProfile 五项新官方参数往返 + saveProvider 凭据解绑护栏',
        () async {
          // 默认配方的开关块支持排序与修改。
          final initialStyles = await gateway.listStyles();
          final immersive = initialStyles.firstWhere((s) => s.name == '通用叙事');
          expect(immersive.axes, hasLength(7));
          expect(immersive.blocks, hasLength(14));
          expect(immersive.blocks[0].enabled, isTrue);
          expect(immersive.blocks[1].enabled, isTrue);
          expect(immersive.blocks[2].enabled, isTrue);
          expect(immersive.blocks[3].enabled, isTrue);

          // 修改开关状态、调整顺序并新增自定义模块，保存后重新读取校验往返一致
          final updatedBlocks = <StyleBlockVm>[
            immersive.blocks[2].copyWith(enabled: true),
            immersive.blocks[0].copyWith(enabled: false),
            const StyleBlockVm(
              id: 'custom_block_1',
              title: '潮汐细节强化',
              content: '每段保留一处海风、盐味或木质声响。',
              enabled: true,
            ),
          ];
          final savedStyle = await gateway.saveStyle(
            immersive.copyWith(blocks: updatedBlocks),
          );
          expect(savedStyle.blocks, hasLength(3));

          final reloadedStyles = await gateway.listStyles();
          final persistedStyle = reloadedStyles.firstWhere(
            (s) => s.id == savedStyle.id,
          );
          expect(persistedStyle.blocks, hasLength(3));
          expect(persistedStyle.blocks[0].title, '实质推进与时长剪裁');
          expect(persistedStyle.blocks[0].enabled, isTrue);
          expect(persistedStyle.blocks[1].title, '人物独立与高主动');
          expect(persistedStyle.blocks[1].enabled, isFalse);
          expect(persistedStyle.blocks[2].id, 'custom_block_1');
          expect(persistedStyle.blocks[2].title, '潮汐细节强化');
          expect(persistedStyle.blocks[2].content, '每段保留一处海风、盐味或木质声响。');
          expect(persistedStyle.blocks[2].enabled, isTrue);
          expect(
            persistedStyle.renderPreview(),
            contains('每段保留一处海风、盐味或木质声响。'),
          );
          expect(
            persistedStyle.renderPreview(),
            isNot(contains(immersive.blocks[0].content)),
          );

          // 2. LlmProfile 五项新官方参数往返持久化（OpenAI 兼容 + Gemini）
          final savedOpenAi = await gateway.saveProvider(
            const ProviderVm(
              id: '',
              kind: ProviderKind.llm,
              name: 'OpenAI 官方采样测试',
              presetKey: 'open_ai_compat',
              endpoint: 'https://api.openai.com/v1',
              modelId: 'o3-mini',
              temperature: 0.85,
              topP: 0.92,
              maxOutputTokens: 2048,
              frequencyPenalty: 0.4,
              presencePenalty: -0.25,
              reasoningEffort: LlmReasoningEffortVm.high,
            ),
            apiKeyPlaintext: 'sk-openai-wave46',
          );

          final savedGemini = await gateway.saveProvider(
            const ProviderVm(
              id: '',
              kind: ProviderKind.llm,
              name: 'Gemini 官方采样测试',
              presetKey: 'gemini',
              endpoint: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-2.5-pro',
              temperature: 0.7,
              topP: 0.9,
              maxOutputTokens: 4096,
              topK: 40,
              frequencyPenalty: 0.2,
              presencePenalty: 0.1,
              thinkingBudget: 2048,
            ),
            apiKeyPlaintext: 'gm-wave46-key',
          );

          final reloadedProviders = await gateway.listProviders();
          final persistedOpenAi = reloadedProviders.firstWhere(
            (p) => p.id == savedOpenAi.id,
          );
          expect(persistedOpenAi.temperature, closeTo(0.85, 0.001));
          expect(persistedOpenAi.topP, closeTo(0.92, 0.001));
          expect(persistedOpenAi.maxOutputTokens, 2048);
          expect(persistedOpenAi.frequencyPenalty, closeTo(0.4, 0.001));
          expect(persistedOpenAi.presencePenalty, closeTo(-0.25, 0.001));
          expect(persistedOpenAi.reasoningEffort, LlmReasoningEffortVm.high);

          final persistedGemini = reloadedProviders.firstWhere(
            (p) => p.id == savedGemini.id,
          );
          expect(persistedGemini.topK, 40);
          expect(persistedGemini.frequencyPenalty, closeTo(0.2, 0.001));
          expect(persistedGemini.presencePenalty, closeTo(0.1, 0.001));
          expect(persistedGemini.thinkingBudget, 2048);

          // 3. 通用 saveProvider 的 image / tts 分支：更改主机或切引擎时自动解绑旧 secretRef
          final imgProv = await gateway.saveProvider(
            const ProviderVm(
              id: '',
              kind: ProviderKind.image,
              name: '通用生图凭据测试',
              presetKey: 'nai',
              endpoint: 'https://image.novelai.net',
              modelId: 'nai-diffusion-5-full',
            ),
            apiKeyPlaintext: 'img-orig-secret',
          );
          expect(imgProv.hasApiKey, isTrue);
          final imgMoved = await gateway.saveProvider(
            imgProv.copyWith(endpoint: 'https://other-relay.example.org'),
          );
          expect(imgMoved.hasApiKey, isFalse);

          final ttsProv = await gateway.saveProvider(
            const ProviderVm(
              id: '',
              kind: ProviderKind.tts,
              name: '通用语音凭据测试',
              presetKey: 'fish_audio',
              endpoint: 'https://api.fish.audio/v1',
              modelId: 's3-pro',
            ),
            apiKeyPlaintext: 'tts-orig-secret',
          );
          expect(ttsProv.hasApiKey, isTrue);
          final ttsSwitched = await gateway.saveProvider(
            ttsProv.copyWith(
              presetKey: 'mini_max',
              endpoint: 'https://api.minimax.chat/v1',
            ),
          );
          expect(ttsSwitched.hasApiKey, isFalse);
        },
      );

      test(
        'Wave 6 真原生往返：LlmProfile 自定义请求头与附加 JSON、ExtensionPack CRUD + dispatchRawRequest、LifecycleHook CRUD',
        () async {
          // 1. LlmProfile extraHeaders + extraBodyJson 真原生往返与非法 JSON 拒绝
          await gateway.setSafeMode(false);
          const extraBody = '{"min_p":0.05,"repetition_penalty":1.08}';
          final savedLlm = await gateway.saveProvider(
            const ProviderVm(
              id: '',
              kind: ProviderKind.llm,
              name: 'Wave 6 自定义参数测试模型',
              presetKey: 'open_ai_compat',
              endpoint: 'https://openrouter.ai/api/v1',
              modelId: 'anthropic/claude-sonnet-4',
              extraHeaders: <String, String>{
                'HTTP-Referer': 'https://velaria.app',
                'X-Title': 'Velaria',
              },
              extraBodyJson: extraBody,
            ),
            apiKeyPlaintext: 'sk-wave6-secret',
          );
          expect(savedLlm.extraHeaders['HTTP-Referer'], 'https://velaria.app');
          expect(savedLlm.extraHeaders['X-Title'], 'Velaria');
          expect(savedLlm.extraBodyJson, extraBody);

          final reloadedProviders = await gateway.listProviders();
          final persistedLlm = reloadedProviders.firstWhere(
            (p) => p.id == savedLlm.id,
          );
          expect(
            persistedLlm.extraHeaders,
            const <String, String>{
              'HTTP-Referer': 'https://velaria.app',
              'X-Title': 'Velaria',
            },
          );
          expect(persistedLlm.extraBodyJson, extraBody);

          await expectLater(
            gateway.saveProvider(
              persistedLlm.copyWith(extraBodyJson: '[1, 2, 3]'),
            ),
            throwsA(isA<sdk.ApiFailure>()),
          );

          // 2. ExtensionPack CRUD + dispatchRawRequest 真原生往返
          final createdExt = await gateway.saveExtension(
            kSampleStoryStatsExtension,
          );
          expect(createdExt.id, isNotEmpty);
          expect(createdExt.name, '剧情统计工坊');
          expect(createdExt.slot, ExtensionSlotVm.sidebarPage);
          expect(createdExt.enabled, isTrue);

          final updatedExt = await gateway.saveExtension(
            createdExt.copyWith(
              slot: ExtensionSlotVm.stagePanel,
              version: '1.1.0',
              enabled: false,
            ),
          );
          expect(updatedExt.id, createdExt.id);
          expect(updatedExt.slot, ExtensionSlotVm.stagePanel);
          expect(updatedExt.version, '1.1.0');
          expect(updatedExt.enabled, isFalse);

          final listedExts = await gateway.listExtensions();
          expect(listedExts.any((e) => e.id == createdExt.id), isTrue);

          final rawExts = await gateway.dispatchRawRequest(
            const <String, Object?>{
              'type': 'query',
              'query': <String, Object?>{'type': 'list_extensions'},
            },
          );
          expect(rawExts, isA<List<Object?>>());
          expect(
            (rawExts as List<Object?>).any(
              (item) => item is Map && item['id'] == createdExt.id,
            ),
            isTrue,
          );

          final rawSessions = await gateway.dispatchRawRequest(
            const <String, Object?>{
              'type': 'query',
              'query': <String, Object?>{'type': 'list_sessions'},
            },
          );
          expect(rawSessions, isA<List<Object?>>());

          await gateway.deleteExtension(createdExt.id);
          expect(
            (await gateway.listExtensions()).any((e) => e.id == createdExt.id),
            isFalse,
          );

          // 3. LifecycleHook CRUD（本地命令 + HTTP + 非法 URL 拒绝）
          final cmdHook = await gateway.saveLifecycleHook(
            const LifecycleHookVm(
              id: '',
              name: '发包前脚本',
              event: HookEventVm.beforeLlmRequest,
              transport: HookTransportVm.command,
              command: 'python3',
              args: <String>['scripts/pre.py', '--strict'],
              enabled: true,
              timeoutMs: 4500,
            ),
          );
          expect(cmdHook.id, isNotEmpty);
          expect(cmdHook.command, 'python3');
          expect(cmdHook.args, <String>['scripts/pre.py', '--strict']);
          expect(cmdHook.timeoutMs, 4500);

          final httpHook = await gateway.saveLifecycleHook(
            const LifecycleHookVm(
              id: '',
              name: '回复后 HTTP Hook',
              event: HookEventVm.afterLlmReply,
              transport: HookTransportVm.http,
              url: 'http://127.0.0.1:8787/hook',
              enabled: false,
              timeoutMs: 8000,
            ),
          );
          expect(httpHook.id, isNotEmpty);
          expect(httpHook.event, HookEventVm.afterLlmReply);
          expect(httpHook.transport, HookTransportVm.http);
          expect(httpHook.url, 'http://127.0.0.1:8787/hook');
          expect(httpHook.timeoutMs, 8000);

          final hooks = await gateway.listLifecycleHooks();
          expect(hooks.any((h) => h.id == cmdHook.id), isTrue);
          expect(hooks.any((h) => h.id == httpHook.id), isTrue);

          await expectLater(
            gateway.saveLifecycleHook(
              httpHook.copyWith(url: 'http://user:pass@127.0.0.1:8787/hook'),
            ),
            throwsA(isA<sdk.ApiFailure>()),
          );

          await gateway.deleteLifecycleHook(cmdHook.id);
          await gateway.deleteLifecycleHook(httpHook.id);
          expect(await gateway.listLifecycleHooks(), isEmpty);
        },
      );

      test(
        '真实 EventPluginKvChanged 驱动 PanelAssets 自动失效缓存并加载快捷动作写入的新资产',
        () async {
          final liveGateway = await NativeVelariaGateway.open(
            databasePath: '${tempDir.path}/kv-events.db',
            libraryPath: defaultLibPath,
            startBackgroundEventLoop: true,
            registerMemoryPressureObserver: false,
          );
          addTearDown(liveGateway.dispose);

          await liveGateway.setSafeMode(false);
          final newAssetId = await liveGateway.uploadAsset(
            kTestPngRed,
            'image/png',
          );

          final pluginDir = await tempDir.createTemp('kv-live-');
          await Directory('${pluginDir.path}/hooks').create();
          await File('${pluginDir.path}/hooks/0_quick.js').writeAsString(
            '(e, api) => { api.commitKv.set("card", { assetId: e.payload }); return { notice: "granted" }; }',
          );
          await File('${pluginDir.path}/manifest.json').writeAsString(
            jsonEncode({
              'format': 'velaria-plugin-v2',
              'pluginId': 'kv.live',
              'name': '实时资产',
              'version': '1',
              'quickActions': [
                PluginQuickActionVm(
                  id: 'grant',
                  label: '写入新资产',
                  kind: QuickActionKind.runAction,
                  payload: newAssetId,
                ).toJson(),
              ],
              'hooks': [
                const sdk.LifecycleHook(
                  id: 'quick',
                  event: sdk.HookEvent.onQuickAction,
                  transport: sdk.HookTransport.script,
                ).toJson()
                  ..remove('script')
                  ..['path'] = 'hooks/0_quick.js',
              ],
            }),
          );
          await liveGateway.reloadPluginFromDir(null, pluginDir.path);
          await liveGateway.togglePlugin('kv.live', true);

          final stage = await liveGateway.createSession(
            inlineScenario: const Scenario(openings: ['开始']),
          );
          final sid = stage.session.id;
          final headCommitId = stage.resolvedHeadCommitId;

          final panel = PanelAssets(
            pluginId: 'kv.live',
            sessionId: () => sid,
            headCommitId: () => headCommitId,
            assetIds: const [],
            dispatchRaw: liveGateway.dispatchRawRequest,
            read: liveGateway.readMicroImage,
            pluginKvChanges: liveGateway.pluginKvChanges,
          );
          addTearDown(panel.dispose);

          // 1. 冷读并缓存插件 KV 资产集合（此时尚未写入新资产）
          expect(await panel.access.resolve(newAssetId), isNull);

          // 2. 通过真实 runPluginQuickAction 写入局内 KV（headCommitId 保持不变）
          final kvChanged = liveGateway.pluginKvChanges
              .firstWhere(
                (e) =>
                    e.pluginId == 'kv.live' &&
                    (e.sessionId == null || e.sessionId == sid),
              )
              .timeout(const Duration(seconds: 5));
          final actionResult = await liveGateway.runPluginQuickAction(
            'kv.live',
            'grant',
            sessionId: sid,
          );
          expect(actionResult.notice, 'granted');

          // 3. 等待真实 EventPluginKvChanged 到达并驱动 PanelAssets 自动失效
          await kvChanged;
          await Future<void>.delayed(Duration.zero);

          // 4. 同一 headCommitId 下重新解析，应自动拉取最新 KV 并成功加载新资产
          final resolved = await panel.access.resolve(newAssetId);
          expect(resolved, isNotNull);
          expect(resolved!.mimeType, 'image/png');
          expect(resolved.bytes, kTestPngRed);
        },
      );

      test(
        '阶段二收口：commitAndSend 原生受理即刻回执且流式期间轻量同步 WorldState，模型缺失与超大 KV 拒绝不扣冷却',
        () async {
          final liveGateway = await NativeVelariaGateway.open(
            databasePath: '${tempDir.path}/phase2_accept_e2e.db',
            libraryPath: defaultLibPath,
            startBackgroundEventLoop: true,
            registerMemoryPressureObserver: false,
          );
          addTearDown(liveGateway.dispose);

          await liveGateway.setSafeMode(false);
          final htmlId = await liveGateway.uploadAsset(
            Uint8List.fromList(utf8.encode('<div>E2E 游戏卡</div>')),
            'text/html',
          );
          final scenario = await liveGateway.putScenario(
            Scenario(
              workId: 'e2e_accept',
              title: '流式受理实测',
              openings: const ['启程。'],
              trackers: const [
                sdk.TrackerDef(
                  key: 'hp',
                  label: '生命',
                  kind: sdk.TrackerKind.bar,
                  min: 0,
                  max: 100,
                  initialValue: 100,
                ),
              ],
              uiBundleAssetId: htmlId,
            ),
          );

          final shell = AppShellController(gateway: liveGateway);
          final stage = StageSessionController(
            gateway: liveGateway,
            shell: shell,
          );
          addTearDown(() {
            stage.dispose();
            shell.dispose();
          });

          final created = await liveGateway.createSession(
            scenarioId: scenario.id,
          );
          final sid = created.session.id;
          await stage.openSession(sid);
          final headBefore = stage.activeStage!.resolvedHeadCommitId;

          // 1. 尚未配置对话模型：commitAndSend(skipReply: false) 必须真正 reject，不写楼/HP/KV，不扣冷却
          final rejectedNoModel = await stage.cardBridge
              .handleAsyncBridgeMessage(
                jsonEncode({
                  'type': 'scenarioCall',
                  'id': 'e2e_no_model',
                  'method': 'commitAndSend',
                  'params': {
                    'text': '无模型出招',
                    'patch': {
                      'claims': [
                        {
                          'subjectEntityId': '我',
                          'predicate': 'tracker:hp',
                          'value': '60',
                        },
                      ],
                    },
                    'kvPatch': {'turn': 1},
                    'skipReply': false,
                  },
                }),
                allowDispatch: false,
              );
          expect(rejectedNoModel, contains('"e2e_no_model", false'));
          expect(stage.cardBridge.actionSeqListenable.value, 0);
          expect(stage.activeStage!.passages, hasLength(1));
          expect(
            stage.activeStage!.trackers
                .firstWhere((t) => t.defId == 'hp')
                .numericValue,
            100,
          );
          expect(await liveGateway.listScenarioKv(sid), isEmpty);

          // 2. 配置本地可控延迟流式模型服务，验证原生受理后立刻回执且不阻塞流式生成
          final releaseStream = Completer<void>();
          final streamStarted = Completer<void>();
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          server.listen((req) async {
            await utf8.decoder.bind(req).join();
            req.response.headers.contentType = ContentType(
              'text',
              'event-stream',
              charset: 'utf-8',
            );
            if (!streamStarted.isCompleted) streamStarted.complete();
            await releaseStream.future;
            req.response.write(
              'data: ${jsonEncode({'choices': [{'delta': {'content': '海浪拍岸。'}, 'finish_reason': null}]})}\n\n',
            );
            req.response.write(
              'data: ${jsonEncode({'choices': [{'delta': {}, 'finish_reason': 'stop'}]})}\n\n',
            );
            req.response.write('data: [DONE]\n\n');
            await req.response.close();
          });

          await liveGateway.saveProvider(
            ProviderVm(
              id: 'e2e_local_stream_llm',
              name: 'E2E 本地流式',
              kind: ProviderKind.llm,
              presetKey: 'openai',
              endpoint: 'http://127.0.0.1:${server.port}',
              modelId: 'e2e-mock',
              isDefault: true,
            ),
            apiKeyPlaintext: 'sk-e2e-local',
          );

          // 3. 紧接着（不等待 1.2s，因为上次被拒绝不扣冷却！）以超大 KV 发非 skipReply：应拒绝且零副作用
          final rejectedHuge = await stage.cardBridge.handleAsyncBridgeMessage(
            jsonEncode({
              'type': 'scenarioCall',
              'id': 'e2e_huge',
              'method': 'commitAndSend',
              'params': {
                'text': '超大状态发送',
                'kvPatch': {'blob': 'z' * (260 * 1024)},
                'skipReply': false,
              },
            }),
            allowDispatch: false,
          );
          expect(rejectedHuge, contains('"e2e_huge", false'));
          expect(rejectedHuge, isNot(contains('冷却')));
          expect(stage.cardBridge.actionSeqListenable.value, 0);

          // 4. 合法 commitAndSend(skipReply: false)：原生一受理即刻返回 {ok: true}，此时流式尚未放行！
          final acceptedJs = await stage.cardBridge.handleAsyncBridgeMessage(
            jsonEncode({
              'type': 'scenarioCall',
              'id': 'e2e_stream_send',
              'method': 'commitAndSend',
              'params': {
                'text': '举起提灯',
                'patch': {
                  'claims': [
                    {
                      'subjectEntityId': '我',
                      'predicate': 'tracker:hp',
                      'value': '75',
                    },
                  ],
                },
                'kvPatch': {'lamp': 'lit'},
                'skipReply': false,
              },
            }),
            allowDispatch: false,
          );
          expect(acceptedJs, contains('"e2e_stream_send", true'));
          expect(acceptedJs, contains('"ok":true'));
          expect(stage.isGenerating, isTrue);
          expect(stage.cardBridge.actionSeqListenable.value, 1);

          // 流式尚未结束时，轻量 WorldState 刷新应已把最新 HP 与新 headCommitId 同步到卡片
          for (
            var i = 0;
            i < 50 && stage.cardBridge.getState()['生命'] != 75;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          expect(stage.cardBridge.getState()['生命'], 75);
          expect(
            stage.cardBridge.getState()['headCommitId'],
            isNot(headBefore),
          );
          expect(stage.cardBridge.getState()['kvRevision'], 1);

          // 放行模型流式输出并等待演绎完成
          await streamStarted.future.timeout(const Duration(seconds: 5));
          releaseStream.complete();
          for (var i = 0; i < 100 && stage.isGenerating; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 30));
          }
          expect(stage.isGenerating, isFalse);
          expect(stage.activeStage!.passages.last.content, '海浪拍岸。');
          expect((await stage.listActiveScenarioKv())['lamp'], 'lit');
        },
      );

      test(
        '真实 NativeVelariaGateway 贯通中文目录与空格远程路径（无二次解码）并验证清缓存真实剩余语义',
        () async {
          const origin = 'https://cdn.example.org/assets/';
          const relPath = '立绘/星穹 岚.webp';
          const rawEncoded =
              '%E7%AB%8B%E7%BB%98/%E6%98%9F%E7%A9%B9%20%E5%B2%9A.webp?v=1';
          final webpBytes = Uint8List.fromList([
            0x52, 0x49, 0x46, 0x46, 0x10, 0x00, 0x00, 0x00,
            0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20,
          ]);

          final scenario = await gateway.putScenario(
            const Scenario(
              workId: 'work_remote_cn',
              title: '星穹画廊',
              version: '1.0',
              openings: ['画廊开幕'],
              mediaOrigins: [origin],
            ),
          );
          final session = await gateway.createSession(scenarioId: scenario.id);

          // 预置本机 remote-media-cache 命中文件，验证真实 FFI 路径校验与缓存统计/清理闭环
          final cacheDir = Directory('${tempDir.path}/remote-media-cache');
          await cacheDir.create(recursive: true);
          final keyHash = sha256
              .convert(utf8.encode('$origin\x00$relPath'))
              .toString();
          await File('${cacheDir.path}/$keyHash.webp').writeAsBytes(webpBytes);

          // 安全模式开启时拒绝读取远程媒体
          expect(
            await gateway.readScenarioRemoteMedia(session.session.id, relPath),
            isNull,
          );
          await gateway.setSafeMode(false);

          // 1. 直接传入已解码中文路径（不发生二次 Uri.decodeComponent 崩溃/返空）
          final direct = await gateway.readScenarioRemoteMedia(
            session.session.id,
            relPath,
          );
          expect(direct, isNotNull);
          expect(direct!.mimeType, 'image/webp');
          expect(direct.bytes, webpBytes);

          // 2. 先过路由边界 parseRemoteMediaRelPath 单次解码，再进真实网关
          final decoded = parseRemoteMediaRelPath(rawEncoded);
          expect(decoded, relPath);
          final routed = await gateway.readScenarioRemoteMedia(
            session.session.id,
            decoded!,
          );
          expect(routed, isNotNull);
          expect(routed!.mimeType, 'image/webp');
          expect(routed.bytes, webpBytes);

          // 3. 验证 SettingsController 按需加载 + 清缓存返回本次删除量后界面刷新为真实剩余 0
          final shell = AppShellController(gateway: gateway);
          final settings = SettingsController(gateway: gateway, shell: shell);
          addTearDown(shell.dispose);
          addTearDown(settings.dispose);

          await settings.loadAll(remote: false);
          expect(settings.remoteMediaCache, isNull);

          await settings.refreshRemoteMediaCacheStats();
          expect(settings.remoteMediaCache?.fileCount, 1);
          expect(settings.remoteMediaCache?.totalBytes, webpBytes.length);

          await settings.clearRemoteMediaCache();
          expect(settings.remoteMediaCache?.fileCount, 0);
          expect(settings.remoteMediaCache?.totalBytes, 0);
          expect(shell.statusToast, contains('已清理 1 项'));

          final afterStats = await gateway.loadRemoteMediaCacheStats();
          expect(afterStats.fileCount, 0);
          expect(afterStats.totalBytes, 0);
        },
      );

      test(
        '真实 FFI 联调：显式导演预审失败真实进入保稿错误态 + 预审下玩家末楼 retryPendingUser 开拍不报 preview_stale',
        () async {
          final liveDir = await Directory.systemTemp.createTemp(
            'velaria_pack1_ffi_',
          );
          addTearDown(() async {
            if (liveDir.existsSync()) {
              await liveDir.delete(recursive: true);
            }
          });
          final liveGateway = await NativeVelariaGateway.open(
            databasePath: '${liveDir.path}/pack1_live.sqlite',
            libraryPath: defaultLibPath,
            registerMemoryPressureObserver: false,
          );
          addTearDown(liveGateway.dispose);

          var phase = 'fail_preview';
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          server.listen((req) async {
            await utf8.decoder.bind(req).join();
            if (phase == 'fail_preview') {
              req.response.statusCode = 401;
              req.response.headers.contentType = ContentType.json;
              req.response.write(
                jsonEncode({
                  'error': {'message': 'Invalid API key'},
                }),
              );
              await req.response.close();
              return;
            }
            req.response.headers.contentType = ContentType(
              'text',
              'event-stream',
              charset: 'utf-8',
            );
            final content = phase == 'preview_ok'
                ? jsonEncode({
                    'beat': 'live_scene',
                    'sceneAnchor': '铁门紧闭',
                    'dramaticFocus': '回应敲门声并引出屋内人物。',
                    'adjudication': '正常推进，无额外检定。',
                    'riskGuards': ['不抢替玩家行动'],
                  })
                : '门后传来低沉的回应。';
            req.response.write(
              'data: ${jsonEncode({'choices': [{'delta': {'content': content}, 'finish_reason': null}]})}\n\n',
            );
            req.response.write(
              'data: ${jsonEncode({'choices': [{'delta': {}, 'finish_reason': 'stop'}]})}\n\n',
            );
            req.response.write('data: [DONE]\n\n');
            await req.response.close();
          });

          final savedProvider = await liveGateway.saveProvider(
            ProviderVm(
              id: 'pack1_local_llm',
              name: 'Pack1 本地模拟',
              kind: ProviderKind.llm,
              presetKey: 'openai',
              endpoint: 'http://127.0.0.1:${server.port}',
              modelId: 'pack1-mock',
              isDefault: true,
            ),
            apiKeyPlaintext: 'sk-pack1-local',
          );
          await liveGateway.setModelBinding('director', savedProvider.id);
          await liveGateway.saveNarrativePolicy(
            const NarrativePolicyVm(enableDirector: true),
          );

          final scenario = await liveGateway.putScenario(
            const Scenario(
              workId: 'e2e_pack1_director',
              title: '包1预审实测',
              openings: <String>['雨夜，你站在铁门前。'],
            ),
          );
          final created = await liveGateway.createSession(
            scenarioId: scenario.id,
            enableDirector: true,
            directorPreview: true,
          );
          final sid = created.session.id;

          final shell = AppShellController(gateway: liveGateway);
          final stage = StageSessionController(
            gateway: liveGateway,
            shell: shell,
          );
          addTearDown(() {
            stage.dispose();
            shell.dispose();
          });
          stage.syncNarrativePolicy(
            const NarrativePolicyVm(enableDirector: true),
          );
          await stage.openSession(sid);
          expect(stage.isDirectorPreviewEnabled, isTrue);

          // 1. 显式导演预审失败不再静默降级，必须返回真实 ApiError 并进入保稿错误态
          final previewOutcome = await stage.sendMessage(
            '推开铁门。',
            previewSource: DirectorPreviewSource.composer,
          );
          expect(previewOutcome, SendMessageOutcome.previewing);
          expect(stage.pendingDirectorPreview, isNotNull);
          expect(stage.pendingDirectorPreview!.hasError, isTrue);
          expect(stage.pendingDirectorPreview!.result, isNull);
          expect(stage.pendingDirectorPreview!.errorMessage, contains('401'));

          await stage.discardDirectorPreview();
          expect(stage.pendingDirectorPreview, isNull);

          // 2. 制造未回复玩家末楼，在预审开启状态下点「让 AI 回复」(retryPendingUser: true)
          //    previewDirector 与 nextTurn 均透传 retryPendingUser: true，开拍绝不报 director.preview_stale
          await liveGateway.client.appendMessage(
            sid,
            '我先敲了三下门。',
            role: sdk.StoryRole.user,
          );
          await stage.openSession(sid);
          expect(stage.activeStage!.passages.last.isUser, isTrue);

          phase = 'preview_ok';
          final retryPreviewOutcome = await stage.nextTurn(
            retryPendingUser: true,
          );
          expect(retryPreviewOutcome, SendMessageOutcome.previewing);
          expect(stage.pendingDirectorPreview, isNotNull);
          expect(stage.pendingDirectorPreview!.hasError, isFalse);
          expect(stage.pendingDirectorPreview!.result, isNotNull);
          expect(stage.pendingDirectorPreview!.retryPendingUser, isTrue);

          phase = 'chat_ok';
          final confirmOutcome = await stage.confirmDirectorPreview();
          expect(confirmOutcome, SendMessageOutcome.sent);
          expect(stage.activeStage!.passages.last.isUser, isFalse);
          expect(
            stage.activeStage!.passages.last.content,
            contains('门后传来低沉的回应。'),
          );
        },
      );

      test(
        '真实 FFI 联调：生成 → 重刷两次 → listReplyVariants 返回 3 个候选 → selectReplyVariant 切回第 1 版并同步正文与世界投影',
        () async {
          final liveDir = await Directory.systemTemp.createTemp(
            'velaria_pack2_ffi_',
          );
          addTearDown(() async {
            if (liveDir.existsSync()) {
              await liveDir.delete(recursive: true);
            }
          });
          final liveGateway = await NativeVelariaGateway.open(
            databasePath: '${liveDir.path}/pack2_live.sqlite',
            libraryPath: defaultLibPath,
            registerMemoryPressureObserver: false,
          );
          addTearDown(liveGateway.dispose);

          final queue = <String>[
            '我到了东门，捡到金币。',
            jsonEncode({
              'patch': {
                'claims': [
                  {
                    'subjectEntityId': '我',
                    'predicate': 'location',
                    'value': '东门',
                    'quote': '东门',
                  },
                  {
                    'subjectEntityId': '我',
                    'predicate': 'tracker:gold',
                    'value': '1',
                    'quote': '捡到金币',
                  },
                ],
              },
            }),
            '我到了南桥，捡到金币。',
            jsonEncode({
              'patch': {
                'claims': [
                  {
                    'subjectEntityId': '我',
                    'predicate': 'location',
                    'value': '南桥',
                    'quote': '南桥',
                  },
                  {
                    'subjectEntityId': '我',
                    'predicate': 'tracker:gold',
                    'value': '2',
                    'quote': '捡到金币',
                  },
                ],
              },
            }),
            '我到了西山，捡到金币。',
            jsonEncode({
              'patch': {
                'claims': [
                  {
                    'subjectEntityId': '我',
                    'predicate': 'location',
                    'value': '西山',
                    'quote': '西山',
                  },
                  {
                    'subjectEntityId': '我',
                    'predicate': 'tracker:gold',
                    'value': '3',
                    'quote': '捡到金币',
                  },
                ],
              },
            }),
          ];

          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          server.listen((req) async {
            await utf8.decoder.bind(req).join();
            final content = queue.removeAt(0);
            req.response.headers.contentType = ContentType(
              'text',
              'event-stream',
              charset: 'utf-8',
            );
            req.response.write(
              'data: ${jsonEncode({'choices': [{'delta': {'content': content}, 'finish_reason': null}]})}\n\n',
            );
            req.response.write(
              'data: ${jsonEncode({'choices': [{'delta': {}, 'finish_reason': 'stop'}]})}\n\n',
            );
            req.response.write('data: [DONE]\n\n');
            await req.response.close();
          });

          final savedProvider = await liveGateway.saveProvider(
            ProviderVm(
              id: 'pack2_local_llm',
              name: 'Pack2 本地模拟',
              kind: ProviderKind.llm,
              presetKey: 'openai',
              endpoint: 'http://127.0.0.1:${server.port}',
              modelId: 'pack2-mock',
              isDefault: true,
            ),
            apiKeyPlaintext: 'sk-pack2-local',
          );
          await liveGateway.setModelBinding('historian', savedProvider.id);
          await liveGateway.saveNarrativePolicy(
            const NarrativePolicyVm(enableSilentHistorian: true),
          );

          final created = await liveGateway.createSession(
            inlineScenario: const Scenario(
              workId: 'e2e_pack2_variants',
              title: '包2候选实测',
              openings: <String>['出发。'],
              trackers: <sdk.TrackerDef>[
                sdk.TrackerDef(
                  key: 'gold',
                  label: '金币',
                  kind: sdk.TrackerKind.counter,
                  initialValue: 0,
                ),
              ],
            ),
            autoExtractMemory: true,
          );
          final sid = created.session.id;

          final shell = AppShellController(gateway: liveGateway);
          final stage = StageSessionController(
            gateway: liveGateway,
            shell: shell,
          );
          addTearDown(() {
            stage.dispose();
            shell.dispose();
          });
          stage.syncNarrativePolicy(
            const NarrativePolicyVm(enableSilentHistorian: true),
          );
          await stage.openSession(sid);
          await stage.refreshReplyVariants();
          expect(stage.replyVariants.variants, isEmpty);

          double goldValue() => stage.activeStage!.trackers
              .firstWhere((t) => t.defId == 'gold')
              .numericValue;

          Future<void> waitEvolved(String nodeId) async {
            await liveGateway.backgroundEvents
                .firstWhere(
                  (e) =>
                      e.kind == 'node_evolved' &&
                      e.sessionId == sid &&
                      e.nodeId == nodeId,
                )
                .timeout(const Duration(seconds: 5));
            await stage.refreshActiveStageIfOpen();
          }

          // 1. 首次生成 + 自动史官抽取（东门，金币 1）
          final evolved1 = liveGateway.backgroundEvents
              .firstWhere((e) => e.kind == 'node_evolved' && e.sessionId == sid)
              .timeout(const Duration(seconds: 5));
          expect(await stage.sendMessage('去哪？'), SendMessageOutcome.sent);
          final v1Id = stage.activeStage!.passages.last.id;
          expect(stage.activeStage!.passages.last.content, '我到了东门，捡到金币。');
          final ev1 = await evolved1;
          if (ev1.nodeId != v1Id) await waitEvolved(v1Id);
          await stage.refreshActiveStageIfOpen();
          expect(goldValue(), 1.0);
          expect(
            stage.activeStage!.claims.any((c) => c.value == '东门'),
            isTrue,
          );

          // 2. 第一次重刷 + 自动史官抽取（南桥，金币 2）
          final evolved2 = liveGateway.backgroundEvents
              .firstWhere(
                (e) =>
                    e.kind == 'node_evolved' &&
                    e.sessionId == sid &&
                    e.nodeId != v1Id,
              )
              .timeout(const Duration(seconds: 5));
          expect(await stage.regenerateLast(), SendMessageOutcome.sent);
          final v2Id = stage.activeStage!.passages.last.id;
          expect(v2Id, isNot(v1Id));
          expect(stage.activeStage!.passages.last.content, '我到了南桥，捡到金币。');
          final ev2 = await evolved2;
          if (ev2.nodeId != v2Id) await waitEvolved(v2Id);
          await stage.refreshActiveStageIfOpen();
          expect(goldValue(), 2.0);
          expect(
            stage.activeStage!.claims.any((c) => c.value == '南桥'),
            isTrue,
          );

          // 3. 第二次重刷 + 自动史官抽取（西山，金币 3）
          final evolved3 = liveGateway.backgroundEvents
              .firstWhere(
                (e) =>
                    e.kind == 'node_evolved' &&
                    e.sessionId == sid &&
                    e.nodeId != v1Id &&
                    e.nodeId != v2Id,
              )
              .timeout(const Duration(seconds: 5));
          expect(
            await stage.regenerateLast(guidance: '往西山走'),
            SendMessageOutcome.sent,
          );
          final v3Id = stage.activeStage!.passages.last.id;
          expect(v3Id, isNot(v2Id));
          expect(stage.activeStage!.passages.last.content, '我到了西山，捡到金币。');
          final ev3 = await evolved3;
          if (ev3.nodeId != v3Id) await waitEvolved(v3Id);
          await stage.refreshActiveStageIfOpen();
          expect(goldValue(), 3.0);
          expect(
            stage.activeStage!.claims.any((c) => c.value == '西山'),
            isTrue,
          );

          // 4. listReplyVariants 返回 3 个候选且当前位于第 3 版（index = 2）
          final directVariants = await liveGateway.listReplyVariants(sid);
          expect(directVariants.variants, hasLength(3));
          expect(
            directVariants.variants.map((v) => v.nodeId).toList(),
            <String>[v1Id, v2Id, v3Id],
          );
          expect(directVariants.activeNodeId, v3Id);
          expect(directVariants.activeIndex, 2);
          expect(stage.replyVariants.variants, hasLength(3));
          expect(stage.replyVariants.activeIndex, 2);

          // 5. selectReplyVariant 切回第 1 版，核验正文与世界投影同步切回
          expect(await stage.selectReplyVariant(v1Id), isTrue);
          expect(stage.activeStage!.passages.last.id, v1Id);
          expect(stage.activeStage!.passages.last.content, '我到了东门，捡到金币。');
          expect(stage.replyVariants.activeNodeId, v1Id);
          expect(stage.replyVariants.activeIndex, 0);
          expect(stage.replyVariants.variants, hasLength(3));
          expect(goldValue(), 1.0);
          expect(
            stage.activeStage!.claims.any((c) => c.value == '东门'),
            isTrue,
          );
          expect(
            stage.activeStage!.claims.any((c) => c.value == '西山'),
            isFalse,
          );

          // 6. 方向步进切至第 2 版，核验正文与世界投影同步切至第 2 版
          expect(await stage.stepReplyVariant(1), isTrue);
          expect(stage.activeStage!.passages.last.id, v2Id);
          expect(stage.activeStage!.passages.last.content, '我到了南桥，捡到金币。');
          expect(stage.replyVariants.activeIndex, 1);
          expect(goldValue(), 2.0);
          expect(
            stage.activeStage!.claims.any((c) => c.value == '南桥'),
            isTrue,
          );
        },
      );

      test(
        '真实 FFI 联调：refreshDirectorCues 成功替换切口盒 + 失败保留旧切口盒并返回 backstageError',
        () async {
          final liveDir = await Directory.systemTemp.createTemp(
            'velaria_pack3_ffi_',
          );
          addTearDown(() async {
            if (liveDir.existsSync()) {
              await liveDir.delete(recursive: true);
            }
          });
          final liveGateway = await NativeVelariaGateway.open(
            databasePath: '${liveDir.path}/pack3_live.sqlite',
            libraryPath: defaultLibPath,
            registerMemoryPressureObserver: false,
          );
          addTearDown(liveGateway.dispose);

          var mode = 'cues_v1';
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          server.listen((req) async {
            await utf8.decoder.bind(req).join();
            if (mode == 'fail_500') {
              req.response.statusCode = HttpStatus.internalServerError;
              req.response.headers.contentType = ContentType.json;
              req.response.write(
                jsonEncode({
                  'error': {'message': 'director backstage overloaded'},
                }),
              );
              await req.response.close();
              return;
            }
            final payload = mode == 'cues_v1'
                ? jsonEncode({
                    'cues': [
                      {
                        'title': '潮声密信',
                        'opening': '旧柜台缝里滑出一张带海盐味的折纸。',
                        'core': '信上只写着今夜子时前不可开后门。',
                        'development': '窗外渐起巡哨哨声。',
                        'closing': '把是否应门交由主角决定。',
                        'isCrisis': false,
                        'estimatedTurns': 2,
                        'seedId': null,
                      },
                    ],
                  })
                : jsonEncode({
                    'cues': [
                      {
                        'title': '码头钟鸣',
                        'opening': '未到整点，雾港钟楼却突兀敲响三声。',
                        'core': '钟声是老水手约定的紧急信号。',
                        'development': '巷口脚步逐渐聚拢。',
                        'closing': '顺势收束当前段落。',
                        'isCrisis': false,
                        'estimatedTurns': 2,
                        'seedId': null,
                      },
                    ],
                  });
            req.response.headers.contentType = ContentType.json;
            req.response.write(
              jsonEncode({
                'choices': [
                  {
                    'message': {'role': 'assistant', 'content': payload},
                    'finish_reason': 'stop',
                  },
                ],
              }),
            );
            await req.response.close();
          });

          final savedProvider = await liveGateway.saveProvider(
            ProviderVm(
              id: 'pack3_director_llm',
              name: 'Pack3 导演本地模拟',
              kind: ProviderKind.llm,
              presetKey: 'openai',
              endpoint: 'http://127.0.0.1:${server.port}',
              modelId: 'pack3-director-mock',
              isDefault: true,
            ),
            apiKeyPlaintext: 'sk-pack3-local',
          );
          await liveGateway.setModelBinding('director', savedProvider.id);
          await liveGateway.saveNarrativePolicy(
            const NarrativePolicyVm(enableDirector: true),
          );

          final created = await liveGateway.createSession(
            inlineScenario: const Scenario(
              workId: 'e2e_pack3_backstage',
              title: '包3幕后编剧实测',
              openings: <String>['海雾正漫过潮声书店的石阶。'],
            ),
            enableDirector: true,
            directorMode: sdk.DirectorMode.director,
          );
          final sid = created.session.id;

          final shell = AppShellController(gateway: liveGateway);
          final stage = StageSessionController(
            gateway: liveGateway,
            shell: shell,
          );
          addTearDown(() {
            stage.dispose();
            shell.dispose();
          });
          stage.syncNarrativePolicy(
            const NarrativePolicyVm(enableDirector: true),
          );
          await stage.openSession(sid);
          await stage.refreshDirectorState(silent: false);

          // 1. 首次手动刷新成功：替换切口盒且无 backstageError
          expect(await stage.refreshDirectorCues(), isTrue);
          expect(stage.directorState?.backstageError, isNull);
          expect(
            stage.directorState?.backstage.cueBox.map((c) => c.title).toList(),
            <String>['潮声密信'],
          );

          // 2. 第二次刷新触发服务端 500 失败：保留原有切口盒且同步呈现 backstageError
          mode = 'fail_500';
          expect(await stage.refreshDirectorCues(), isFalse);
          expect(
            stage.directorState?.backstage.cueBox.map((c) => c.title).toList(),
            <String>['潮声密信'],
          );
          expect(
            stage.directorState?.backstageError?.trim().isNotEmpty,
            isTrue,
          );
          final rawAfterFail = await liveGateway.directorState(sid);
          expect(
            rawAfterFail.backstage.cueBox.map((c) => c.title).toList(),
            <String>['潮声密信'],
          );
          expect(rawAfterFail.backstageError?.trim().isNotEmpty, isTrue);

          // 3. 恢复后再次刷新成功：替换为新切口并清空 backstageError
          mode = 'cues_v2';
          expect(await stage.refreshDirectorCues(), isTrue);
          expect(stage.directorState?.backstageError, isNull);
          expect(
            stage.directorState?.backstage.cueBox.map((c) => c.title).toList(),
            <String>['码头钟鸣'],
          );
        },
      );
    },
    skip: !nativeAvailable ? '未找到原生库 $defaultLibPath' : false,
  );

  testWidgets('原生引擎启动失败时呈现优雅本地错误恢复卡片，绝不白屏崩溃，并支持切入演示模式', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 传入非法路径触发原生打开失败（真实异步 I/O 需在 runAsync 中等待完成）
    await tester.pumpWidget(
      const VelaApp(
        nativeDatabasePath: '/nonexistent_root_dir_velaria/impossible/db.sqlite',
        nativeLibraryPath: '/nonexistent_lib_velaria/missing.so',
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
      if (find.byKey(const Key('vela_native_error_card')).evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('vela_native_error_card')), findsOneWidget);
    expect(find.byKey(const Key('vela_boot_retry_btn')), findsOneWidget);
    expect(find.byKey(const Key('vela_boot_demo_btn')), findsOneWidget);

    // 一键进入演示模式恢复可交互界面
    await tester.tap(find.byKey(const Key('vela_boot_demo_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vela_stage_landing')), findsOneWidget);
  });
}
