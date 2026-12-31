import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:interactive_client/interactive_client.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late NativeClient client;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('velaria-sdk-');
    client = await NativeClient.open(databasePath: '${dir.path}/stage.sqlite');
  });
  tearDown(() async {
    await client.close();
    await dir.delete(recursive: true);
  });

  Future<String> buildPlugin({
    required String pluginId,
    required String name,
    ExtensionPack? extension,
    List<PluginModelSlot> modelSlots = const [],
    List<PluginQuickAction> quickActions = const [],
    required List<LifecycleHook> hooks,
  }) async {
    final root = await dir.createTemp('plugin');
    await Directory('${root.path}/hooks').create();
    final entries = <Map<String, Object?>>[];
    for (final hook in hooks) {
      final path = 'hooks/${hook.order}_${hook.id}.js';
      await File('${root.path}/$path').writeAsString(hook.script);
      entries.add(
        hook.toJson()
          ..remove('script')
          ..['path'] = path,
      );
    }
    if (extension != null)
      await File('${root.path}/ui.html').writeAsString(extension.entryHtml);
    await File('${root.path}/manifest.json').writeAsString(
      jsonEncode({
        'format': 'velaria-plugin-v2',
        'pluginId': pluginId,
        'name': name,
        'version': '1.0.0',
        'modelSlots': modelSlots,
        'quickActions': quickActions,
        'hooks': entries,
        if (extension != null)
          'extension': {'id': extension.id, 'enabled': extension.enabled},
      }),
    );
    final author = await NativeClient.open(
      databasePath: '${root.path}/author.sqlite',
    );
    try {
      await author.putAppSettings(const AppSettings(safeMode: false));
      await author.reloadPluginFromDir(null, root.path);
      final result = await author.exportPluginPackage(
        pluginId,
        outputPath: '${root.path}/$pluginId.velaplugin',
      );
      expect(await File(result.path).length(), result.byteSize);
      return result.path;
    } finally {
      await author.close();
    }
  }

  test(
    'extension dispatch cannot inspect, write or apply host packages',
    () async {
      final path = '${dir.path}/out.vela';
      for (final request in <Request>[
        const RequestQuery(query: QueryListScenarioKv(sessionId: 's')),
        const RequestQuery(query: QueryRemoteMediaCacheStats()),
        const RequestCommand(command: CommandClearRemoteMediaCache()),
        const RequestCommand(
          command: CommandResolveScenarioRemoteMedia(
            sessionId: 's',
            relPath: 'portrait.webp',
          ),
        ),
        const RequestCommand(
          command: CommandCommitScenarioState(sessionId: 's'),
        ),
        const RequestCommand(
          command: CommandSendMessage(
            sessionId: 's',
            content: 'play',
            scenarioKvPatch: [KvPatchItem(key: 'score', value: 42)],
          ),
        ),
        RequestQuery(query: QueryInspectScenarioPackage(path: path)),
        RequestCommand(
          command: CommandExportScenarioPackage(
            outputPath: path,
            scenario: const Scenario(),
          ),
        ),
        const RequestCommand(
          command: CommandApplyPluginUpdate(
            pluginId: 'demo',
            stagedToken: 'token',
          ),
        ),
      ]) {
        await expectLater(
          client.dispatch(request),
          throwsA(
            isA<ApiFailure>().having((e) => e.error.code, 'code', 'host.only'),
          ),
        );
      }
      expect(await File(path).exists(), isFalse);
    },
  );

  test('host remote media follows safe mode and the frozen scenario', () async {
    final session = await client.createSession(
      inlineScenario: const Scenario(
        title: 'Gallery',
        mediaOrigins: ['https://cdn.example.test/story'],
      ),
    );
    expect(session.scenarioSnapshot.mediaOrigins, [
      'https://cdn.example.test/story/',
    ]);
    await expectLater(
      client.resolveScenarioRemoteMedia(session.id, 'portrait.webp'),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.error.code,
          'code',
          'safe_mode.blocked',
        ),
      ),
    );
    expect((await client.remoteMediaCacheStats()).fileCount, 0);
    expect((await client.clearRemoteMediaCache()).totalBytes, 0);
  });

  test('native scenario storage follows user commits', () async {
    final session = await client.createSession(
      inlineScenario: const Scenario(
        workId: 'game',
        title: 'Game',
        openings: ['Start'],
      ),
    );
    final state = await client.commitScenarioState(
      session.id,
      patch: const CognitivePatch(advanceMinutes: 5),
      kvPatch: const [
        KvPatchItem(key: 'bag', value: ['torch']),
      ],
    );
    expect(state.clock.elapsedMinutes, 5);
    expect((await client.listScenarioKv(session.id)).single.value, ['torch']);
    await client.sendMessage(
      session.id,
      'Open',
      skipReply: true,
      scenarioKvPatch: const [
        KvPatchItem(key: 'bag'),
        KvPatchItem(key: 'score', value: 42),
      ],
    );
    final score = (await client.listScenarioKv(session.id)).single;
    expect(score.key, 'score');
    expect(score.value, 42);
  });

  test(
    'official modules default off and round-trip through native settings',
    () async {
      final defaults = await client.appSettings();
      expect(defaults.modelBindings, isEmpty);
      expect(defaults.enableHistorian, isFalse);
      expect(defaults.enableDirector, isFalse);
      expect(defaults.directorNotes, isEmpty);
      expect(defaults.enableAgentTools, isFalse);
      expect(defaults.enableIllustrations, isFalse);
      expect(defaults.enableVoice, isFalse);
      expect(defaults.safeMode, isTrue);

      const enabled = AppSettings(
        modelBindings: {
          'historian': 'writer',
          'director': 'stage-director',
          'plugin:notes:ask': 'other',
        },
        enableHistorian: true,
        enableDirector: true,
        directorNotes: [DirectorNote(id: 'n1', text: '禁止替主角抢答', enabled: true)],
        enableAgentTools: true,
        enableIllustrations: true,
        enableVoice: true,
        safeMode: false,
      );
      expect((await client.putAppSettings(enabled)).toJson(), enabled.toJson());
      expect((await client.appSettings()).toJson(), enabled.toJson());
    },
  );

  test(
    'style catalog, session snapshot, portable copy and AI drafts',
    () async {
      final catalog = await client.getStyleCatalog();
      expect(catalog.components, hasLength(14));
      expect(catalog.components.where((c) => c.recommended), hasLength(6));
      expect(catalog.axes, hasLength(7));
      expect(catalog.recipes, hasLength(1));
      expect(await client.listNarrativeStyles(), hasLength(1));
      final base = catalog.recipes.singleWhere((recipe) => recipe.isDefault);
      expect(base.id, 'builtin-grounded-narrative');
      expect(base.toJson()['axes'], catalog.toJson()['axes']);
      final session = await client.createSession(
        inlineScenario: const Scenario(openings: ['门开了。']),
      );
      final local = await client.updateSession(
        session.id,
        styleId: base.id,
        styleOverride: const NarrativeStyle(
          summary: '局部风格',
          axes: [
            StyleAxis(
              id: 'agency',
              label: '抢话',
              selected: 'autowrite',
              options: [
                StyleAxisOption(id: 'guard', label: '防抢话'),
                StyleAxisOption(
                  id: 'autowrite',
                  label: '抢话',
                  content: '允许共写 {{user}}',
                  anchor: '允许共写',
                ),
              ],
            ),
          ],
          blocks: [StyleBlock(title: '短句', content: '短句优先', enabled: true)],
        ),
      );
      expect(local.styleOverride!.blocks.single.id, isNotEmpty);
      expect((await client.session(session.id)).styleOverride!.summary, '局部风格');
      final axis = local.styleOverride!.axes.single;
      expect(axis.selected, 'autowrite');
      expect(axis.options.last.anchor, '允许共写');
      expect(axis.options.last.content, '允许共写 {{user}}');
      final refreshed = await client.updateSession(
        session.id,
        styleId: base.id,
      );
      expect(refreshed.styleOverride!.toJson(), base.toJson());
      expect(
        (await client.updateSession(session.id, styleId: '')).styleOverride,
        isNull,
      );
      final raw = await client.exportResource(
        ResourceKind.narrativeStyle,
        base.id,
      );
      final copy = NarrativeStyle.fromJson(await client.importResource(raw));
      expect(copy.id, isNot(base.id));
      expect(copy.isDefault, isFalse);
      expect(copy.summary, base.summary);
      expect(copy.toJson()['axes'], base.toJson()['axes']);

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        final reply = body.contains('审校编辑')
            ? {'summary': '好', 'nextGuidance': '保持节奏'}
            : {
                'blocks': [
                  {'title': '对白', 'content': '省略称呼', 'enabled': true},
                ],
              };
        final event = jsonEncode({
          'choices': [
            {
              'delta': {'content': jsonEncode(reply)},
              'finish_reason': 'stop',
            },
          ],
        });
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        request.response.add(utf8.encode('data: $event\n\ndata: [DONE]\n\n'));
        await request.response.close();
      });
      final model = await client.putLlmProfile(
        LlmProfile(
          name: '测试',
          model: 'demo',
          baseUrl: 'http://127.0.0.1:${server.port}',
        ),
      );
      final review = await client.reviewStyleDrift(
        session.id,
        turns: 1,
        profileId: model.id,
      );
      expect(review.nextGuidance, '保持节奏');
      final draft = await client.extractStyleFromSample(
        '门开了。',
        name: '自选名称',
        profileId: model.id,
      );
      expect(draft.name, '自选名称');
      expect(draft.id, isEmpty);
      expect(draft.blocks.single.id, isNotEmpty);
      expect(draft.toJson()['axes'], catalog.toJson()['axes']);
      expect(await client.listNarrativeStyles(), hasLength(2));
    },
  );

  test('uiAssets round-trip through a fresh library and survive GC', () async {
    final bytes = Uint8List.fromList([9, 7, 6]);
    final image = await client.uploadAsset(bytes, mimeType: 'image/png');
    final draft = Scenario(
      title: '地图',
      openings: ['出发'],
      uiAssets: [ScenarioUiAsset(name: 'map_bg', imageAssetId: image.id)],
    );
    final pack = await client.exportScenarioPackage(
      scenario: draft,
      outputPath: '${dir.path}/story.vela',
    );
    final dest = await NativeClient.open(
      databasePath: '${dir.path}/dest.sqlite',
    );
    try {
      final summary = await dest.importScenarioPackage(pack.path);
      expect(
        (await dest.inspectScenarioPackage(pack.path)).existingScenarioId,
        summary.id,
      );
      expect(
        (await dest.importScenarioPackage(
          pack.path,
          mode: ScenarioImportMode.upgrade,
        )).id,
        summary.id,
      );
      final copy = await dest.importScenarioPackage(pack.path);
      final matches = (await dest.inspectScenarioPackage(pack.path))
          .existingMatches;
      expect(
        matches.map((item) => item.scenarioId),
        unorderedEquals([copy.id, summary.id]),
      );
      await expectLater(
        dest.importScenarioPackage(pack.path, mode: ScenarioImportMode.upgrade),
        throwsA(isA<ApiFailure>()),
      );
      final upgraded = await dest.importScenarioPackage(
        pack.path,
        mode: ScenarioImportMode.upgrade,
        targetScenarioId: summary.id,
      );
      expect(upgraded.id, summary.id);
      await dest.garbageCollectAssets();
      final session = await dest.createSession(scenarioId: summary.id);
      expect(
        session.scenarioSnapshot.uiAssets.single.toJson(),
        draft.uiAssets.single.toJson(),
      );
      expect(await (await dest.asset(image.id)).readAll(), bytes);
    } finally {
      await dest.close();
    }
  });

  test(
    'aggregate plugin management preserves ownership and clears KV on request',
    () async {
      final raw = await buildPlugin(
        pluginId: 'test.plugin',
        modelSlots: [PluginModelSlot(id: 'ask', name: '提问')],
        name: '插件',
        extension: ExtensionPack(
          id: 'panel',
          entryHtml: '<main/>',
          enabled: true,
        ),
        hooks: [
          LifecycleHook(
            id: 'rewrite',
            order: -2,
            event: HookEvent.onStreamDelta,
            transport: HookTransport.script,
            script: 'e => ({})',
            enabled: true,
          ),
          LifecycleHook(
            id: 'body',
            event: HookEvent.beforeHttpBody,
            transport: HookTransport.script,
            script: 'e => ({})',
          ),
          LifecycleHook(
            id: 'tool',
            event: HookEvent.onToolCall,
            transport: HookTransport.script,
            script: 'e => ({handled: false})',
          ),
        ],
      );
      const pluginId = 'test.plugin';
      final preview = await client.inspectPluginPackage(raw);
      expect(preview.hookCount, 3);
      expect(preview.existingVersion, isNull);
      final installed = await client.importPluginPackage(raw);
      expect(installed.enabled, isFalse);
      expect(installed.hookCount, 3);
      final plugin = (await client.listPlugins()).single;
      expect(plugin.modelSlots.single.id, 'ask');
      expect(plugin.hookIds, ['rewrite', 'body', 'tool']);
      expect(plugin.hookEvents, contains(HookEvent.onToolCall));
      expect((await client.listExtensions()).single.pluginId, pluginId);
      expect(
        (await client.listLifecycleHooks()).every((h) => !h.enabled),
        isTrue,
      );
      await expectLater(
        client.togglePlugin(pluginId, true),
        throwsA(isA<ApiFailure>()),
      );
      await expectLater(
        client.checkPluginUpdate(pluginId),
        throwsA(isA<ApiFailure>()),
      );
      expect(
        (await client.inspectPluginPackage(raw)).existingVersion,
        installed.version,
      );
      await client.putAppSettings(const AppSettings(safeMode: false));
      await client.togglePlugin(pluginId, true);
      final exported = await client.exportPluginPackage(
        pluginId,
        outputPath: '${dir.path}/copy.velaplugin',
      );
      final upgrade = await client.importPluginPackage(exported.path);
      expect(upgrade.modelSlots.single.name, '提问');
      final hooks = await client.listLifecycleHooks();
      expect(hooks.every((h) => h.enabled && h.pluginId == pluginId), isTrue);
      expect(hooks.singleWhere((h) => h.id == 'rewrite').order, -2);
      expect(
        hooks.singleWhere((h) => h.id == 'tool').event,
        HookEvent.onToolCall,
      );
      expect(upgrade.enabled, isTrue);
      await client.putPluginKv(pluginId, 'n', 3);
      await client.uninstallPlugin(pluginId);
      expect(await client.getPluginKv(pluginId, 'n'), 3);
      final log = (await client.listChangeLogs()).first;
      expect(log.kind, ResourceKind.plugin);
      await client.undoChangeLog(log.id);
      expect(await client.listPlugins(), hasLength(1));
      await client.uninstallPlugin(pluginId, clearKv: true);
      expect(await client.listPluginKv(pluginId), isEmpty);
      expect(await client.listExtensions(), isEmpty);
      expect(await client.listLifecycleHooks(), isEmpty);
    },
  );

  test(
    'desktop plugin reload checks identity and keeps local paths private',
    () async {
      await client.putAppSettings(const AppSettings(safeMode: false));
      await File('${dir.path}/manifest.json').writeAsString(
        jsonEncode({
          'format': 'velaria-plugin-v2',
          'name': '开发',
          'pluginId': 'dev',
          'version': '1',
        }),
      );
      final ui = File('${dir.path}/ui.html');
      await ui.writeAsString('<main>1</main>');
      await client.reloadPluginFromDir(null, dir.path);
      expect((await client.listPlugins()).single.devDir, dir.path);
      await ui.writeAsString('<main>2</main>');
      await expectLater(
        client.reloadPluginFromDir('other', dir.path),
        throwsA(isA<ApiFailure>()),
      );
      expect(
        (await client.listExtensions()).single.entryHtml,
        '<main>1</main>',
      );
      await expectLater(
        client.reloadPluginFromDir(null, dir.path),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.error.code,
            'code',
            'plugin.exists',
          ),
        ),
      );
      final confirmed = await client.reloadPluginFromDir(
        null,
        dir.path,
        replaceExisting: true,
      );
      expect(confirmed.pluginId, 'dev');
      await client.reloadPluginFromDir('dev', dir.path);
      expect(
        (await client.listExtensions()).single.entryHtml,
        '<main>2</main>',
      );
      final out = await client.exportPluginPackage(
        'dev',
        outputPath: '${dir.path}/demo.velaplugin',
      );
      await client.uninstallPlugin('dev');
      expect((await client.importPluginPackage(out.path)).devDir, isNull);
    },
  );

  test('duplicate a default profile and list models from a draft', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final url = 'http://127.0.0.1:${server.port}';
    final source = await client.putLlmProfile(
      LlmProfile(name: '方案', baseUrl: url, model: 'a', isDefault: true),
    );
    final copy = await client.duplicateLlmProfile(source.id);
    expect(copy.id, isNot(source.id));
    expect(copy.name, '方案（副本）');
    expect(copy.isDefault, isFalse);
    expect((await client.duplicateLlmProfile(copy.id, name: '备用')).name, '备用');
    server.listen((request) async {
      expect(request.method, 'GET');
      expect(request.uri.path, '/api/v3/models');
      expect(request.headers.value('authorization'), 'Bearer draft');
      expect(request.headers.value('x-route'), 'test');
      request.response.write(
        '{"data":[{"id":"b"},{"id":"a","display_name":"Alpha"}]}',
      );
      await request.response.close();
    });
    final result = await client.listProviderModels(
      providerKind: ProviderKind.openAiCompat,
      baseUrl: '$url/api/v3/chat/completions',
      profileId: copy.id,
      apiKey: 'draft',
      extraHeaders: {'X-Route': 'test'},
    );
    expect(result.models.map((item) => item.id), ['a', 'b']);
    expect(result.models.first.label, 'Alpha');
    expect(result.models.last.label, isNull);
    expect(
      (await client.listLlmProfiles()).every((p) => p.secretRef == null),
      isTrue,
    );
  });

  test('app update command and release DTO round-trip offline', () {
    expect(const CommandCheckAppUpdate().toJson(), {
      'type': 'check_app_update',
    });
    const release = AppUpdateInfo(
      status: AppUpdateStatus.updateAvailable,
      hasUpdate: true,
      currentVersion: '0.1.0',
      latestVersion: '0.2.0',
      notes: '更新',
      releaseUrl: 'https://example.org/releases',
      assets: [
        AppUpdateAsset(
          name: 'test.zip',
          downloadUrl: 'https://example.org/test.zip',
          size: 123,
        ),
      ],
    );
    expect(release.toJson()['status'], 'updateAvailable');
    expect(AppUpdateInfo.fromJson(release.toJson()).toJson(), release.toJson());
    expect(AppUpdateStatus.fromJson('upToDate'), AppUpdateStatus.upToDate);
    expect(AppUpdateStatus.fromJson('noRelease'), AppUpdateStatus.noRelease);
  });

  test('extension, hook and custom model parameters round-trip', () async {
    final pack = await client.putExtension(
      const ExtensionPack(
        name: '舞台',
        slot: ExtensionSlot.stagePanel,
        entryHtml: '<main>舞台</main>',
        enabled: true,
      ),
    );
    expect(pack.id, isNotEmpty);
    expect((await client.listExtensions()).single.toJson(), pack.toJson());
    final hook = await client.putLifecycleHook(
      const LifecycleHook(
        name: '校对',
        event: HookEvent.afterLlmReply,
        transport: HookTransport.http,
        url: 'http://localhost:9090/rewrite',
      ),
    );
    expect(hook.timeoutMs, 5000);
    expect((await client.listLifecycleHooks()).single.toJson(), hook.toJson());
    const profile = LlmProfile(
      name: '自定义',
      streamMode: StreamMode.pseudoStream,
      reasoningEffort: ReasoningEffort.xhigh,
      extraHeaders: {'X-Example': 'test', 'Authorization': 'demo'},
      extraBodyJson: '{"min_p":0.1}',
    );
    final saved = await client.putLlmProfile(profile);
    addTearDown(() => client.deleteResource(ResourceKind.llmProfile, saved.id));
    final stored = (await client.listLlmProfiles()).single;
    expect(stored.extraHeaders, {
      'X-Example': 'test',
      'Authorization': '[redacted]',
    });
    expect(
      (await client.putLlmProfile(stored)).extraHeaders,
      stored.extraHeaders,
    );
    expect(stored.extraBodyJson, profile.extraBodyJson);
    expect(const LlmProfile().streamMode, StreamMode.streaming);
    expect(profile.contextWindow, 128000);
    expect(stored.contextWindow, 128000);
    expect(stored.streamMode, StreamMode.pseudoStream);
    expect(stored.reasoningEffort, ReasoningEffort.xhigh);
  });

  test(
    'script, plugin KV, undo and paired LAN sync over the native bridge',
    () async {
      await client.putAppSettings(const AppSettings(safeMode: false));
      final hook = await client.putLifecycleHook(
        const LifecycleHook(
          name: '脚本',
          transport: HookTransport.script,
          script: 'function handle(event, api) { return {}; }',
          enabled: true,
        ),
      );
      expect(hook.timeoutMs, 2000);
      await client.putPluginKv('p', 'key', 42);
      expect(await client.getPluginKv('p', 'key'), 42);
      expect(await client.listPluginKv('p'), {'key': 42});
      await client.deletePluginKv('p', 'key');
      expect(await client.listPluginKv('p'), isEmpty);
      await client.putCharacter(const Character(name: '临时'));
      final log = (await client.listChangeLogs(limit: 1)).single;
      await client.undoChangeLog(log.id);
      expect(await client.listCharacters(), isEmpty);
      final peer = await NativeClient.open(
        databasePath: '${dir.path}/peer.sqlite',
      );
      try {
        final status = await client.startLanSyncHost(deviceName: '书房');
        expect((await client.getLanSyncStatus()).active, isTrue);
        final result = await peer.runLanSync(
          address: '127.0.0.1:${status.port}',
          pairingCode: status.pairingCode!,
          direction: LanSyncDirection.pull,
        );
        expect(result.peerName, '书房');
        expect(
          (await peer.events()).where((e) => e.event is EventSynced),
          hasLength(1),
        );
        final received = (await peer.listLifecycleHooks()).single;
        expect(received.enabled, isFalse);
        expect(received.script, hook.script);
        expect((await peer.appSettings()).safeMode, isTrue);
        await client.stopLanSyncHost();
        expect((await client.getLanSyncStatus()).active, isFalse);
      } finally {
        await peer.close();
      }
    },
  );

  test('closing the native handle releases the pairing port', () async {
    final host = await client.startLanSyncHost();
    await client.close();
    final rebound = await ServerSocket.bind(InternetAddress.anyIPv4, host.port);
    await rebound.close();
  });

  test('developer logs are filterable and clearable', () async {
    await client.garbageCollectAssets();
    final logs = await client.listDevLogs(
      category: DevLogCategory.backup,
      level: DevLogLevel.info,
      search: 'gc',
      limit: 1,
    );
    expect(logs.single.traceId, isNotEmpty);
    expect(logs.single.durationMs, isNonNegative);
    expect(
      (await client.listDevLogs(traceId: logs.single.traceId)).single.id,
      logs.single.id,
    );
    await client.clearDevLogs();
    expect(await client.listDevLogs(), isEmpty);
  });

  test(
    'schema v7 events, edges, aliases and recall survive native JSON',
    () async {
      expect(Claim.fromJson({}).salience, 0.5);
      expect(Claim.fromJson({}).modality, Modality.fact);
      expect(ClaimEdge.fromJson({}).weight, 1);
      expect(NodeMeta.fromJson({}).chronicleStatus, isNull);
      expect(WorldState.fromJson({}).edges, isEmpty);
      final s = await client.createSession(inlineScenario: const Scenario());
      final state = await client.commitCognition(
        s.id,
        const CognitivePatch(
          entities: [
            Entity(name: '药师', aliases: ['青姨'], kind: 'person'),
          ],
          claims: [
            Claim(
              id: 'a',
              kind: ClaimKind.event,
              subjectEntityId: '青姨',
              value: '采药',
              salience: 0.9,
              participants: [
                ClaimParticipant(entityId: '我', role: ParticipantRole.witness),
              ],
            ),
            Claim(
              id: 'b',
              kind: ClaimKind.event,
              subjectEntityId: '我',
              value: '服药',
              modality: Modality.plan,
            ),
          ],
          edges: [
            ClaimEdge(
              fromClaimId: 'a',
              toClaimId: 'b',
              kind: EdgeKind.enables,
              weight: 0.75,
            ),
          ],
        ),
      );
      expect(
        state.claims.first.participants.single.role,
        ParticipantRole.witness,
      );
      expect(state.entities.last.aliases, ['青姨']);
      expect(state.edges.single.weight, 0.75);
      final map = await client.starMap(s.id);
      expect(
        map.edges.any(
          (e) => e.id == state.edges.single.id && e.kind == 'enables',
        ),
        isTrue,
      );
      final ray = await client.recallXRay(s.id, text: '青姨');
      expect(ray.mode, 'preview');
      expect(ray.selectedEdgeIds, [state.edges.single.id]);
      expect(
        ray.items.where((i) => i.included && i.kind == 'event'),
        hasLength(2),
      );
      final node = await client.appendMessage(s.id, '去拿药');
      await expectLater(
        client.backfillChronicle(s.id, node.id),
        throwsA(isA<ApiFailure>()),
      );
    },
  );

  test('opening, immutable branch and bookmark', () async {
    expect(client.connection.schemaVersion, 9);
    final scenario = (await client.listScenarios()).single;
    expect(scenario.title, '重生高中之我的大脑有AI');
    expect(await client.listCharacters(), isEmpty);
    expect(await client.listWorlds(), isEmpty);
    final session = await client.createSession(
      scenarioId: scenario.id,
      openingIndex: 1,
      playerOverrideMode: PlayerOverrideMode.mergeIdentity,
      playerCustomName: '林归',
    );
    final id = session.id;
    expect(
      (await client.story(id)).single.content,
      scenario.openings[1]
          .replaceAll('{{user}}', '林归')
          .replaceAll('{{char}}', scenario.cast.first.name),
    );
    final node = await client.appendMessage(id, '听见了汽笛声。');
    expect(node.speakerName, '林归');
    final mark = await client.createBookmark(id, '码头');
    final branch = await client.forkBranch(id, node.id, '旧城');
    expect(branch.activeBranchRefId, isNot(session.activeBranchRefId));
    expect((await client.story(id)).last.id, node.id);
    final edited = await client.editNode(id, node.id, '只剩下潮声。');
    expect((await client.search('潮声')).single.id, edited.id);
    await client.deleteFromNode(id, edited.id);
    expect(await client.story(id), hasLength(1));
    await client.restoreBookmark(mark.id);
    expect((await client.story(id)).last.id, node.id);
    expect(await client.refs(id, kind: RefKind.branch), hasLength(3));
    await client.deleteBookmark(mark.id);
    expect(await client.refs(id, kind: RefKind.bookmark), isEmpty);
  });

  test('generated profiles, resource paging and v1 import', () async {
    final card = await client.putCharacter(
      const Character(
        name: '林归',
        appearance: CharacterAppearance(defaultOutfit: OutfitClear()),
        voice: CharacterVoiceProfile(
          emotionOverrides: {'joy': VoiceEmotionOverride(speed: 1.1)},
        ),
      ),
    );
    final raw = await client.exportResource(ResourceKind.character, card.id);
    final copy = Character.fromJson(await client.importResource(raw));
    expect(copy.id, isNot(card.id));
    expect(copy.appearance.defaultOutfit, isA<OutfitClear>());
    expect(copy.voice.emotionOverrides['joy']!.speed, 1.1);
    expect(
      await client.listCharacters(page: const Page(limit: 1, offset: 1)),
      hasLength(1),
    );
    await client.deleteResource(ResourceKind.character, copy.id);
    await client.putRecallSettings(const RecallSettings(enableRerank: true));
    expect((await client.recallSettings()).enableRerank, isTrue);
    final seeded = (await client.listImageProfiles()).single;
    expect(seeded.naiParams!.steps, 23);
    expect(
      seeded.connectionId,
      (await client.listImageConnections()).single.id,
    );
    expect((await client.listImagePromptPresets()), hasLength(8));
    expect((await client.listImageStylePresets()), hasLength(4));
    final style = await client.importStylePresetJson(
      '{"name":"二次元","backendType":"comfyui","positivePrefix":"line art","positiveSuffix":"","negativePrompt":"noise"}',
    );
    final conn = await client.putImageConnection(
      const ImageConnection(
        name: "本机",
        backendType: ImageBackendType.comfyUi,
        endpoint: "http://127.0.0.1:8188",
      ),
    );
    final preset = await client.putImagePromptPreset(
      const ImagePromptPreset(
        name: "自定义",
        backendType: ImageBackendType.comfyUi,
        systemRules: "画雨景",
      ),
    );
    final profile = await client.putImageProfile(
      ImageProfile(
        name: '画室',
        backendType: ImageBackendType.comfyUi,
        connectionId: conn.id,
        llmPresetId: preset.id,
        defaultStylePresetId: style.id,
      ),
    );
    expect(
      (await client.listImageProfiles())
          .singleWhere((p) => p.id == profile.id)
          .name,
      '画室',
    );
    final cover = await client.uploadAsset(
      Uint8List.fromList([1, 2]),
      mimeType: 'image/png',
    );
    expect(
      (await client.bindAssetToProfileCover(cover.id, profile.id)).coverAssetId,
      cover.id,
    );
    expect((await client.getMediaSettings()).contextPreviousMessages, 3);
    await client.putMediaSettings(const MediaSettings(ttsPlaybackRate: 1.5));
    expect((await client.getMediaSettings()).ttsPlaybackRate, 1.5);
    await client.putTtsProfile(const TtsProfile(name: '朗读', voiceId: 'river'));
    expect((await client.listTtsProfiles()).single.voiceId, 'river');
    await client.putSttProfile(const SttProfile(name: '听写', language: 'zh'));
    expect((await client.listSttProfiles()).single.language, 'zh');
  });

  test('skills, tracker state, memory edits and projected recall', () async {
    final skill = await client.putSkill(
      const Skill(
        name: '检定',
        triggerHint: '行船',
        instructions: '测试',
        enabled: true,
      ),
    );
    expect((await client.listSkills()).single.id, skill.id);
    final scenario = await client.putScenario(
      const Scenario(
        title: '码头',
        uiBundleAssetId: 'test-ui',
        trackers: [
          TrackerDef(
            key: 'hp',
            label: '体力',
            min: 0,
            max: 10,
            initialValue: 8,
            showInHud: true,
          ),
        ],
      ),
    );
    final session = await client.createSession(scenarioId: scenario.id);
    final sid = session.id;
    final initial = await client.stageState(sid);
    expect(initial.uiBundleAssetId, 'test-ui');
    expect(initial.trackers.single.value, 8);
    final state = await client.commitCognition(
      sid,
      const CognitivePatch(
        advanceMinutes: 60,
        claims: [
          Claim(subjectEntityId: '我', predicate: 'location', value: '旧港'),
        ],
      ),
    );
    final claim = state.claims.single.id;
    expect(state.time, contains('01:00'));
    expect((await client.starMap(sid, maxDepth: 0)).state.claims, isEmpty);
    expect(
      (await client.changeClaim(
        sid,
        claim,
        ClaimAction.confirm,
      )).claims.single.confirmed,
      isTrue,
    );
    final updated = await client.editClaim(sid, claim, '海岸');
    expect((await client.exportCognition(sid)).claims.single.value, '海岸');
    final ray = await client.recallXRay(sid, text: '海岸');
    expect(ray.items.any((v) => v.sources.contains('fts')), isTrue);
    await client.changeClaim(sid, updated.claims.single.id, ClaimAction.forget);
    expect((await client.stageState(sid)).claims, isEmpty);
    await client.deleteResource(ResourceKind.scenario, scenario.id);
    expect((await client.stageState(sid)).trackers.single.value, 8);
  });

  test(
    'media, standalone scenario, group changes and recovery through FRB',
    () async {
      final baseline = await client.storageStats();
      final card = await client.putCharacter(const Character(name: '测试'));
      final asset = await client.uploadAsset(
        Uint8List.fromList([1, 2, 3]),
        mimeType: 'image/png',
        cache: true,
      );
      await client.bindAssetToCharacter(asset.id, card.id, AssetSlot.avatar);
      expect(
        await client.bulkUpdateGroup(ResourceKind.character, [card.id], '港口'),
        1,
      );
      final draft = Scenario(
        title: '新故事',
        cast: await client.listCharacters(),
        openings: ['第一句。第二句。'],
      );
      final pack = await client.exportScenarioPackage(
        scenario: draft,
        outputPath: '${dir.path}/story.vela',
      );
      final imported = await client.importScenarioPackage(pack.path);
      final session = await client.createSession(scenarioId: imported.id);
      expect(session.scenarioSnapshot.cast.single.group, '港口');
      expect(
        session.scenarioSnapshot.cast.single.appearance.avatarAssetId,
        asset.id,
      );
      final node = (await client.story(session.id)).single;
      final lines = await client.prepareAudioScript(session.id, node.id);
      expect(lines.length, greaterThan(1));
      final line = await client.updateAudioLine(
        lines.first.id,
        spokenText: '新台词',
        emotion: 'happy',
      );
      expect(line.line!.emotion, 'happy');
      expect(
        (await client.listAnnotations(node.id)).first.line!.spokenText,
        '新台词',
      );
      expect(await client.listMediaLibrary(kind: MediaKind.audio), isEmpty);
      final stats = await client.storageStats();
      expect(stats.imageBytes, baseline.imageBytes + 3);
      expect(stats.reclaimableBytes, 0);
      expect(stats.storyBytes, greaterThan(0));
      final path = '${dir.path}/local.velaria.enc';
      await expectLater(
        client.backup(path, includeSecrets: true),
        throwsA(isA<ApiFailure>()),
      );
      await client.backup(path, passphrase: 'local-test');
      expect(
        await client.bulkDeleteResources(ResourceKind.character, [card.id]),
        1,
      );
      expect(
        (await client.session(session.id)).protagonistCharacterId,
        card.id,
      );
      expect(await client.garbageCollectAssets(), 0);
      expect((await client.listTrash()).single.id, card.id);
      await client.restoreTrash(TrashKind.character, card.id);
      expect((await client.listCharacters()).single.id, card.id);
      await client.restore(path, passphrase: 'local-test');
      expect((await client.asset(asset.id)).info.byteLength, 3);
      expect(
        (await client.session(session.id)).protagonistCharacterId,
        card.id,
      );
    },
  );

  test('sandbox, player, health, diagnostics and trash DTOs', () async {
    final player = await client.putPlayerProfile(
      const PlayerProfile(name: '乐乐', note: '转学生', isDefault: true),
    );
    expect((await client.listPlayerProfiles()).single.id, player.id);
    const draft = Scenario(title: '新班级', openings: ['你好，{{user}}。']);
    expect(await client.checkScenarioHealth(draft), isEmpty);
    final test = await client.createSession(
      inlineScenario: draft,
      sandbox: true,
    );
    expect(test.playerName, player.name);
    expect(test.playerProfileSnapshot?.note, player.note);
    expect(await client.listSessions(), isEmpty);
    await client.deleteSession(test.id);
    expect(await client.listTrash(), isEmpty);
    await client.deleteResource(ResourceKind.playerProfile, player.id);
    expect(await client.purgeTrash(kind: TrashKind.playerProfile), 1);
    expect((await client.diagnosticsSnapshot()).safeMode, isTrue);
    expect(await client.listActiveTasks(), isEmpty);
    expect(await client.cancelTask('unknown'), false);
    expect(TrackerKind.enumValue.toJson(), 'enum');
  });

  test('FRB binary reads and full database restore', () async {
    final bytes = Uint8List.fromList(List.generate(300000, (i) => i % 251));
    final a = await client.uploadAsset(
      bytes,
      mimeType: 'application/octet-stream',
      cache: true,
    );
    final reader = await client.asset(a.id);
    expect(await reader.read(offset: 1, limit: 2), [1, 2]);
    expect(await reader.readAll(), bytes);
    final path = '${dir.path}/full.sqlite';
    await client.backup(path);
    expect(await client.clearCache(), 1);
    await expectLater(reader.read(), throwsA(isA<ApiFailure>()));
    final poller = client.eventPoller();
    final cursor = await client.restore(path);
    expect((await poller.poll()).single.event, isA<EventRestored>());
    expect(poller.cursor, cursor);
    expect(await reader.read(offset: 100, limit: 1), [100]);
    await client.close();
    await expectLater(client.status(), throwsA(isA<ApiFailure>()));
  });

  test('deleting a live session ends a waiting follower', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
      );
      request.response.write(
        'data: {"choices":[{"delta":{"content":"waiting"}}]}\n\n',
      );
      await request.response.flush();
    });
    await client.putLlmProfile(
      LlmProfile(
        name: '测试',
        model: 'demo',
        baseUrl: 'http://127.0.0.1:${server.port}',
      ),
    );
    final s = await client.createSession(inlineScenario: const Scenario());
    final turn = await client.nextTurn(s.id);
    final log = <Event>[];
    final done = client.follow(turn).forEach(log.add);
    await client.deleteSession(s.id);
    await done.timeout(const Duration(seconds: 2));
    expect(log.whereType<EventFailed>(), isEmpty);
    final page = await client.events(after: turn.cursor);
    expect(
      page.map((v) => v.event).whereType<EventSessionDeleted>(),
      hasLength(1),
    );
  });

  test(
    'skipReply commits the patch and director preview round-trips',
    () async {
      await client.putAppSettings(const AppSettings(enableDirector: true));
      final s = await client.createSession(
        inlineScenario: const Scenario(openings: ['廊灯微晃。']),
        enableDirector: true,
        directorMode: DirectorMode.director,
        directorPreview: true,
        directorNotes: const [
          DirectorNote(id: 'note-1', text: '保持冷峻节奏', enabled: true),
        ],
      );
      expect(s.enableDirector, isTrue);
      expect(s.directorMode, DirectorMode.director);
      expect(s.directorPreview, isTrue);
      expect(s.directorNotes.single.text, '保持冷峻节奏');

      final preview = await client.previewDirector(s.id, content: '我推开铁门。');
      expect(preview.previewId, isNotEmpty);
      expect(
        await client.discardDirectorPreview(s.id, previewId: preview.previewId),
        isTrue,
      );

      final StoryNode node = await client.sendMessage(
        s.id,
        '口信',
        skipReply: true,
        prePatch: const CognitivePatch(
          advanceMinutes: 3,
          entities: [
            Entity(name: '甲'),
            Entity(name: '乙'),
          ],
          claims: [
            Claim(
              id: 'fact',
              subjectEntityId: '我',
              predicate: 'custom',
              value: '约定',
              quote: '口信',
            ),
          ],
          knowledge: [
            KnowledgePatch(
              claimId: 'fact',
              entityId: '甲',
              sourceEntityId: '乙',
              via: Via.told,
            ),
          ],
        ),
      );
      expect((await client.stageState(s.id)).clock.elapsedMinutes, 3);
      expect((await client.story(s.id)).last.id, node.id);
    },
  );

  test('phase 2 director state, tracks, arcs, clocks, confer and instant cue round-trip', () async {
    await client.putAppSettings(const AppSettings(enableDirector: true));
    final s = await client.createSession(
      inlineScenario: const Scenario(openings: ['旧码头雾色渐浓。']),
      enableDirector: true,
      directorMode: DirectorMode.gentle,
    );
    expect(s.directorMode, DirectorMode.gentle);
    final switched = await client.updateSession(
      s.id,
      directorMode: DirectorMode.arc,
    );
    expect(switched.directorMode, DirectorMode.arc);

    await client.commitCognition(
      s.id,
      const CognitivePatch(
        threads: [
          ThreadPatch(
            title: '潮汐司巡哨逼近',
            kind: 'clock',
            summary: '港口巡查步步收紧',
            clockKind: ClockKind.eventPressure,
            pressureDelta: 3,
            pressureMax: 4,
          ),
        ],
      ),
    );

    final initial = await client.directorState(s.id);
    expect(initial.backstageRunning, isFalse);
    expect(initial.backstage.directed, isNull);
    expect(initial.backstage.activeArc, isNull);
    expect(initial.clockThreads, hasLength(1));
    expect(initial.clockThreads.single.clockKind, ClockKind.eventPressure);
    expect(initial.clockThreads.single.pressure, 1);
    expect(initial.clockThreads.single.pressureMax, 4);

    final withTrack = await client.applyDirectedTrack(
      s.id,
      track: const DirectedTrack(title: '暗巷试探', steps: ['借递伞拉近距离', '反问火漆来历']),
    );
    expect(withTrack.backstage.directed?.title, '暗巷试探');
    expect(withTrack.backstage.directed?.steps, ['借递伞拉近距离', '反问火漆来历']);
    expect(withTrack.backstage.directed?.currentStep, 0);

    final clearedTrack = await client.applyDirectedTrack(s.id, track: null);
    expect(clearedTrack.backstage.directed, isNull);

    final withArc = await client.updateDirectorArc(
      s.id,
      customCue: const StoryCue(
        title: '雾夜密信',
        opening: '窗外忽有湿润的叩击声，信封自门缝滑入。',
        core: '确认来信真伪与送信人的立场。',
        development: '巡哨灯火掠过窗棂，逼迫双方当场决断。',
        closing: '收好密信或当众焚毁，各自立下约定。',
        estimatedTurns: 3,
        isCrisis: false,
      ),
    );
    expect(withArc.backstage.activeArc?.cue.title, '雾夜密信');
    expect(withArc.backstage.activeArc?.stage, ArcStage.opening);

    final abandonedArc = await client.updateDirectorArc(
      s.id,
      abandonActiveArc: true,
    );
    expect(abandonedArc.backstage.activeArc, isNull);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      final Map<String, Object?> payload = body.contains('history')
          ? {
              'reply': '可以让她在雨檐下先亮出一半印记，把选择权留给你。',
              'proposal': {
                'title': '檐下试探',
                'steps': ['递出半枚火漆印', '观察对方神色再决定是否摊牌'],
              },
            }
          : {
              'title': '失声的雾笛',
              'opening': '远处码头忽然响起三短一长的异常汽笛。',
              'core': '船员暗语与巡哨暗号同时出现，氛围骤紧。',
              'development': '窗外脚步折返，书店后门轻响。',
              'closing': '决定开门迎客还是借暗门脱身。',
              'estimatedTurns': 2,
              'isCrisis': false,
            };
      final event = jsonEncode({
        'choices': [
          {
            'delta': {'content': jsonEncode(payload)},
            'finish_reason': 'stop',
          },
        ],
      });
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      request.response.add(utf8.encode('data: $event\n\ndata: [DONE]\n\n'));
      await request.response.close();
    });
    final model = await client.putLlmProfile(
      LlmProfile(
        name: '导演模型',
        model: 'director-demo',
        baseUrl: 'http://127.0.0.1:${server.port}',
      ),
    );

    final confer = await client.conferDirector(
      s.id,
      message: '想让她先露一点口风，但别直接摊牌。',
      history: const [
        DirectorChatTurn(role: 'user', content: '前面节奏有点慢'),
        DirectorChatTurn(role: 'assistant', content: '可以先给一点试探'),
      ],
      profileId: model.id,
    );
    expect(confer.reply, '可以让她在雨檐下先亮出一半印记，把选择权留给你。');
    expect(confer.proposal?.title, '檐下试探');
    expect(confer.proposal?.steps, hasLength(2));

    final instantCue = await client.rollInstantCue(
      s.id,
      focusHint: '围绕旧码头汽笛声',
      profileId: model.id,
    );
    expect(instantCue.title, '失声的雾笛');
    expect(instantCue.opening, isNotEmpty);
    expect((await client.directorState(s.id)).backstage.activeArc, isNull);
  });

  test(
    'belief corrections and the director lens cross the native bridge',
    () async {
      final s = await client.createSession(inlineScenario: const Scenario());
      final state = await client.commitCognition(
        s.id,
        const CognitivePatch(
          claims: [
            Claim(
              id: 'k',
              subjectEntityId: '我',
              predicate: 'secret',
              value: '保险柜',
            ),
          ],
          knowledge: [
            KnowledgePatch(entityId: '我', claimId: 'k', via: Via.witnessed),
          ],
        ),
      );
      final holder = state.entities.single.id;
      final claim = state.claims.single.id;
      final revised = await client.reviseEntityBelief(
        s.id,
        holder,
        claim,
        Attitude.accepts,
        believedValue: '抽屉',
      );
      expect(revised.knowledge.single.via, Via.witnessed);
      expect(revised.rifts, isEmpty);
      final map = await client.starMap(
        s.id,
        perspective: Perspective.director,
        viewerEntityId: holder,
      );
      expect(map.state.rifts.single.kind, 'misbelief');
      expect(
        map.points.singleWhere((p) => p.id == claim).knowledgeStatus,
        'misbelieved',
      );
      final forgotten = await client.forgetClaimForEntity(s.id, holder, claim);
      expect(forgotten.claims, isEmpty);
      expect(
        (await client.starMap(s.id, viewerEntityId: holder)).state.rifts,
        isEmpty,
      );
    },
  );

  test(
    'plugin quick actions, phrases and draft resets cross the native bridge',
    () async {
      final settings = await client.putAppSettings(
        const AppSettings(
          safeMode: false,
          quickPhrases: [QuickPhrase(label: '询问', text: '你看到了什么？')],
        ),
      );
      expect(settings.quickPhrases.single.id, isNotEmpty);
      expect((await client.appSettings()).quickPhrases.single.text, '你看到了什么？');
      final raw = await buildPlugin(
        pluginId: 'notes',
        name: '便笺',
        quickActions: [
          PluginQuickAction(
            id: 'draft',
            label: '草稿',
            kind: QuickActionKind.runAction,
            payload: '纸条',
          ),
        ],
        hooks: [
          LifecycleHook(
            id: 'quick',
            event: HookEvent.onQuickAction,
            transport: HookTransport.script,
            script: "(e,a)=>{a.commitKv.set('draft',e.payload);return {notice:'完成',fillDraft:e.payload}}",
          ),
          LifecycleHook(
            id: 'after',
            event: HookEvent.afterLlmReply,
            transport: HookTransport.script,
            script: "e=>e.attempt===0?{retry:true}:{cards:[{title:'附注',body:'隐藏线索'}]}",
          ),
        ],
      );
      await client.importPluginPackage(raw);
      await client.togglePlugin('notes', true);
      expect(
        (await client.listPlugins()).single.quickActions.single.kind,
        QuickActionKind.runAction,
      );
      final s = await client.createSession(
        inlineScenario: const Scenario(openings: ['开始']),
      );
      final result = await client.runPluginQuickAction(
        'notes',
        'draft',
        sessionId: s.id,
      );
      expect(result.fillDraft, '纸条');
      expect(result.notice, '完成');
      expect(await client.getPluginKv('notes', 'draft', sessionId: s.id), '纸条');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        request.response.add(
          utf8.encode(
            r'data: {"choices":[{"delta":{"content":"正文"}}]}'
            '\n\ndata: [DONE]\n\n',
          ),
        );
        await request.response.close();
      });
      await client.putLlmProfile(
        LlmProfile(
          name: '测试',
          model: 'test',
          baseUrl: 'http://127.0.0.1:${server.port}',
        ),
      );
      final Generation g = await client.sendMessage(s.id, '查看');
      final log = await client.follow(g).toList();
      expect(
        log.whereType<EventResetDraft>().single.generationId,
        g.generationId,
      );
      expect(log.whereType<EventDelta>(), hasLength(2));
      final PassageCard card = (await client.story(s.id))
          .last
          .meta
          .cards
          .single;
      expect(card.pluginId, 'notes');
      expect(card.body, '隐藏线索');
      expect(card.id, isNotEmpty);
      await client.putAppSettings(const AppSettings());
      await expectLater(
        client.runPluginQuickAction('notes', 'draft', sessionId: s.id),
        throwsA(isA<ApiFailure>()),
      );
    },
  );

  test('a generation is replayable from its acceptance cursor', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      request.response.add(
        utf8.encode(
          'data: {"choices":[{"delta":{"content":"雾散了。"},"finish_reason":"length"}]}\n\ndata: [DONE]\n\n',
        ),
      );
      await request.response.close();
    });
    await client.putLlmProfile(
      LlmProfile(
        name: '测试',
        model: 'demo',
        baseUrl: 'http://127.0.0.1:${server.port}',
      ),
    );
    final s = await client.createSession(inlineScenario: const Scenario());
    final poller = client.eventPoller();
    final ready = poller.wait();
    final Generation turn = await client.sendMessage(
      s.id,
      '天亮了吗？',
      outcomeBrief: '天色渐明',
    );
    expect((await ready).first.event, isA<EventActiveTasksChanged>());
    final events = await client.follow(turn).toList();
    expect(
      events.whereType<EventStarted>().single.generationId,
      turn.generationId,
    );
    expect(events.whereType<EventStarted>().single.pseudoStream, isFalse);
    expect(events.whereType<EventDelta>().single.text, '雾散了。');
    expect((events.last as EventFinished).finishReason, FinishReason.length);
    final reply = (await client.story(s.id)).last;
    expect(reply.role, StoryRole.narrator);
    expect(reply.meta.finishReason, FinishReason.length);
    expect((await client.follow(turn).toList()).length, events.length);
    final rewrite = await client.regenerateLast(s.id, guidance: '描写雾气');
    expect(await client.follow(rewrite).last, isA<EventFinished>());
    expect((await client.story(s.id)).last.id, isNot(reply.id));
    await client.deleteSession(s.id);
    expect(
      await client.follow(turn).toList().timeout(const Duration(seconds: 2)),
      isEmpty,
    );
  });

  test('beforeDirector and afterDirector hook events round-trip', () async {
    expect(HookEvent.beforeDirector.toJson(), 'before_director');
    expect(HookEvent.afterDirector.toJson(), 'after_director');
    expect(HookEvent.fromJson('before_director'), HookEvent.beforeDirector);
    expect(HookEvent.fromJson('after_director'), HookEvent.afterDirector);

    final before = await client.putLifecycleHook(
      const LifecycleHook(
        name: 'director-before',
        event: HookEvent.beforeDirector,
        transport: HookTransport.script,
        script: 'e => ({})',
        enabled: false,
      ),
    );
    final after = await client.putLifecycleHook(
      const LifecycleHook(
        name: 'director-after',
        event: HookEvent.afterDirector,
        transport: HookTransport.script,
        script: 'e => ({})',
        enabled: false,
      ),
    );
    expect(before.event, HookEvent.beforeDirector);
    expect(after.event, HookEvent.afterDirector);
    final hooks = await client.listLifecycleHooks();
    expect(
      hooks.map((h) => h.event),
      containsAll([HookEvent.beforeDirector, HookEvent.afterDirector]),
    );
  });
}
