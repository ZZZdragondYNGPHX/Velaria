import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/llm_endpoint_preview.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'native_library.dart';

class _LongReplyGateway extends DemoVelariaGateway {
  static const cluster = '👩🏽‍🚀';

  @override
  Future<StageStateVm> nextTurn(
    String sessionId, {
    String? directorPreviewId,
    DirectorBriefPatch? directorBriefOverride,
    bool retryPendingUser = false,
    StageStreamCallback? onStream,
  }) async {
    final stage = await super.nextTurn(
      sessionId,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      retryPendingUser: retryPendingUser,
      onStream: onStream,
    );
    return editPassage(sessionId, stage.passages.last.id, cluster * 240);
  }
}

void main() {
  const host = 'https://gw.example';
  LlmEndpointPreview preview(
    String url, {
    LlmBackendKindVm backend = LlmBackendKindVm.openAiCompat,
    bool pseudo = false,
    bool reasoning = false,
  }) => previewLlmEndpoint(
    endpoint: url,
    backend: backend,
    model: 'models/demo',
    reasoningEffort: reasoning ? LlmReasoningEffortVm.xhigh : null,
    streamMode: pseudo
        ? LlmStreamModeVm.pseudoStream
        : LlmStreamModeVm.streaming,
  );

  test('地址保留版本、子路径、完整尾缀和 Azure 查询参数', () {
    for (final prefix in [
      '',
      '/',
      '/v1',
      '/v1/',
      '/api/v3',
      '/api/paas/v4',
      '/compatible-mode/v1',
      '/api/v1',
      '/v1beta/openai',
    ]) {
      final path = prefix == '' || prefix == '/'
          ? '/v1'
          : prefix.replaceFirst(RegExp(r'/$'), '');
      const query = '?api-version=2024-10-21';
      expect(
        preview(' $host$prefix$query ', reasoning: true).urls.single,
        '$host$path/chat/completions$query',
      );
    }
    const api = 'https://api.openai.com';
    expect(preview(api).urls.single, '$api/v1/chat/completions');
    expect(preview(api, reasoning: true).urls.single, '$api/v1/responses');
    expect(
      preview('$api/v1/chat/completions/', reasoning: true).urls.single,
      '$api/v1/chat/completions',
    );
    expect(preview('$host/responses').urls.single, '$host/responses');
    for (final (backend, path) in [
      (LlmBackendKindVm.anthropic, '/v1/messages'),
      (LlmBackendKindVm.ollama, '/api/chat'),
    ]) {
      expect(preview(host, backend: backend).urls.single, '$host$path');
      expect(
        preview('$host$path/', backend: backend).urls.single,
        '$host$path',
      );
    }
    final rerankPreview = preview('$host/api/v3/rerank');
    expect(rerankPreview.urls.single, '$host/api/v3/rerank');
    expect(rerankPreview.purpose, LlmEndpointPurpose.rerank);
    expect(
      rerankPreview.displayText,
      startsWith('精排端点 · $host/api/v3/rerank'),
    );
    expect(rerankPreview.displayText, contains('不作正文生成'));

    final embedPreview = preview('$host/api/v3/embeddings/');
    expect(embedPreview.urls.single, '$host/api/v3/embeddings');
    expect(embedPreview.purpose, LlmEndpointPurpose.embedding);
    expect(
      embedPreview.displayText,
      startsWith('向量端点 · $host/api/v3/embeddings'),
    );
    expect(embedPreview.displayText, contains('不作正文生成'));

    final directEmbedPreview = preview('$host/api/v3/embeddings#');
    expect(directEmbedPreview.direct, isTrue);
    expect(directEmbedPreview.purpose, LlmEndpointPurpose.chat);
    expect(
      directEmbedPreview.displayText,
      '实际请求：$host/api/v3/embeddings（原样直发）',
    );
  });

  test('Gemini 模型资源、传输模式、显式方法和原样直发', () {
    const gemini = LlmBackendKindVm.gemini;
    const path = '$host/v1beta/models/demo';
    for (final query in [
      'route=alpha&alt=sse',
      'alt=json&route=alpha&%61lt=sse',
    ]) {
      final input = '$path:streamGenerateContent?$query';
      expect(
        preview(input, backend: gemini, pseudo: true).urls.single,
        '$path:generateContent?route=alpha',
      );
      expect(
        preview(input, backend: gemini).urls.single,
        '$path:streamGenerateContent?route=alpha&alt=sse',
      );
    }
    expect(
      preview('$path?alt=sse', backend: gemini, pseudo: true).urls.single,
      '$path:generateContent',
    );
    expect(
      preview(host, backend: gemini).urls.single,
      '$host/v1beta/models/demo:streamGenerateContent?alt=sse',
    );
    expect(
      preview(host, backend: gemini, pseudo: true).urls.single,
      '$host/v1beta/models/demo:generateContent',
    );
    expect(
      preview('$host/models/pinned?x=1', backend: gemini).urls.single,
      '$host/models/pinned:streamGenerateContent?x=1&alt=sse',
    );
    expect(
      preview(
        '$host/models/x:streamGenerateContent/',
        backend: gemini,
        pseudo: true,
      ).urls.single,
      '$host/models/x:generateContent',
    );
    expect(
      preview(
        '$host/x:streamGenerateContent?alt=json#',
        backend: gemini,
      ).urls.single,
      '$host/x:streamGenerateContent?alt=json',
    );
    expect(
      preview(
        '$host/x:streamGenerateContent?x=1#',
        backend: gemini,
      ).urls.single,
      '$host/x:streamGenerateContent?x=1&alt=sse',
    );
    for (final kind in LlmBackendKindVm.values) {
      const url = '$host/custom/%2F/?x=1&x=2';
      final result = preview('$url#', backend: kind);
      expect(result.direct, isTrue);
      expect(result.urls.single, url);
    }
  });

  test('预览拒绝带凭据、非空片段和非回环 HTTP，不回显敏感输入', () {
    for (final url in [
      for (final key in [
        'key',
        'api_key',
        'apikey',
        'TOKEN',
        'access_token',
        'accessToken',
        'refresh_token',
        'client_secret',
        'id-token',
        'passwd',
        'xGoogApiKey',
        'secret',
        'password',
        'auth',
        'authorization',
        'sig',
        'signature',
        'x-api-key',
        'X-Goog-Api-Key',
        '%61pi-key',
      ])
        '$host?x=1&$key=hidden#',
      'https://user:hidden@gw.example',
      '$host#part',
      'http://gw.example',
      '$host?%FF=x',
    ]) {
      final result = preview(url);
      expect(result.urls, isEmpty, reason: url);
      expect(result.error, isNotEmpty);
      expect(result.error, isNot(contains('hidden')));
    }
    expect(
      preview(
        'http://[::1]:11434',
        backend: LlmBackendKindVm.ollama,
      ).urls.single,
      'http://[::1]:11434/api/chat',
    );
  });

  test('Demo 默认窗口、输出预算、小窗口减半、显式上限', () async {
    final gateway = DemoVelariaGateway();
    addTearDown(gateway.dispose);
    expect((await gateway.diagnosticsSnapshot()).schemaVersion, 9);
    const p = ProviderVm(
      id: 'demo',
      name: 'demo',
      kind: ProviderKind.llm,
      presetKey: 'anthropic',
      endpoint: host,
      modelId: 'test',
      thinkingBudget: 16383,
    );
    expect((await gateway.saveProvider(p)).contextWindow, 128000);
    await expectLater(
      gateway.saveProvider(p.copyWith(thinkingBudget: 16384)),
      throwsFormatException,
    );
    await gateway.saveProvider(
      p.copyWith(contextWindow: 16385, thinkingBudget: 8191),
    );
    await expectLater(
      gateway.saveProvider(
        p.copyWith(contextWindow: 16385, thinkingBudget: 8192),
      ),
      throwsFormatException,
    );
    await gateway.saveProvider(
      p.copyWith(contextWindow: 4096, thinkingBudget: 2047),
    );
    await expectLater(
      gateway.saveProvider(
        p.copyWith(contextWindow: 4096, thinkingBudget: 2048),
      ),
      throwsFormatException,
    );
    await gateway.saveProvider(
      p.copyWith(contextWindow: 1000000, maxOutputTokens: 200000),
    );
    await expectLater(
      gateway.saveProvider(
        p.copyWith(contextWindow: 200000, maxOutputTokens: 200000),
      ),
      throwsFormatException,
    );
  });

  Finder byKey(String key) => find.byKey(Key(key));
  Future<void> tap(WidgetTester t, String key) async {
    final target = byKey(key);
    await t.pumpAndSettle();
    await t.ensureVisible(target);
    await t.pump();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  void desktop(WidgetTester t) {
    t.view.physicalSize = const Size(1280, 920);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('模型表单默认值、现代参数往返、角色和传输模式实时预览', (t) async {
    desktop(t);
    final gateway = DemoVelariaGateway();
    await t.pumpWidget(VelaApp(gateway: gateway));
    await t.pumpAndSettle();
    await tap(t, 'vela_nav_settings');
    expect(find.text('叙事与视角'), findsWidgets);
    await tap(t, 'vela_llm_preset_openai');
    expect(LlmBackendKindVm.values.map((b) => b.label), [
      'OpenAI 兼容',
      'Gemini',
      'Anthropic',
      'Ollama',
    ]);
    expect(find.text('本机模型'), findsNothing);
    expect(byKey('vela_llm_stream_mode_selector'), findsOneWidget);
    String address() =>
        t.widget<Text>(byKey('vela_llm_endpoint_preview')).data!;
    expect(address(), '实际请求：https://api.openai.com/v1/chat/completions');
    await tap(t, 'vela_provider_save_confirm');
    Future<ProviderVm> saved() async =>
        (await gateway.listProviders()).singleWhere((p) => p.name == 'OpenAI');
    final initial = await saved();
    expect(initial.contextWindow, 128000);
    expect(initial.maxOutputTokens, isNull);
    expect(initial.streamMode, LlmStreamModeVm.streaming);
    await tap(t, 'vela_llm_edit_${initial.id}');
    await tap(t, 'vela_llm_advanced_toggle');
    final context = byKey('vela_llm_context_window_field');
    final max = byKey('vela_llm_max_tokens_field');
    expect(t.widget<TextField>(context).controller!.text, '128000');
    expect(
      t.widget<TextField>(max).decoration!.hintText,
      '留空自动（正文 16384 / 辅助 8192）',
    );
    await t.enterText(context, '200000');
    await t.enterText(max, '32768');
    for (final name in ['auto', 'off', 'low', 'medium', 'high', 'xhigh']) {
      expect(byKey('vela_llm_effort_$name'), findsOneWidget);
    }
    await tap(t, 'vela_llm_effort_xhigh');
    expect(address(), endsWith('/v1/responses'));
    await t.enterText(
      byKey('vela_provider_endpoint_input'),
      '$host/api/v3/embeddings',
    );
    await t.pump();
    expect(address(), startsWith('向量端点 · $host/api/v3/embeddings'));
    await t.enterText(
      byKey('vela_provider_endpoint_input'),
      '$host/api/v3/rerank',
    );
    await t.pump();
    expect(address(), startsWith('精排端点 · $host/api/v3/rerank'));
    await tap(t, 'vela_llm_backend_gemini');
    await t.enterText(byKey('vela_provider_model_input'), 'g-model');
    await t.enterText(byKey('vela_provider_endpoint_input'), host);
    await t.pump();
    expect(
      address(),
      endsWith('/v1beta/models/g-model:streamGenerateContent?alt=sse'),
    );
    await tap(t, 'vela_llm_stream_pseudoStream');
    expect(address(), endsWith('g-model:generateContent'));
    await t.enterText(byKey('vela_provider_endpoint_input'), '$host/raw#');
    await t.pump();
    expect(address(), '实际请求：$host/raw（原样直发）');
    await t.enterText(
      byKey('vela_provider_endpoint_input'),
      '$host?token=hidden',
    );
    await t.pump();
    expect(address(), contains('凭据'));
    await tap(t, 'vela_provider_save_confirm');
    expect(byKey('vela_provider_save_error'), findsOneWidget);
    await t.enterText(
      byKey('vela_provider_endpoint_input'),
      'https://api.openai.com',
    );
    await tap(t, 'vela_llm_backend_openAiCompat');
    await tap(t, 'vela_provider_save_confirm');
    final updated = await saved();
    expect(updated.contextWindow, 200000);
    expect(updated.maxOutputTokens, 32768);
    expect(updated.reasoningEffort, LlmReasoningEffortVm.xhigh);
    expect(updated.streamMode, LlmStreamModeVm.pseudoStream);
    expect(find.textContaining('假流式 · 上下文 200000'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('Gemini 六档推理强度保存、再编辑与恢复自动', (t) async {
    desktop(t);
    final gateway = DemoVelariaGateway();
    await t.pumpWidget(VelaApp(gateway: gateway));
    await t.pumpAndSettle();
    await tap(t, 'vela_nav_settings');
    await tap(t, 'vela_llm_preset_gemini');
    await tap(t, 'vela_llm_advanced_toggle');
    for (final entry in const {
      'auto': '自动',
      'off': '关闭',
      'low': '低',
      'medium': '中',
      'high': '高',
      'xhigh': '极高',
    }.entries) {
      expect(
        find.descendant(
          of: byKey('vela_llm_effort_${entry.key}'),
          matching: find.text(entry.value),
        ),
        findsOneWidget,
      );
    }
    await tap(t, 'vela_llm_effort_off');
    await tap(t, 'vela_provider_save_confirm');
    Future<ProviderVm> saved() async =>
        (await gateway.listProviders()).singleWhere((p) => p.name == 'Gemini');
    final initial = await saved();
    expect(initial.reasoningEffort, LlmReasoningEffortVm.off);
    await tap(t, 'vela_llm_edit_${initial.id}');
    await t.enterText(
      byKey('vela_provider_model_input'),
      'pg-gemini-3.8-flash',
    );
    await tap(t, 'vela_provider_save_confirm');
    expect((await saved()).reasoningEffort, LlmReasoningEffortVm.off);
    await tap(t, 'vela_llm_edit_${initial.id}');
    await tap(t, 'vela_llm_advanced_toggle');
    await tap(t, 'vela_llm_effort_auto');
    await tap(t, 'vela_provider_save_confirm');
    expect((await saved()).reasoningEffort, isNull);
    await t.pump(const Duration(seconds: 4));
  });

  final library = nativeTestLibraryPath();
  if (File(library).existsSync()) {
    Future<NativeVelariaGateway> openGateway() async {
      final tmp = await Directory.systemTemp.createTemp('velaria-wave10-');
      addTearDown(() => tmp.delete(recursive: true));
      final gw = await NativeVelariaGateway.open(
        libraryPath: library,
        databasePath: '${tmp.path}/test.db',
        startBackgroundEventLoop: false,
        registerMemoryPressureObserver: false,
      );
      addTearDown(gw.dispose);
      return gw;
    }

    for (final viaTask in [false, true]) {
      test('假流式后处理可取消并落库原文，按任务取消 $viaTask', () async {
        final gw = await openGateway();
        await gw.setSafeMode(false);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final hookStarted = Completer<void>();
        server.listen((request) async {
          await request.drain<void>();
          if (request.uri.path == '/hook') {
            hookStarted.complete();
            return;
          }
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            '{"choices":[{"message":{"content":"完整原文"},"finish_reason":"stop"}]}',
          );
          await request.response.close();
        });
        final url = 'http://127.0.0.1:${server.port}';
        await gw.client.putLlmProfile(
          sdk.LlmProfile(
            name: '测试',
            model: 'demo',
            baseUrl: url,
            streamMode: sdk.StreamMode.pseudoStream,
          ),
        );
        await gw.client.putLifecycleHook(
          sdk.LifecycleHook(
            name: '等待',
            enabled: true,
            timeoutMs: 30000,
            event: sdk.HookEvent.afterLlmReply,
            transport: sdk.HookTransport.http,
            url: '$url/hook',
          ),
        );
        final stage = await gw.createSession(
          inlineScenario: const Scenario(openings: ['开场']),
        );
        final sid = stage.session.id;
        final result = gw.nextTurn(sid);
        const deadline = Duration(seconds: 5);
        await hookStarted.future.timeout(deadline);
        final stopped = viaTask
            ? gw.client.cancelTask(
                (await gw.client.listActiveTasks()).single.taskId,
              )
            : gw.stopGeneration(sid);
        expect(await stopped.timeout(deadline), isTrue);
        final reply = (await result.timeout(deadline)).passages.last;
        expect(reply.content, '完整原文');
        expect(reply.finishReason, FinishReasonKind.cancelled);
        expect((await gw.loadSession(sid)).passages.last.content, '完整原文');
      });
    }

    for (final startPseudo in [false, true]) {
      test('Hook 跨传输模式重试，初始假流式 $startPseudo', () async {
        final gw = await openGateway();
        await gw.setSafeMode(false);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final modes = <bool>[];
        server.listen((request) async {
          final body =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          final streaming = body['stream'] as bool;
          modes.add(streaming);
          final text = modes.length == 1 ? '旧稿' : '新稿';
          final response = jsonEncode({
            'choices': [
              {
                (streaming ? 'delta' : 'message'): {
                  'content': text,
                  'reasoning_content': '思考$text',
                },
                'finish_reason': 'stop',
              },
            ],
          });
          request.response.headers.contentType = streaming
              ? ContentType('text', 'event-stream', charset: 'utf-8')
              : ContentType.json;
          request.response.write(
            streaming ? 'data: $response\n\ndata: [DONE]\n\n' : response,
          );
          await request.response.close();
        });
        for (final id in ['retry', 'first']) {
          final pseudo = id == 'first' ? startPseudo : !startPseudo;
          await gw.client.putLlmProfile(
            sdk.LlmProfile(
              id: id,
              name: id,
              model: id,
              baseUrl: 'http://127.0.0.1:${server.port}',
              isDefault: id == 'first',
              streamMode: pseudo
                  ? sdk.StreamMode.pseudoStream
                  : sdk.StreamMode.streaming,
            ),
          );
        }
        await gw.client.putLifecycleHook(
          const sdk.LifecycleHook(
            name: '重试',
            enabled: true,
            event: sdk.HookEvent.afterLlmReply,
            transport: sdk.HookTransport.script,
            script: 'e=>e.attempt===0?{retry:true,profileId:"retry"}:{}',
          ),
        );
        final stage = await gw.createSession(
          inlineScenario: const Scenario(openings: ['开场']),
        );
        final deltas = <String>[];
        String? reveal;
        final result = await gw.nextTurn(
          stage.session.id,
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
                if (resetDraft) deltas.add('reset');
                if (delta != null) deltas.add(delta);
                if (thinkingDelta != null) deltas.add(thinkingDelta);
                reveal = pseudoStreamNodeId ?? reveal;
              },
        );
        expect(modes, [!startPseudo, startPseudo]);
        expect(
          deltas,
          startPseudo ? ['reset', '思考新稿', '新稿'] : ['思考旧稿', '旧稿', 'reset'],
        );
        expect(result.passages.last.content, '新稿');
        expect(reveal, startPseudo ? isNull : result.passages.last.id);
      });
    }

    test('Rust 持久化、非流式 JSON 请求及已提交节点事件', () async {
      final gw = await openGateway();
      expect((await gw.diagnosticsSnapshot()).schemaVersion, 9);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      late Map<String, dynamic> body;
      server.listen((request) async {
        body = jsonDecode(
          await utf8.decoder.bind(request).join(),
        ) as Map<String, dynamic>;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"choices":[{"message":{"role":"assistant","content":"完整回答"},"finish_reason":"stop"}]}',
        );
        await request.response.close();
      });
      final saved = await gw.saveProvider(
        ProviderVm(
          id: '',
          kind: ProviderKind.llm,
          name: 'Wave 10',
          presetKey: 'open_ai_compat',
          endpoint: 'http://127.0.0.1:${server.port}',
          modelId: 'demo',
          isDefault: true,
        ),
      );
      expect(saved.contextWindow, 128000);
      expect(saved.maxOutputTokens, isNull);
      await gw.saveProvider(
        saved.copyWith(reasoningEffort: LlmReasoningEffortVm.off),
      );
      expect(
        (await gw.listProviders())
            .singleWhere((p) => p.id == saved.id)
            .reasoningEffort,
        LlmReasoningEffortVm.off,
      );
      await gw.saveProvider(
        saved.copyWith(
          contextWindow: 200000,
          maxOutputTokens: 32768,
          reasoningEffort: LlmReasoningEffortVm.xhigh,
          streamMode: LlmStreamModeVm.pseudoStream,
        ),
      );
      final read = (await gw.listProviders()).singleWhere(
        (p) => p.id == saved.id,
      );
      expect(read.contextWindow, 200000);
      expect(read.maxOutputTokens, 32768);
      expect(read.reasoningEffort, LlmReasoningEffortVm.xhigh);
      expect(read.streamMode, LlmStreamModeVm.pseudoStream);
      final stage = await gw.createSession(
        inlineScenario: const Scenario(openings: ['开场']),
      );
      String? finished;
      final deltas = <String>[];
      final next = await gw.sendMessage(
        stage.session.id,
        '发问',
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
              finished = pseudoStreamNodeId ?? finished;
              if (delta != null) deltas.add(delta);
            },
      );
      expect(body['stream'], false);
      expect(body['reasoning_effort'], 'xhigh');
      expect(finished, next.passages.last.id);
      expect(deltas, isEmpty);
      expect(
        (await gw.loadSession(stage.session.id)).passages.last.content,
        '完整回答',
      );
    });
  }

  testWidgets('舞台仅揭示已提交的新楼，轻点、编辑、切换会话和减弱动效即时全显', (t) async {
    desktop(t);
    final gw = DemoVelariaGateway();
    final llm = (await gw.listProviders()).firstWhere(
      (p) => p.kind == ProviderKind.llm && p.isDefault,
    );
    await gw.saveProvider(
      llm.copyWith(streamMode: LlmStreamModeVm.pseudoStream),
    );
    await t.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
    await t.pumpAndSettle();
    final page = t.widget<StagePage>(find.byType(StagePage));
    final sc = page.stageController;
    expect(
      find.descendant(
        of: byKey('vela_stage_config_pill'),
        matching: find.text('模型'),
      ),
      findsOneWidget,
    );
    final sid = sc.activeStage!.session.id;
    final other = sc.sessions.firstWhere((s) => s.id != sid).id;
    PassageVm last() => sc.activeStage!.passages.last;
    Finder tile() => byKey('vela_stage_passage_${last().id}');
    String shown() => t.widget<StoryPassageTile>(tile()).content;
    Future<void> start() async {
      await sc.nextTurn();
      await t.pump();
      await t.pump(const Duration(milliseconds: 120));
      await t.pump();
      expect(sc.isGenerating, isFalse);
      expect(shown(), isNotEmpty);
      expect(shown().length, lessThan(last().content.length));
      expect(last().content, startsWith(shown()));
    }

    await start();
    final prefix = shown();
    await t.pump(const Duration(milliseconds: 160));
    expect(shown().length, greaterThan(prefix.length));
    expect((await gw.loadSession(sid)).passages.last.content, last().content);
    await t.tap(byKey('vela_stage_pseudo_reveal'));
    await t.pump();
    expect(shown(), last().content);
    await start();
    await sc.editPassage(last().id, '改后的正文');
    await t.pump();
    expect(shown(), '改后的正文');
    await start();
    await sc.openSession(other);
    await t.pumpAndSettle();
    expect(sc.pseudoStreamNodeId, isNull);
    await sc.openSession(sid);
    await t.pumpAndSettle();
    expect(shown(), last().content);
    await start();
    await t.pump(const Duration(milliseconds: 2200));
    expect(shown(), last().content);
    await page.shellController.updateAppearance(
      page.shellController.appearance.copyWith(reduceMotion: true),
    );
    await t.pumpAndSettle();
    await sc.nextTurn();
    await t.pump();
    await t.pump();
    expect(shown(), last().content);
    await page.settingsController.updatePolicy(
      const NarrativePolicyVm(enableAgentTools: true),
    );
    await t.pumpAndSettle();
    expect(find.text('模型与工具'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('长文揭示保留 emoji 字符簇，发送、重刷、切分支、系统减动效和销毁不残留动画', (t) async {
    desktop(t);
    final gw = _LongReplyGateway();
    final llm = (await gw.listProviders()).firstWhere(
      (p) => p.kind == ProviderKind.llm && p.isDefault,
    );
    await gw.saveProvider(
      llm.copyWith(streamMode: LlmStreamModeVm.pseudoStream),
    );
    await t.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
    await t.pumpAndSettle();
    final sc = t.widget<StagePage>(find.byType(StagePage)).stageController;
    final reveal = byKey('vela_stage_pseudo_reveal');
    Future<void> start() async {
      await sc.nextTurn();
      await t.pump();
      await t.pump(const Duration(milliseconds: 42));
      await t.pump();
      expect(reveal, findsOneWidget);
      final text = t
          .widget<StoryPassageTile>(
            find.descendant(
              of: reveal,
              matching: find.byType(StoryPassageTile),
            ),
          )
          .content;
      expect(text, isNotEmpty);
      expect(text.characters, everyElement(_LongReplyGateway.cluster));
      expect(text.characters.length, lessThan(240));
    }

    await start();
    await t.pump(const Duration(milliseconds: 2000));
    expect(reveal, findsNothing);
    await start();
    await sc.sendMessage('继续', skipReply: true);
    await t.pump();
    expect(reveal, findsNothing);
    await start();
    await sc.regenerateLast();
    await t.pump();
    await t.pump(const Duration(milliseconds: 80));
    expect(
      sc.activeStage!.passages.last.content,
      isNot(contains(_LongReplyGateway.cluster)),
    );
    await sc.branchFromPassage(sc.activeStage!.passages.last.id, '新分支');
    await t.pump();
    expect(reveal, findsNothing);
    await start();
    t.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      t.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    await t.pump();
    expect(reveal, findsNothing);
    t.binding.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await t.pump();
    await start();
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 4));
    expect(t.takeException(), isNull);
  });
}
