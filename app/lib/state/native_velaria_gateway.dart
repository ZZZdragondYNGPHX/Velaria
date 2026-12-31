import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:path/path.dart' as p;

import '../design/vela_controls.dart';
import '../widgets/engines/engines.dart';
import 'asset_image_cache.dart';
import 'models.dart';
import 'velaria_backend.dart';

/// 将 Dart UTF-16 码元偏移转换为 Rust Unicode 标量（`char`）偏移。
@visibleForTesting
int utf16OffsetToUnicodeScalar(String text, int utf16Offset) {
  if (utf16Offset <= 0 || text.isEmpty) return 0;
  final target = utf16Offset >= text.length ? text.length : utf16Offset;
  var utf16 = 0;
  var scalars = 0;
  for (final rune in text.runes) {
    final unitLen = rune > 0xFFFF ? 2 : 1;
    if (utf16 >= target || utf16 + unitLen > target) break;
    utf16 += unitLen;
    scalars += 1;
  }
  return scalars;
}

/// 将 Rust Unicode 标量（`char`）偏移转换为 Dart UTF-16 码元偏移。
@visibleForTesting
int unicodeScalarToUtf16Offset(String text, int scalarOffset) {
  if (scalarOffset <= 0 || text.isEmpty) return 0;
  var utf16 = 0;
  var scalars = 0;
  for (final rune in text.runes) {
    if (scalars >= scalarOffset) break;
    utf16 += rune > 0xFFFF ? 2 : 1;
    scalars += 1;
  }
  return utf16.clamp(0, text.length);
}

/// 真实原生 Rust SDK 网关实现（直连冻结的 `interactive_client` `NativeClient`）：
/// - 完整覆盖资源库 CRUD / 单层分组 / 安全模板解绑 / 媒体库与引用微标 / 安全 GC；
/// - 完整覆盖舞台 Commit DAG / 流式生成 (`follow`) / 静默史官异步演化事件 (`EventNodeEvolved`)；
/// - 完整覆盖动态世界、星图、召回透视、单图局部重绘真实 PNG 遮罩上传、句级音频合成；
/// - 凭据全部写入 `SetSecret` 系统凭据库，绝不将明文写入配置 JSON；
/// - 完整对接本地/WebDAV 普通与端到端加密全量备份恢复、开发者诊断日志环。
class NativeVelariaGateway implements VelariaGateway {
  NativeVelariaGateway._({
    required this.client,
    required this.assetCache,
    required this.databasePath,
    bool startBackgroundEventLoop = true,
  }) {
    if (startBackgroundEventLoop) {
      _startBackgroundEventLoop();
    }
  }

  sdk.AppSettings _settings = const sdk.AppSettings();
  @override
  List<QuickPhraseVm> get quickPhrases =>
      List.unmodifiable(_settings.quickPhrases);

  @override
  Future<void> saveQuickPhrases(List<QuickPhraseVm> phrases) => _updateSettings(
    {'quickPhrases': phrases.map((p) => p.toJson()).toList()},
  );

  @override
  Future<QuickActionResultVm> runPluginQuickAction(
    String pluginId,
    String actionId, {
    String? sessionId,
  }) => client.runPluginQuickAction(pluginId, actionId, sessionId: sessionId);

  File get _startupFile => File('$databasePath.starting');
  bool _recovery = false;

  /// 只在非安全启动时写标记。恢复会话稳定后，下一次启动再试原偏好。
  Future<bool> armStartupGuard() async {
    _recovery = false;
    final previous = await _startupFile.exists()
        ? await _startupFile.readAsString()
        : null;
    if (previous == 'retry') {
      await _startupFile.writeAsString('starting', flush: true);
      await _updateSettings({'safeMode': false});
    } else if (previous != null) {
      await _updateSettings({'safeMode': true});
      _recovery = true;
    } else if (!safeMode) {
      await _startupFile.writeAsString('starting', flush: true);
    }
    return _recovery;
  }

  Future<void> markStableFrame() async {
    if (_recovery) {
      await _startupFile.writeAsString('retry', flush: true);
    } else if (await _startupFile.exists()) {
      await _startupFile.delete();
    }
  }

  @override
  bool get safeMode => _settings.safeMode;
  @override
  Future<String> uploadAsset(Uint8List bytes, String mimeType) async =>
      (await client.uploadAsset(bytes, mimeType: mimeType)).id;
  // API 每页至多 200 项。同一作品的其他副本和已选音轨可能在较早的页中。
  Future<List<T>> _allPages<T>(Future<List<T>> Function(sdk.Page) fetch) async {
    const limit = 200;
    final items = <T>[];
    while (true) {
      final page = await fetch(sdk.Page(limit: limit, offset: items.length));
      items.addAll(page);
      if (page.length < limit) return items;
    }
  }

  @override
  Future<List<Scenario>> listScenarios() =>
      _allPages((page) => client.listScenarios(page: page));
  @override
  Future<Scenario> putScenario(Scenario value) => client.putScenario(value);
  @override
  Future<void> deleteScenarios(List<String> ids) async {
    await client.bulkDeleteResources(sdk.ResourceKind.scenario, ids);
  }

  @override
  Future<void> deleteScenario(String id) =>
      client.deleteResource(sdk.ResourceKind.scenario, id);
  @override
  Future<List<PlayerProfile>> listPlayerProfiles() =>
      client.listPlayerProfiles(page: const sdk.Page(limit: 500));
  @override
  Future<PlayerProfile> putPlayerProfile(PlayerProfile value) =>
      client.putPlayerProfile(value);
  @override
  Future<void> deletePlayerProfile(String id) =>
      client.deleteResource(sdk.ResourceKind.playerProfile, id);
  @override
  Future<List<ScenarioHealthIssue>> checkScenarioHealth(Scenario scenario) =>
      client.checkScenarioHealth(scenario);
  @override
  Future<AssistTextResult> assistText({
    required AssistTextMode mode,
    required String prompt,
    String? context,
    String? profileId,
  }) => client.assistText(
    mode: mode,
    prompt: prompt,
    context: context,
    profileId: profileId,
  );
  @override
  Future<ScenarioDraftResult> cocreateDraft(
    String idea, {
    String? profileId,
    String? stage,
    Scenario? currentScenario,
    List<String> lockedFields = const [],
  }) => client.cocreateDraft(
    idea,
    profileId: profileId,
    stage: stage,
    currentScenario: currentScenario,
    lockedFields: lockedFields,
  );
  @override
  Future<ScenarioPackagePreview> inspectScenarioPackage(String path) =>
      client.inspectScenarioPackage(path);
  @override
  Future<PackageExportResult> exportScenarioPackage({
    required String outputPath,
    String? scenarioId,
    Scenario? scenario,
  }) => client.exportScenarioPackage(
    outputPath: outputPath,
    scenarioId: scenarioId,
    scenario: scenario,
  );
  @override
  Future<Scenario> importScenarioPackage(
    String path, {
    ScenarioImportMode mode = ScenarioImportMode.copy,
    String? targetScenarioId,
  }) => client.importScenarioPackage(
    path,
    mode: mode,
    targetScenarioId: targetScenarioId,
  );
  @override
  Future<List<TrashItem>> listTrash() => client.listTrash();
  @override
  Future<void> restoreTrash(TrashKind kind, String id) =>
      client.restoreTrash(kind, id);
  @override
  Future<int> purgeTrash({TrashKind? kind, String? id}) =>
      client.purgeTrash(kind: kind, id: id);
  @override
  Future<DiagnosticsSnapshot> diagnosticsSnapshot() =>
      client.diagnosticsSnapshot();
  @override
  Future<List<ActiveTask>> listActiveTasks() => client.listActiveTasks();
  @override
  Future<bool> cancelTask(String taskId) => client.cancelTask(taskId);
  @override
  Future<RequestUrlResponse> requestUrl(
    String url, {
    String? method,
    Map<String, String> headers = const {},
    String? body,
    int? timeoutMs,
  }) async {
    if (safeMode) throw StateError(safeModeHint);
    return client.requestUrl(
      url,
      method: method,
      headers: headers,
      body: body,
      timeoutMs: timeoutMs,
    );
  }

  @override
  Future<StageStateVm> createSession({
    String? scenarioId,
    Scenario? inlineScenario,
    bool sandbox = false,
    String? protagonistCharacterId,
    int? openingIndex,
    String? playerProfileId,
    PlayerOverrideMode playerOverrideMode = PlayerOverrideMode.scenarioPreset,
    String? playerCustomName,
    String? playerCustomNote,
    String? playerCustomAppearance,
    String? title,
    String? styleId,
    sdk.EpistemicMode? epistemicMode,
    bool? enableAgentTools,
    bool? enableDirector,
    sdk.DirectorMode? directorMode,
    bool? directorPreview,
    List<sdk.DirectorNote>? directorNotes,
    bool? autoExtractMemory,
  }) async {
    final session = await client.createSession(
      scenarioId: scenarioId,
      inlineScenario: inlineScenario,
      sandbox: sandbox,
      protagonistCharacterId: protagonistCharacterId,
      openingIndex: openingIndex,
      playerProfileId: playerProfileId,
      playerOverrideMode: playerOverrideMode,
      playerCustomName: playerCustomName,
      playerCustomNote: playerCustomNote,
      playerCustomAppearance: playerCustomAppearance,
      title: title,
      styleId: styleId,
      epistemicMode: epistemicMode,
      enableAgentTools: enableAgentTools,
      enableDirector: enableDirector,
      directorMode: directorMode,
      directorPreview: directorPreview,
      directorNotes: directorNotes,
      autoExtractMemory: autoExtractMemory,
    );
    try {
      return await loadSession(session.id);
    } catch (_) {
      if (session.sandbox) {
        await client.deleteSession(
          session.id,
          preserveAssetIds: inlineScenario?.assetIds.toList() ?? const [],
        );
      }
      rethrow;
    }
  }

  @override
  Future<StageStateVm> updateSession(
    String sessionId, {
    StyleVm? styleOverride,
    String? title,
    String? styleId,
    String? playerProfileId,
    PlayerOverrideMode? playerOverrideMode,
    String? playerCustomName,
    String? playerCustomNote,
    String? playerCustomAppearance,
    sdk.EpistemicMode? epistemicMode,
    bool? autoExtractMemory,
    bool? enableAgentTools,
    bool? enableDirector,
    sdk.DirectorMode? directorMode,
    bool? directorPreview,
    List<sdk.DirectorNote>? directorNotes,
    bool? autoIllustrate,
  }) async {
    final session = await client.updateSession(
      sessionId,
      title: title,
      styleOverride: styleOverride?.toSdk(),
      styleId: styleId,
      playerProfileId: playerProfileId,
      playerOverrideMode: playerOverrideMode,
      playerCustomName: playerCustomName,
      playerCustomNote: playerCustomNote,
      playerCustomAppearance: playerCustomAppearance,
      epistemicMode: epistemicMode,
      autoExtractMemory: autoExtractMemory,
      enableAgentTools: enableAgentTools,
      enableDirector: enableDirector,
      directorMode: directorMode,
      directorPreview: directorPreview,
      directorNotes: directorNotes,
      autoIllustrate: autoIllustrate,
    );
    return loadSession(session.id);
  }

  final sdk.NativeClient client;
  final AssetImageCache assetCache;
  final String databasePath;

  final StreamController<GatewayBackgroundEvent> _bgController =
      StreamController<GatewayBackgroundEvent>.broadcast();
  final StreamController<({String? pluginId, String? sessionId})>
      _pluginKvController =
      StreamController<({String? pluginId, String? sessionId})>.broadcast();

  // 缓存原生物件以无损保留后端专有字段（如 createdAt / secretRef / CalendarConfig）
  final Map<String, sdk.Character> _rawCharacters = <String, sdk.Character>{};
  final Map<String, sdk.World> _rawWorlds = <String, sdk.World>{};
  final _styleIds = <String>{};
  final Map<String, sdk.Skill> _rawSkills = <String, sdk.Skill>{};
  final Map<String, sdk.LlmProfile> _rawLlms = <String, sdk.LlmProfile>{};
  final Map<String, sdk.ImageConnection> _rawImageConnections =
      <String, sdk.ImageConnection>{};
  final Map<String, sdk.ImagePromptPreset> _rawImagePrompts =
      <String, sdk.ImagePromptPreset>{};
  final Map<String, sdk.ImageProfile> _rawImages = <String, sdk.ImageProfile>{};
  final Map<String, sdk.TtsProfile> _rawTts = <String, sdk.TtsProfile>{};
  final Map<String, sdk.SttProfile> _rawStt = <String, sdk.SttProfile>{};
  final Map<String, sdk.SearchProfile> _rawSearches =
      <String, sdk.SearchProfile>{};
  final Map<String, sdk.McpServer> _rawMcps = <String, sdk.McpServer>{};
  final Map<String, sdk.ExtensionPack> _rawExtensions =
      <String, sdk.ExtensionPack>{};
  final Map<String, sdk.LifecycleHook> _rawHooks =
      <String, sdk.LifecycleHook>{};
  final Map<String, sdk.ImageStylePreset> _rawImageStyles =
      <String, sdk.ImageStylePreset>{};
  final Map<String, String> _uiBundleHtmlCache = <String, String>{};
  final Map<String, sdk.AssetInfo> _assetMetaCache = <String, sdk.AssetInfo>{};
  final Map<String, String> _sessionModelOverrides = <String, String>{};
  final Map<String, String?> _sessionProtagonistIds = <String, String?>{};
  final Map<String, Future<sdk.Generation>> _starting = {};
  Future<sdk.Generation> _register(
    String sid,
    Future<sdk.Generation> start,
  ) async {
    _starting[sid] = start;
    try {
      return await start;
    } finally {
      if (identical(_starting[sid], start)) _starting.remove(sid);
    }
  }

  final _running = <String, ({String id, Completer<void> done})>{};
  final Map<String, String> _mediaToAnnotation = <String, String>{};
  final Map<String, String> _mediaGroups = <String, String>{};

  sdk.WebDavProfile? _activeWebDav;
  NarrativePolicyVm? _localNarrativeDefaults;
  bool _disposed = false;
  Future<void>? _eventLoopTask;

  static Future<NativeVelariaGateway> open({
    required String databasePath,
    String? libraryPath,
    bool startBackgroundEventLoop = true,
    bool registerMemoryPressureObserver = true,
  }) async {
    final parent = Directory(p.dirname(databasePath));
    if (!parent.existsSync()) {
      parent.createSync(recursive: true);
    }
    final resolvedLib = libraryPath ?? resolveDefaultLibraryPath();
    final client = await sdk.NativeClient.open(
      databasePath: databasePath,
      libraryPath: resolvedLib,
    );
    final cache = AssetImageCache.forClient(
      client,
      registerMemoryPressureObserver: registerMemoryPressureObserver,
    );
    final gateway = NativeVelariaGateway._(
      client: client,
      assetCache: cache,
      databasePath: databasePath,
      startBackgroundEventLoop: startBackgroundEventLoop,
    );
    try {
      gateway._settings = await client.appSettings();
      return gateway;
    } catch (_) {
      await gateway.dispose();
      rethrow;
    }
  }

  /// 按优先级自动定位原生库：`VELARIA_NATIVE_LIBRARY` → 可执行文件同级 `lib/` → 默认库名。
  static String? resolveDefaultLibraryPath() {
    final envPath = Platform.environment['VELARIA_NATIVE_LIBRARY']?.trim();
    if (envPath != null && envPath.isNotEmpty) {
      return envPath;
    }
    final libName = Platform.isWindows
        ? 'native_adapter.dll'
        : (Platform.isMacOS
              ? 'libnative_adapter.dylib'
              : 'libnative_adapter.so');
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final candidates = <String>[
      p.join(exeDir, 'lib', libName),
      p.join(exeDir, libName),
    ];
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) {
        return candidate;
      }
    }
    return null;
  }

  @override
  Stream<GatewayBackgroundEvent> get backgroundEvents => _bgController.stream;

  @override
  Stream<({String? pluginId, String? sessionId})> get pluginKvChanges =>
      _pluginKvController.stream;

  void _startBackgroundEventLoop() {
    var poller = client.eventPoller();
    _eventLoopTask = () async {
      while (!_disposed && !client.isClosed) {
        try {
          final records = await poller.wait(
            timeout: const Duration(milliseconds: 500),
            limit: 64,
          );
          if (_disposed || client.isClosed) break;
          for (final record in records) {
            final ev = record.event;
            switch (ev) {
              case sdk.EventSynced():
                _bgController.add(const GatewayBackgroundEvent(kind: 'synced'));
              case sdk.EventLanSyncFinished(:final summary, :final error):
                _bgController.add(
                  GatewayBackgroundEvent(
                    kind: 'lan_sync_finished',
                    syncSummary: summary,
                    errorMessage: error == null ? null : formatApiError(error),
                    error: error,
                  ),
                );
              case sdk.EventActiveTasksChanged(:final tasks):
                _bgController.add(
                  GatewayBackgroundEvent(
                    kind: 'active_tasks_changed',
                    tasks: tasks,
                  ),
                );
              case sdk.EventNodeEvolving(:final sessionId, :final nodeId):
                _bgController.add(
                  GatewayBackgroundEvent(
                    kind: 'node_evolving',
                    sessionId: sessionId,
                    nodeId: nodeId,
                  ),
                );
              case sdk.EventNodeEvolved(
                :final sessionId,
                :final nodeId,
                :final meta,
              ):
                _bgController.add(
                  GatewayBackgroundEvent(
                    kind: 'node_evolved',
                    sessionId: sessionId,
                    nodeId: nodeId,
                    evolution: _mapNodeMeta(meta),
                  ),
                );
              case sdk.EventEvolutionFailed(
                :final sessionId,
                :final nodeId,
                :final error,
              ):
                _bgController.add(
                  GatewayBackgroundEvent(
                    kind: 'evolution_failed',
                    sessionId: sessionId,
                    nodeId: nodeId,
                    errorMessage: formatApiError(error),
                    error: error,
                  ),
                );
              case sdk.EventRestored():
                _settings = await client.appSettings();
                assetCache.evictAll();
                _uiBundleHtmlCache.clear();
                _assetMetaCache.clear();
                _sessionProtagonistIds.clear();
                if (!_pluginKvController.isClosed) {
                  _pluginKvController.add((pluginId: null, sessionId: null));
                }
                _bgController.add(
                  const GatewayBackgroundEvent(kind: 'restored'),
                );
              case sdk.EventPluginKvChanged(:final pluginId, :final sessionId):
                if (!_pluginKvController.isClosed) {
                  _pluginKvController.add(
                    (pluginId: pluginId, sessionId: sessionId),
                  );
                }
              case sdk.EventDirectorBackstageUpdated(:final sessionId):
                _bgController.add(
                  GatewayBackgroundEvent(
                    kind: 'director_backstage_updated',
                    sessionId: sessionId,
                  ),
                );
              case sdk.EventSessionDeleted(:final sessionId):
                _bgController.add(
                  GatewayBackgroundEvent(
                    kind: 'session_deleted',
                    sessionId: sessionId,
                  ),
                );
              case sdk.EventStarted() ||
                  sdk.EventResetDraft() ||
                  sdk.EventDelta() ||
                  sdk.EventThinkingDelta() ||
                  sdk.EventToolStatus() ||
                  sdk.EventFinished() ||
                  sdk.EventFailed():
                break;
            }
          }
        } catch (error) {
          if (_disposed || client.isClosed) break;
          if (error is sdk.ApiFailure && error.error.code == 'stream.expired') {
            try {
              final info = await client.status();
              if (_disposed || client.isClosed) break;
              poller = client.eventPoller(after: info.eventCursor);
              if (!_pluginKvController.isClosed) {
                _pluginKvController.add((pluginId: null, sessionId: null));
              }
              if (!_bgController.isClosed) {
                _bgController.add(
                  const GatewayBackgroundEvent(kind: 'stream_resync'),
                );
              }
              continue;
            } catch (_) {
              if (_disposed || client.isClosed) break;
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 400));
        }
      }
    }();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    assetCache.dispose();
    await client.close();
    try {
      await _eventLoopTask?.timeout(const Duration(seconds: 2));
    } catch (_) {}
    if (!_bgController.isClosed) {
      await _bgController.close();
    }
    if (!_pluginKvController.isClosed) {
      await _pluginKvController.close();
    }
  }

  Future<String?> _loadUiBundleHtml(String? assetId) async {
    if (assetId == null || assetId.trim().isEmpty) return null;
    final cached = _uiBundleHtmlCache[assetId];
    if (cached != null) return cached;
    try {
      final bytes = await assetCache.readRawBytes(assetId);
      final html = utf8.decode(bytes, allowMalformed: true);
      _uiBundleHtmlCache[assetId] = html;
      return html;
    } catch (_) {
      return null;
    }
  }

  static String _formatTimestampLabel(int ts) {
    if (ts <= 0) return '刚刚';
    final millis = ts > 100000000000 ? ts : ts * 1000;
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    if (diff.inDays < 7) return '${diff.inDays} 天前';
    return '${dt.month} 月 ${dt.day} 日';
  }

  Future<CharacterVm> _mapCharacter(sdk.Character c) async {
    _rawCharacters[c.id] = c;
    final avatarId = c.appearance.avatarAssetId;
    return CharacterVm.fromActor(c).copyWith(
      resolvedAvatar: avatarId == null
          ? null
          : assetCache.providerFor(
              avatarId,
              priority: AssetLoadPriority.low,
              cacheWidth: 240,
            ),
      updatedAtLabel: _formatTimestampLabel(c.updatedAt),
    );
  }

  Future<WorldVm> _mapWorld(sdk.World w) async {
    _rawWorlds[w.id] = w;
    return WorldVm(w, updatedAtLabel: _formatTimestampLabel(w.updatedAt));
  }

  StyleVm _mapStyle(sdk.NarrativeStyle s) {
    _styleIds.add(s.id);
    return StyleVm.fromSdk(s);
  }

  static FinishReasonKind? _mapFinishReason(sdk.FinishReason? reason) =>
      switch (reason) {
        sdk.FinishReason.stop => FinishReasonKind.stop,
        sdk.FinishReason.length => FinishReasonKind.length,
        sdk.FinishReason.contentFilter => FinishReasonKind.contentFilter,
        sdk.FinishReason.toolCalls => FinishReasonKind.toolCalls,
        sdk.FinishReason.cancelled => FinishReasonKind.cancelled,
        sdk.FinishReason.other => FinishReasonKind.other,
        null => null,
      };

  static LlmReasoningEffortVm? _fromSdkReasoningEffort(
    sdk.ReasoningEffort? effort,
  ) => switch (effort) {
    sdk.ReasoningEffort.none => LlmReasoningEffortVm.off,
    sdk.ReasoningEffort.low => LlmReasoningEffortVm.low,
    sdk.ReasoningEffort.medium => LlmReasoningEffortVm.medium,
    sdk.ReasoningEffort.high => LlmReasoningEffortVm.high,
    sdk.ReasoningEffort.xhigh => LlmReasoningEffortVm.xhigh,
    null => null,
  };

  static sdk.ReasoningEffort? _toSdkReasoningEffort(
    LlmReasoningEffortVm? effort,
  ) => switch (effort) {
    LlmReasoningEffortVm.off => sdk.ReasoningEffort.none,
    LlmReasoningEffortVm.low => sdk.ReasoningEffort.low,
    LlmReasoningEffortVm.medium => sdk.ReasoningEffort.medium,
    LlmReasoningEffortVm.high => sdk.ReasoningEffort.high,
    LlmReasoningEffortVm.xhigh => sdk.ReasoningEffort.xhigh,
    null => null,
  };

  SkillVm _mapSkill(sdk.Skill k) {
    _rawSkills[k.id] = k;
    return SkillVm(
      enabled: k.enabled,
      id: k.id,
      name: k.name,
      group: k.group ?? '',
      triggerHint: k.triggerHint,
      instructions: k.instructions,
    );
  }

  static String? normalizeChronicleStatus(String? raw) {
    final trimmed = raw?.trim().toLowerCase();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  static String? normalizeChronicleError(String? raw) {
    final trimmed = raw?.trim();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  static EvolutionSummaryVm? mapNodeMeta(sdk.NodeMeta meta) {
    final worldChanges = meta.facts + meta.trackers + meta.threads;
    final status = normalizeChronicleStatus(meta.chronicleStatus);
    final error = normalizeChronicleError(meta.chronicleError);
    if (worldChanges == 0 &&
        meta.tools.isEmpty &&
        meta.dice.isEmpty &&
        status == null &&
        error == null) {
      return null;
    }
    final highlights = <String>[
      if (meta.facts > 0) '归档 ${meta.facts} 条世界事实变化',
      if (meta.trackers > 0) '更新 ${meta.trackers} 项玩法轨道',
      if (meta.threads > 0) '推进 ${meta.threads} 条线索状态',
    ];
    return EvolutionSummaryVm(
      worldChangesCount: worldChanges,
      toolCallCount: meta.tools.length,
      diceRolls: meta.dice
          .map(
            (d) => DiceRollRecord(
              expression: d.expression,
              total: d.total,
              rolls: d.rolls,
              label: d.mode.isEmpty ? null : d.mode,
            ),
          )
          .toList(growable: false),
      changeHighlights: highlights,
      toolTraces: meta.tools
          .map((t) => t.summary.isEmpty ? t.name : '${t.name} → ${t.summary}')
          .toList(growable: false),
      chronicleStatus: status,
      chronicleError: error,
    );
  }

  static EvolutionSummaryVm? _mapNodeMeta(sdk.NodeMeta meta) =>
      mapNodeMeta(meta);

  static String? _extractPromptField(Object? prompt, String key) {
    if (prompt is Map) {
      final val = prompt[key];
      if (val is String && val.trim().isNotEmpty) return val.trim();
    } else if (prompt is String && key == 'positive') {
      return prompt.trim().isEmpty ? null : prompt.trim();
    }
    return null;
  }

  static int? _extractPromptInt(Object? prompt, String key) {
    if (prompt is! Map) return null;
    int? parse(Object? raw) {
      if (raw is int && raw > 0) return raw;
      if (raw is num && raw > 0) return raw.round();
      if (raw is String) {
        final parsed = int.tryParse(raw.trim());
        if (parsed != null && parsed > 0) return parsed;
      }
      return null;
    }

    final direct = parse(prompt[key]);
    if (direct != null) return direct;
    final params = prompt['params'];
    if (params is Map) {
      final nested = parse(params[key]);
      if (nested != null) return nested;
    }
    return null;
  }

  (int, int) _resolveImageDimensions(
    sdk.Media media, {
    String? draftProfileId,
    required List<sdk.ImageProfile> imageProfiles,
  }) {
    final promptW = _extractPromptInt(media.prompt, 'width');
    final promptH = _extractPromptInt(media.prompt, 'height');
    if (promptW != null && promptH != null) {
      return (promptW, promptH);
    }

    final intrinsic = assetCache.intrinsicSizeOf(media.assetId);
    if (intrinsic != null && intrinsic.width > 0 && intrinsic.height > 0) {
      return (intrinsic.width.round(), intrinsic.height.round());
    }

    sdk.ImageProfile? matched;
    if (draftProfileId != null && draftProfileId.isNotEmpty) {
      matched = imageProfiles.where((p) => p.id == draftProfileId).firstOrNull;
    }
    if (matched == null && media.providerName.isNotEmpty) {
      matched = imageProfiles
          .where(
            (p) => p.id == media.providerName || p.name == media.providerName,
          )
          .firstOrNull;
    }
    matched ??= imageProfiles.where((p) => p.isDefault).firstOrNull;
    if (matched != null && matched.width > 0 && matched.height > 0) {
      return (matched.width, matched.height);
    }
    return (1280, 800);
  }

  @override
  Future<List<SessionSummaryVm>> listSessions() async {
    final sessions = await client.listSessions(
      page: const sdk.Page(limit: 200),
    );
    final summaries = <SessionSummaryVm>[];
    for (final s in sessions) {
      _sessionProtagonistIds[s.id] = s.protagonistCharacterId;
      final char = s.scenarioSnapshot.cast
          .where((c) => c.id == s.protagonistCharacterId)
          .firstOrNull;
      final world = s.scenarioSnapshot.world;
      List<sdk.StoryNode> nodes = const <sdk.StoryNode>[];
      sdk.WorldState? state;
      List<sdk.StoryRef> refs = const <sdk.StoryRef>[];
      try {
        final detail = await Future.wait<Object>(<Future<Object>>[
          _allPages((page) => client.story(s.id, page: page)),
          client.stageState(s.id),
          client.refs(s.id, page: const sdk.Page(limit: 100)),
        ]);
        nodes = detail[0] as List<sdk.StoryNode>;
        state = detail[1] as sdk.WorldState;
        refs = detail[2] as List<sdk.StoryRef>;
      } catch (_) {}

      final activeRef = refs
          .where((r) => r.id == s.activeBranchRefId)
          .firstOrNull;
      final avatarId = char?.appearance.avatarAssetId;
      final clockLabel = (state != null && state.time.trim().isNotEmpty)
          ? state.time.trim()
          : (state != null
                ? WorldVm.formatCalendar(state.clock.calendar)
                : '第 1 日');
      final lastExcerpt = nodes.isEmpty ? '' : nodes.last.content;

      summaries.add(
        SessionSummaryVm(
          id: s.id,
          title: s.title.isNotEmpty ? s.title : (char?.name ?? '未命名剧目'),
          characterId: s.protagonistCharacterId ?? '',
          characterName: char?.name ?? '剧目主角',
          characterSubtitle: char?.aliases.firstOrNull ?? '',
          worldId: world?.id,
          snapshot: s,
          worldName: world?.name ?? '自由舞台',
          clockLabel: clockLabel,
          lastExcerpt: lastExcerpt,
          floorCount: nodes.length,
          updatedAtLabel: _formatTimestampLabel(s.updatedAt),
          activeBranchName: activeRef?.name ?? 'main',
          avatarAssetId: avatarId,
          resolvedAvatar: avatarId == null
              ? null
              : assetCache.providerFor(
                  avatarId,
                  priority: AssetLoadPriority.low,
                  cacheWidth: 200,
                ),
          hasTrackers:
              (state?.trackers.isNotEmpty ?? false) ||
              s.scenarioSnapshot.trackers.isNotEmpty,
          hasMicroFrontend:
              (state?.uiBundleAssetId?.isNotEmpty ?? false) ||
              (s.scenarioSnapshot.uiBundleAssetId?.isNotEmpty ?? false),
        ),
      );
    }
    return summaries;
  }

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    final annotationsByNode = <String, List<sdk.Annotation>>{};
    final base = await Future.wait<Object>(<Future<Object>>[
      client.session(sessionId),
      _allPages<sdk.StoryNode>((page) async {
        final nodes = await client.story(sessionId, page: page);
        if (nodes.isNotEmpty) {
          // 无媒体的草稿和音频脚本也要保留，按本页节点一次取回。
          final annotations = await client.listAnnotationsForNodes([
            for (final node in nodes) node.id,
          ]);
          for (final ann in annotations) {
            (annotationsByNode[ann.nodeId] ??= []).add(ann);
          }
        }
        return nodes;
      }),
      client.stageState(sessionId),
      client.refs(sessionId, page: const sdk.Page(limit: 200)),
      _allPages(
        (page) => client.listMediaLibrary(sessionId: sessionId, page: page),
      ),
      _allPages((page) => client.listLlmProfiles(page: page)),
      client.listImageProfiles(page: const sdk.Page(limit: 200)),
    ]);

    final session = base[0] as sdk.Session;
    _sessionProtagonistIds[session.id] = session.protagonistCharacterId;
    final nodes = base[1] as List<sdk.StoryNode>;
    final worldState = base[2] as sdk.WorldState;
    final refs = base[3] as List<sdk.StoryRef>;
    final sessionMedia = base[4] as List<sdk.Media>;
    final characters = session.scenarioSnapshot.cast;
    final llmProfiles = base[5] as List<sdk.LlmProfile>;
    final imageProfiles = base[6] as List<sdk.ImageProfile>;
    for (final ip in imageProfiles) {
      _rawImages[ip.id] = ip;
    }

    final charMap = <String, sdk.Character>{
      for (final c in characters) c.id: c,
    };
    final protagonist = session.protagonistCharacterId == null
        ? null
        : charMap[session.protagonistCharacterId];
    final world = session.scenarioSnapshot.world;
    final strict = session.epistemicMode == sdk.EpistemicMode.strict;

    // 按 annotationId 分组媒体记录
    final mediaByAnnotation = <String, List<sdk.Media>>{};
    for (final m in sessionMedia) {
      if (m.annotationId.isNotEmpty) {
        _mediaToAnnotation[m.id] = m.annotationId;
        mediaByAnnotation
            .putIfAbsent(m.annotationId, () => <sdk.Media>[])
            .add(m);
      }
    }

    // 实体名称映射，用于还原角色头像与事实主语
    final entityNameById = <String, String>{
      for (final e in worldState.entities) e.id: e.name,
    };
    final entityCharId = <String, String>{
      for (final e in worldState.entities)
        if (e.characterId != null) e.id: e.characterId!,
    };

    // 拉取每段落标注并拼装 PassageVm
    final passages = <PassageVm>[];
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      final annotations =
          annotationsByNode[node.id] ?? const <sdk.Annotation>[];

      final savedAnchors = <StoryAnnotationAnchor>[];
      final illustrations = <IllustrationVm>[];
      final audioSegments = <AudioLineVm>[];

      for (final ann in annotations) {
        if (ann.status == 'detached') continue;
        final cands = mediaByAnnotation[ann.id] ?? const <sdk.Media>[];
        if (ann.kind == 'audio' || ann.line != null) {
          final audioMedia = _audioTrack(cands);
          final spoken = ann.line?.spokenText.isNotEmpty == true
              ? ann.line!.spokenText
              : ann.quote;
          audioSegments.add(
            AudioLineVm(
              id: audioMedia?.id ?? ann.id,
              startChar: ann.startChar,
              endChar: ann.endChar,
              passageId: node.id,
              annotationId: ann.id,
              assetId: audioMedia?.assetId,
              mimeType: audioMedia?.mimeType.isNotEmpty == true
                  ? audioMedia!.mimeType
                  : 'audio/mpeg',
              speakerName: ann.line?.speaker.isNotEmpty == true
                  ? ann.line!.speaker
                  : (node.speakerName.isNotEmpty ? node.speakerName : '旁白'),
              voiceName: audioMedia?.providerName.isNotEmpty == true
                  ? audioMedia!.providerName
                  : (protagonist?.voice.voiceId ?? '默认声线'),
              duration: Duration(
                seconds:
                    ((spoken.isNotEmpty ? spoken.length : node.content.length) /
                            5)
                        .ceil()
                        .clamp(3, 25),
              ),
              isReady: audioMedia != null,
              spokenText: spoken,
              expressiveText: ann.line?.expressiveText,
              expressiveDialect: _fromSdkDialect(ann.line?.expressiveDialect),
              emotion: ann.line?.emotion ?? '',
              direction: ann.line?.direction ?? '',
            ),
          );
        } else {
          final safeStart = unicodeScalarToUtf16Offset(
            node.content,
            ann.startChar,
          );
          final safeEnd = unicodeScalarToUtf16Offset(
            node.content,
            ann.endChar,
          ).clamp(safeStart, node.content.length);
          if (safeEnd > safeStart) {
            savedAnchors.add(
              StoryAnnotationAnchor(
                id: ann.id,
                start: safeStart,
                end: safeEnd,
                isSaved: true,
                preview: ann.quote.isNotEmpty
                    ? ann.quote
                    : node.content.substring(safeStart, safeEnd),
              ),
            );
          }

          final imageCands = cands
              .where((m) => m.kind == sdk.MediaKind.image)
              .toList(growable: false);
          if (imageCands.isNotEmpty || ann.status == 'rendering') {
            var selectedIdx = imageCands.indexWhere((m) => m.isSelected);
            if (selectedIdx < 0) selectedIdx = 0;
            final mappedCandidates = imageCands
                .map((m) {
                  final (candW, candH) = _resolveImageDimensions(
                    m,
                    draftProfileId: ann.draft?.imageProfileId,
                    imageProfiles: imageProfiles,
                  );
                  return IllustrationCandidateVm(
                    id: m.id,
                    assetId: m.assetId,
                    resolvedImage: assetCache.providerFor(
                      m.assetId,
                      priority: AssetLoadPriority.high,
                    ),
                    quote: m.quote.isNotEmpty ? m.quote : ann.quote,
                    positivePrompt:
                        _extractPromptField(m.prompt, 'positive') ??
                        ann.draft?.positive,
                    negativePrompt:
                        _extractPromptField(m.prompt, 'negative') ??
                        ann.draft?.negative,
                    modelName: m.providerName.isEmpty ? null : m.providerName,
                    seed: m.seed,
                    width: candW,
                    height: candH,
                    isStarred: m.isFavorite,
                    isNsfw: m.nsfwHint,
                    lineageOperation: m.parentMediaId == null
                        ? 'generate'
                        : 'img2img',
                    parentMediaId: m.parentMediaId,
                  );
                })
                .toList(growable: false);
            final activeCand = mappedCandidates.isNotEmpty
                ? mappedCandidates[selectedIdx.clamp(
                    0,
                    mappedCandidates.length - 1,
                  )]
                : null;
            final aspectRatio =
                (activeCand != null &&
                    activeCand.width > 0 &&
                    activeCand.height > 0)
                ? activeCand.width / activeCand.height
                : 16 / 10;
            illustrations.add(
              IllustrationVm(
                id: ann.id,
                passageId: node.id,
                anchorId: ann.id,
                quote: ann.quote.isNotEmpty ? ann.quote : null,
                isGenerating: imageCands.isEmpty && ann.status == 'rendering',
                activeIndex: selectedIdx,
                aspectRatio: aspectRatio,
                candidates: mappedCandidates,
              ),
            );
          }
        }
      }

      final kind = switch (node.role) {
        sdk.StoryRole.user => StoryPassageKind.player,
        sdk.StoryRole.character => StoryPassageKind.dialogue,
        sdk.StoryRole.narrator => StoryPassageKind.narration,
      };

      final speakerCharId = node.speakerEntityId != null
          ? entityCharId[node.speakerEntityId!]
          : (kind == StoryPassageKind.dialogue
                ? session.protagonistCharacterId
                : null);
      final speakerChar = speakerCharId == null ? null : charMap[speakerCharId];
      final avatarId = speakerChar?.appearance.avatarAssetId;

      final primaryAudio = audioSegments.isNotEmpty
          ? audioSegments.first
          : AudioLineVm(
              id: 'aud_${node.id}',
              passageId: node.id,
              speakerName: node.speakerName.isNotEmpty
                  ? node.speakerName
                  : (kind == StoryPassageKind.player ? '我' : '旁白'),
              voiceName: protagonist?.voice.voiceId ?? '默认声线',
              duration: Duration(
                seconds: (node.content.length / 5).ceil().clamp(3, 25),
              ),
              isReady: false,
              text: node.content,
            );

      final nodeModelName =
          (node.modelName != null && node.modelName!.trim().isNotEmpty)
          ? node.modelName!.trim()
          : null;

      passages.add(
        PassageVm(
          id: node.id,
          floor: node.depth > 0 ? node.depth : i + 1,
          kind: kind,
          content: node.content,
          modelName: nodeModelName,
          isOpening: node.isOpening,
          thinking: (node.thinking != null && node.thinking!.trim().isNotEmpty)
              ? node.thinking
              : null,
          speakerName: node.speakerName.isNotEmpty
              ? node.speakerName
              : (kind == StoryPassageKind.player ? '我' : null),
          speakerSubtitle: speakerChar?.aliases.firstOrNull,
          speakerAvatarAssetId: avatarId,
          resolvedSpeakerAvatar: avatarId == null
              ? null
              : assetCache.providerFor(
                  avatarId,
                  priority: AssetLoadPriority.high,
                  cacheWidth: 160,
                ),
          savedAnchors: savedAnchors,
          illustrations: illustrations,
          audioLine: primaryAudio,
          audioSegments: audioSegments,
          cards: node.meta.cards,
          evolution: _mapNodeMeta(node.meta),
          directorBrief: node.meta.director,
          chronicleStatus: normalizeChronicleStatus(node.meta.chronicleStatus),
          finishReason: _mapFinishReason(node.meta.finishReason),
          actionSuggestions: node.meta.suggestions
              .asMap()
              .entries
              .map(
                (e) => ActionSuggestionItem(
                  id: 'sug_${node.id}_${e.key}',
                  label: e.value.length > 18
                      ? '${e.value.substring(0, 18)}…'
                      : e.value,
                  promptText: e.value,
                ),
              )
              .toList(growable: false),
        ),
      );
    }

    // 拆分数值/文本轨道与列表物品栏
    final trackers = <TrackerValueVm>[];
    final inventory = <InventoryEntryVm>[];
    for (final ts in worldState.trackers) {
      final def = ts.definition;
      if (def.kind == sdk.TrackerKind.list && ts.value is List) {
        final listVal = ts.value as List;
        for (var idx = 0; idx < listVal.length; idx++) {
          final name = listVal[idx].toString().trim();
          if (name.isEmpty) continue;
          inventory.add(
            InventoryEntryVm(
              id: 'inv_${def.key}_$idx',
              name: name,
              category: def.label.isNotEmpty ? def.label : '随身物品',
            ),
          );
        }
        continue;
      }
      final isNumeric =
          def.kind == sdk.TrackerKind.bar ||
          def.kind == sdk.TrackerKind.counter;
      final numVal = ts.value is num
          ? (ts.value as num).toDouble()
          : (double.tryParse('${ts.value ?? ''}') ?? 0.0);
      trackers.add(
        TrackerValueVm(
          defId: def.key,
          label: def.label.isNotEmpty ? def.label : def.key,
          kind: isNumeric ? TrackerKind.numeric : TrackerKind.text,
          numericValue: numVal,
          min: (def.min ?? 0).toDouble(),
          max: def.max != null
              ? def.max!.toDouble()
              : (def.kind == sdk.TrackerKind.counter
                    ? (def.min ?? 0).toDouble()
                    : 100.0),
          textValue: isNumeric ? '' : '${ts.value ?? ''}',
          unit: def.unit.isEmpty ? null : def.unit,
          tone: def.kind == sdk.TrackerKind.bar
              ? VelaBadgeTone.gold
              : (def.kind == sdk.TrackerKind.counter
                    ? VelaBadgeTone.loop
                    : VelaBadgeTone.entity),
        ),
      );
    }

    // 实体 / 事实 / 线索映射
    final knownClaimIds = <String>{
      for (final k in worldState.knowledge)
        if (k.attitude != sdk.Attitude.unknown) k.claimId,
    };
    final entities = worldState.entities
        .map(
          (e) => EntityVm(
            id: e.id,
            name: e.name,
            kind: e.kind.isNotEmpty ? e.kind : '实体',
            summary: e.description,
            presentInScene: e.visibility == sdk.Visibility.public,
            characterId: e.characterId,
          ),
        )
        .toList(growable: false);

    final claims = worldState.claims
        .map(
          (c) => ClaimVm(
            id: c.id,
            subject: entityNameById[c.subjectEntityId] ?? c.subjectEntityId,
            predicate: c.predicate,
            value: c.value,
            floor: c.depth > 0 ? c.depth : 1,
            confirmed: c.confirmed,
            visibleToActor:
                c.visibility == sdk.Visibility.public ||
                knownClaimIds.contains(c.id),
          ),
        )
        .toList(growable: false);

    final threads = worldState.threads
        .map(
          (t) => ThreadVm(
            id: t.id,
            title: t.title,
            kind: t.kind.isEmpty ? '伏笔' : t.kind,
            status: switch (t.status) {
              sdk.ThreadStatus.open => '进行中',
              sdk.ThreadStatus.resolved => '已推进',
              sdk.ThreadStatus.dormant => '静默',
              sdk.ThreadStatus.abandoned => '已搁置',
            },
            summary: t.summary,
            dueClockLabel: t.deadline,
            evidenceClaimIds: t.evidenceClaimIds,
            clockKind: t.clockKind,
            pressure: t.pressure,
            pressureMax: t.pressureMax,
            triggerCondition: t.triggerCondition,
          ),
        )
        .toList(growable: false);

    final clockLabel = worldState.time.trim().isNotEmpty
        ? worldState.time.trim()
        : WorldVm.formatCalendar(worldState.clock.calendar);

    final starMap = StarMapProjectionVm(
      nodes: const <StarMapNode>[],
      edges: const <StarMapEdge>[],
      minFloor: 1,
      maxFloor: 1,
      clockLabel: clockLabel,
    );
    const recallXRay = RecallXRayVm(
      recallId: '',
      tokenBudget: 1200,
      tokenUsed: 0,
      seedNodeIds: <String>{},
      activeNodeIds: <String>{},
      activeEdgeIds: <String>{},
      candidates: <RecallCandidateVm>[],
    );

    final activeRef = refs
        .where((r) => r.id == session.activeBranchRefId)
        .firstOrNull;
    final branches = refs
        .map(
          (r) => BranchRefVm(
            id: r.id,
            name: r.name,
            isBookmark: r.kind == sdk.RefKind.bookmark,
            headFloor: r.id == session.activeBranchRefId
                ? (passages.isEmpty ? 1 : passages.last.floor)
                : (worldState.depth > 0 ? worldState.depth : 1),
            clockLabel: clockLabel,
            updatedAtLabel: _formatTimestampLabel(r.updatedAt),
            excerpt: r.note.isNotEmpty
                ? r.note
                : (r.id == session.activeBranchRefId && passages.isNotEmpty
                      ? passages.last.content
                      : '世界线节点'),
            isActive: r.id == session.activeBranchRefId,
          ),
        )
        .toList(growable: false);

    final uiBundleAssetId =
        worldState.uiBundleAssetId ?? session.scenarioSnapshot.uiBundleAssetId;
    final uiHtml = await _loadUiBundleHtml(uiBundleAssetId);
    final latestSuggestions = nodes.isEmpty
        ? const <String>[]
        : List<String>.unmodifiable(nodes.last.meta.suggestions);
    final headCommitId = worldState.headCommitId.isNotEmpty
        ? worldState.headCommitId
        : (activeRef?.headCommitId.isNotEmpty == true
              ? activeRef!.headCommitId
              : (passages.isEmpty ? '' : passages.last.id));
    final microState = buildMicroFrontendState(
      sessionId: session.id,
      workId: session.scenarioSnapshot.workId,
      headCommitId: headCommitId,
      kvRevision: 0,
      clockLabel: clockLabel,
      floorCount: passages.length,
      assets: session.scenarioSnapshot.namedUiAssets,
      dataAssets: session.scenarioSnapshot.namedDataAssets,
      suggestions: latestSuggestions,
      trackers: trackers,
      rawTrackers: worldState.trackers,
      entities: entities,
      rawClaims: worldState.claims,
      rawThreads: worldState.threads,
      entityNameById: entityNameById,
      knownClaimIds: knownClaimIds,
      strict: strict,
    );

    final overrideModelId = _sessionModelOverrides[sessionId];
    final validOverrideModelId =
        overrideModelId != null &&
            llmProfiles.any((p) => p.id == overrideModelId)
        ? overrideModelId
        : null;
    if (overrideModelId != null && validOverrideModelId == null) {
      _sessionModelOverrides.remove(sessionId);
    }
    final defaultChatModelId =
        validOverrideModelId ??
        llmProfiles.where((p) => p.isDefault).firstOrNull?.id ??
        llmProfiles.firstOrNull?.id ??
        '';

    final avatarId = protagonist?.appearance.avatarAssetId;
    return StageStateVm(
      session: SessionSummaryVm(
        id: session.id,
        title: session.title.isNotEmpty
            ? session.title
            : (protagonist?.name ?? '未命名剧目'),
        characterId: session.protagonistCharacterId ?? '',
        characterName: protagonist?.name ?? '剧目主角',
        characterSubtitle: protagonist?.aliases.firstOrNull ?? '',
        worldId: world?.id,
        snapshot: session,
        worldName: world?.name ?? '自由舞台',
        clockLabel: clockLabel,
        lastExcerpt: passages.isEmpty ? '' : passages.last.content,
        floorCount: passages.length,
        updatedAtLabel: _formatTimestampLabel(session.updatedAt),
        activeBranchName: activeRef?.name ?? 'main',
        avatarAssetId: avatarId,
        resolvedAvatar: avatarId == null
            ? null
            : assetCache.providerFor(
                avatarId,
                priority: AssetLoadPriority.high,
                cacheWidth: 200,
              ),
        hasTrackers: trackers.isNotEmpty,
        hasMicroFrontend: uiHtml != null && uiHtml.trim().isNotEmpty,
      ),
      activeModelId: defaultChatModelId,
      hasModelOverride: validOverrideModelId != null,
      epistemicStrict: strict,
      autoExtractMemory: session.autoExtractMemory,
      enableAgentTools: session.enableAgentTools,
      enableDirector: session.enableDirector,
      directorMode: session.directorMode,
      directorPreview: session.directorPreview,
      directorNotes: List<sdk.DirectorNote>.unmodifiable(session.directorNotes),
      avoidanceAnchors: List<sdk.AvoidanceAnchor>.unmodifiable(
        session.avoidanceAnchors,
      ),
      passages: passages,
      trackers: trackers,
      inventory: inventory,
      entities: entities,
      claims: claims,
      threads: threads,
      starMap: starMap,
      recallXRay: recallXRay,
      branches: branches,
      microFrontendHtml: uiHtml,
      microFrontendTitle: uiHtml == null
          ? null
          : '${protagonist?.name ?? session.title} · 互动卡片',
      microFrontendState: microState,
      headCommitId: headCommitId,
    );
  }

  /// 与后端 `crates/storage/src/projection.rs` 中 `actor_view` 严格对齐的视角映射：
  /// - `strict == false` → `Perspective.director`
  /// - `strict == true` 且存在非空 `protagonistCharacterId` → `Perspective.actor`
  /// - `strict == true` 且无主角 → `Perspective.player`
  static sdk.Perspective resolvePerspective({
    required bool strict,
    required String? protagonistCharacterId,
  }) {
    if (!strict) return sdk.Perspective.director;
    final hasProtagonist =
        protagonistCharacterId != null &&
        protagonistCharacterId.trim().isNotEmpty;
    return hasProtagonist ? sdk.Perspective.actor : sdk.Perspective.player;
  }

  Future<sdk.Perspective> _perspectiveForSession(
    String sessionId, {
    required bool strict,
  }) async {
    if (!strict) return sdk.Perspective.director;
    String? protagonistId;
    if (_sessionProtagonistIds.containsKey(sessionId)) {
      protagonistId = _sessionProtagonistIds[sessionId];
    } else {
      final session = await client.session(sessionId);
      protagonistId = session.protagonistCharacterId;
      _sessionProtagonistIds[sessionId] = protagonistId;
    }
    return resolvePerspective(
      strict: strict,
      protagonistCharacterId: protagonistId,
    );
  }

  static String _localizedThreadStatus(sdk.ThreadStatus status) =>
      switch (status) {
        sdk.ThreadStatus.open => '进行中',
        sdk.ThreadStatus.resolved => '已推进',
        sdk.ThreadStatus.dormant => '静默',
        sdk.ThreadStatus.abandoned => '已搁置',
      };

  static double _salienceToImportance(
    num? salience, {
    double fallback = 1.0,
    double min = 0.75,
    double max = 1.75,
  }) {
    if (salience == null) return fallback;
    final v = salience.toDouble();
    if (!v.isFinite) return fallback;
    final clamped = v.clamp(0.0, 1.0);
    return min + (max - min) * clamped;
  }

  static String? _normalizeZone(String? zone) {
    final trimmed = zone?.trim().toLowerCase();
    return switch (trimmed) {
      'active' || 'bridge' || 'far' => trimmed,
      _ => null,
    };
  }

  static String? _normalizeKnowledgeStatus(String? raw) {
    final trimmed = raw?.trim().toLowerCase();
    return switch (trimmed) {
      'known' ||
      'believed' ||
      'misbelieved' ||
      'unaware' ||
      'conflicted' ||
      'unknown' => trimmed,
      _ => null,
    };
  }

  static String? _normalizeRiftSummary(String? raw, {required bool strict}) {
    if (strict) return null;
    final trimmed = raw?.trim();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  static bool _isTrueCognitiveRift({
    required bool strict,
    String? knowledgeStatus,
    String? riftSummary,
  }) {
    if (strict) return false;
    return riftSummary != null ||
        knowledgeStatus == 'misbelieved' ||
        knowledgeStatus == 'conflicted';
  }

  /// 严格模式下强制剥离角色透镜（双保险守住防剧透底线）。
  @visibleForTesting
  static String? resolveViewerEntityId({
    required bool strict,
    String? viewerEntityId,
  }) {
    if (strict) return null;
    final trimmed = viewerEntityId?.trim();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  static String? _localizedEdgeRelation(String relation, String kind) {
    final raw = relation.trim().isNotEmpty ? relation.trim() : kind.trim();
    if (raw.isEmpty) return null;
    return switch (raw.toLowerCase()) {
      'causes' => '导致',
      'enables' => '促成',
      'fulfills' => '兑现',
      'contradicts' => '矛盾',
      'follows' => '承接',
      'misbelieves' => '错信',
      'unaware_of' => '不知情',
      'conceals' => '隐瞒',
      'knows' => '知悉',
      'involved' => '牵涉',
      'evidence' => '印证',
      'target' => '对象',
      'actor' => '主体',
      'witness' => '目击',
      'victim' => '受影响',
      'beneficiary' => '受益',
      'location' => '地点',
      _ => raw,
    };
  }

  static StarMapNode _buildEntityNode(
    sdk.Entity e, {
    required bool strict,
    sdk.StarPoint? point,
  }) {
    final kindLabel = localizedEntityKind(e.kind);
    final desc = e.description.trim();
    final pointLabel = point?.label;
    final label = (pointLabel != null && pointLabel.isNotEmpty)
        ? pointLabel
        : (e.name.isNotEmpty ? e.name : e.id);
    final firstDepth = (point != null && point.firstDepth > 0)
        ? point.firstDepth
        : (e.depth > 0 ? e.depth : null);
    final aliases = e.aliases
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .toList(growable: false);
    final salience = point?.salience;
    final knowledgeStatus = _normalizeKnowledgeStatus(point?.knowledgeStatus);
    return StarMapNode(
      id: e.id,
      label: label,
      kind: StarMapNodeKind.entity,
      semanticKind: 'entity',
      kindLabel: kindLabel,
      floor: firstDepth ?? 1,
      exactFloor: firstDepth,
      detailSummary: desc.isNotEmpty ? desc : null,
      aliases: aliases,
      zone: _normalizeZone(point?.zone),
      knowledgeStatus: knowledgeStatus,
      isSecret: e.visibility == sdk.Visibility.secret,
      isPersonLike: isPersonLikeEntityKind(e.kind, characterId: e.characterId),
      isKnownToActor: strict || e.visibility == sdk.Visibility.public,
      importance: _salienceToImportance(
        salience,
        fallback: 1.3,
        min: 1.05,
        max: 1.75,
      ),
    );
  }

  static StarMapNode _buildClaimNode(
    sdk.Claim c, {
    required bool strict,
    required Map<String, sdk.Entity> entityById,
    required Set<String> knownClaims,
    sdk.StarPoint? point,
  }) {
    final isSecret = c.visibility == sdk.Visibility.secret;
    final rawPointKind = point?.kind.trim().toLowerCase() ?? '';
    final semanticKind =
        (rawPointKind == 'event' ||
            rawPointKind == 'state' ||
            rawPointKind == 'fact')
        ? rawPointKind
        : c.kind.value;
    final subjectName =
        entityById[c.subjectEntityId]?.name.trim().isNotEmpty == true
        ? entityById[c.subjectEntityId]!.name.trim()
        : c.subjectEntityId.trim();
    final summaryParts = <String>[
      if (subjectName.isNotEmpty) subjectName,
      if (c.predicate.trim().isNotEmpty) c.predicate.trim(),
      if (c.value.trim().isNotEmpty) c.value.trim(),
    ];
    final quotes = <String>[];
    final seenQuotes = <String>{};
    void addQuote(String? q) {
      final trimmed = q?.trim() ?? '';
      if (trimmed.isNotEmpty && seenQuotes.add(trimmed)) {
        quotes.add(trimmed);
      }
    }

    for (final ev in c.evidences) {
      addQuote(ev.quote);
    }
    addQuote(c.evidence?.quote);
    addQuote(c.quote);

    final pointLabel = point?.label;
    final label = (pointLabel != null && pointLabel.isNotEmpty)
        ? pointLabel
        : (c.value.trim().isNotEmpty ? '${c.predicate}：${c.value}' : c.id);
    final firstDepth = (point != null && point.firstDepth > 0)
        ? point.firstDepth
        : (c.depth > 0 ? c.depth : null);
    final modality = (point?.modality ?? c.modality).value;
    final sceneTag = c.sceneTag?.trim();
    final salience = point != null ? point.salience : c.salience;
    final knowledgeStatus = _normalizeKnowledgeStatus(point?.knowledgeStatus);
    final riftSummary = _normalizeRiftSummary(
      point?.riftSummary,
      strict: strict,
    );
    final isRift = _isTrueCognitiveRift(
      strict: strict,
      knowledgeStatus: knowledgeStatus,
      riftSummary: riftSummary,
    );
    final kindLabel = isRift
        ? '认知裂隙'
        : switch (semanticKind) {
            'event' => '事件',
            'state' => '状态',
            _ => '事实与状态',
          };
    return StarMapNode(
      id: c.id,
      label: label,
      kind: isRift ? StarMapNodeKind.rift : StarMapNodeKind.event,
      semanticKind: semanticKind,
      kindLabel: kindLabel,
      floor: firstDepth ?? 1,
      exactFloor: firstDepth,
      detailSummary: summaryParts.isEmpty ? null : summaryParts.join(' · '),
      detailQuote: quotes.isEmpty ? null : quotes.first,
      detailQuotes: quotes,
      detailMeta: c.confirmed ? '已确认' : null,
      modality: modality,
      sceneTag: (sceneTag != null && sceneTag.isNotEmpty) ? sceneTag : null,
      zone: _normalizeZone(point?.zone),
      knowledgeStatus: knowledgeStatus,
      riftSummary: riftSummary,
      isSecret: isSecret,
      evidenceStale: c.evidenceStale,
      isKnownToActor:
          strict ||
          c.visibility == sdk.Visibility.public ||
          knownClaims.contains(c.id),
      importance: _salienceToImportance(
        salience,
        fallback: 1.0,
        min: 0.75,
        max: 1.70,
      ),
    );
  }

  static StarMapNode _buildThreadNode(
    sdk.Thread t, {
    required bool strict,
    sdk.StarPoint? point,
  }) {
    final statusLabel = _localizedThreadStatus(t.status);
    final summaryText = t.summary.trim();
    final summaryParts = <String>[
      statusLabel,
      if (summaryText.isNotEmpty) summaryText,
    ];
    final trigger = t.triggerCondition.trim();
    final deadline = t.deadline?.trim() ?? '';
    final metaParts = <String>[
      if (trigger.isNotEmpty) '触发：$trigger',
      if (deadline.isNotEmpty) '到期：$deadline',
    ];
    final pointLabel = point?.label;
    final label = (pointLabel != null && pointLabel.isNotEmpty)
        ? pointLabel
        : (t.title.isNotEmpty ? t.title : t.id);
    final firstDepth = (point != null && point.firstDepth > 0)
        ? point.firstDepth
        : (t.firstDepth > 0 ? t.firstDepth : null);
    final salience = point?.salience;
    final knowledgeStatus = _normalizeKnowledgeStatus(point?.knowledgeStatus);
    return StarMapNode(
      id: t.id,
      label: label,
      kind: StarMapNodeKind.loop,
      semanticKind: 'thread',
      kindLabel: '线索',
      floor: firstDepth ?? 1,
      exactFloor: firstDepth,
      detailSummary: summaryParts.join(' · '),
      detailMeta: metaParts.isEmpty ? null : metaParts.join(' · '),
      zone: _normalizeZone(point?.zone),
      knowledgeStatus: knowledgeStatus,
      isSecret: t.visibility == sdk.Visibility.secret,
      hasOpenLoop: t.status == sdk.ThreadStatus.open,
      isKnownToActor: strict || t.visibility == sdk.Visibility.public,
      importance: _salienceToImportance(
        salience,
        fallback: 1.1,
        min: 0.9,
        max: 1.65,
      ),
    );
  }

  /// 将原生 `sdk.StarMap` 映射为前端投影视图模型。
  /// 当 `strict == true` 时，后端已完成严格视角权限裁剪，返回的节点均对当前角色可见；
  /// 全知视角下保留公开/秘密视觉区分。
  @visibleForTesting
  static StarMapProjectionVm mapStarMap(
    sdk.StarMap raw, {
    required String clockLabel,
    bool strict = false,
  }) {
    final entityById = <String, sdk.Entity>{
      for (final e in raw.state.entities) e.id: e,
    };
    final claimById = <String, sdk.Claim>{
      for (final c in raw.state.claims) c.id: c,
    };
    final threadById = <String, sdk.Thread>{
      for (final t in raw.state.threads) t.id: t,
    };
    final knownClaims = <String>{
      for (final k in raw.state.knowledge)
        if (k.attitude != sdk.Attitude.unknown) k.claimId,
    };

    final nodes = <StarMapNode>[];
    final seenIds = <String>{};
    var maxFloor = raw.state.depth > 0 ? raw.state.depth : 1;

    for (final pt in raw.points) {
      if (!seenIds.add(pt.id)) continue;
      if (pt.firstDepth > maxFloor) maxFloor = pt.firstDepth;
      if (pt.lastDepth > maxFloor) maxFloor = pt.lastDepth;
      final ent = entityById[pt.id];
      final claim = claimById[pt.id];
      final thread = threadById[pt.id];
      if (ent != null) {
        nodes.add(_buildEntityNode(ent, strict: strict, point: pt));
      } else if (claim != null) {
        if (claim.depth > maxFloor) maxFloor = claim.depth;
        nodes.add(
          _buildClaimNode(
            claim,
            strict: strict,
            entityById: entityById,
            knownClaims: knownClaims,
            point: pt,
          ),
        );
      } else if (thread != null) {
        if (thread.depth > maxFloor) maxFloor = thread.depth;
        nodes.add(_buildThreadNode(thread, strict: strict, point: pt));
      } else {
        final ptKind = pt.kind.trim().toLowerCase();
        final knowledgeStatus = _normalizeKnowledgeStatus(pt.knowledgeStatus);
        final riftSummary = _normalizeRiftSummary(
          pt.riftSummary,
          strict: strict,
        );
        final isRift =
            ptKind != 'entity' &&
            ptKind != 'thread' &&
            _isTrueCognitiveRift(
              strict: strict,
              knowledgeStatus: knowledgeStatus,
              riftSummary: riftSummary,
            );
        final nodeKind = switch (ptKind) {
          'entity' => StarMapNodeKind.entity,
          'thread' => StarMapNodeKind.loop,
          _ => isRift ? StarMapNodeKind.rift : StarMapNodeKind.event,
        };
        final kindLabel = isRift
            ? '认知裂隙'
            : switch (ptKind) {
                'entity' => '实体',
                'thread' => '线索',
                'event' => '事件',
                'state' => '状态',
                _ => '事实与状态',
              };
        final firstDepth = pt.firstDepth > 0 ? pt.firstDepth : null;
        nodes.add(
          StarMapNode(
            id: pt.id,
            label: pt.label.isNotEmpty ? pt.label : pt.id,
            kind: nodeKind,
            semanticKind: ptKind.isEmpty ? null : ptKind,
            kindLabel: kindLabel,
            floor: firstDepth ?? 1,
            exactFloor: firstDepth,
            modality: pt.modality?.value,
            zone: _normalizeZone(pt.zone),
            knowledgeStatus: knowledgeStatus,
            riftSummary: riftSummary,
            isKnownToActor: true,
            importance: _salienceToImportance(pt.salience),
          ),
        );
      }
    }

    // 若 points 为空但 entities/claims/threads 非空，仍投影可见节点
    if (nodes.isEmpty) {
      for (final e in raw.state.entities) {
        if (e.depth > maxFloor) maxFloor = e.depth;
        if (seenIds.add(e.id)) {
          nodes.add(_buildEntityNode(e, strict: strict));
        }
      }
      for (final c in raw.state.claims) {
        if (c.depth > maxFloor) maxFloor = c.depth;
        if (seenIds.add(c.id)) {
          nodes.add(
            _buildClaimNode(
              c,
              strict: strict,
              entityById: entityById,
              knownClaims: knownClaims,
            ),
          );
        }
      }
      for (final t in raw.state.threads) {
        if (t.depth > maxFloor) maxFloor = t.depth;
        if (seenIds.add(t.id)) {
          nodes.add(_buildThreadNode(t, strict: strict));
        }
      }
    }

    final edges = raw.edges
        .asMap()
        .entries
        .where((entry) {
          if (!strict) return true;
          final rawKind = entry.value.kind.trim().toLowerCase();
          return rawKind != 'misbelieves' &&
              rawKind != 'unaware_of' &&
              rawKind != 'conceals';
        })
        .map((entry) {
          final e = entry.value;
          final rawKind = e.kind.trim().toLowerCase();
          final edgeId = e.id.trim().isNotEmpty
              ? e.id.trim()
              : 'se_${entry.key}';
          final weight = e.weight.toDouble();
          final isMental = const <String>{
            'misbelieves',
            'unaware_of',
            'conceals',
          }.contains(rawKind);
          return StarMapEdge(
            id: edgeId,
            sourceId: e.source,
            targetId: e.target,
            label: _localizedEdgeRelation(e.relation, rawKind),
            edgeKind: rawKind.isEmpty ? null : rawKind,
            weight: (weight.isFinite && weight > 0) ? weight : 1.0,
            isInvalid: e.invalidAtDepth != null,
            isCognitiveRift: rawKind == 'contradicts' || isMental,
            isParticipation: rawKind == 'participant' || rawKind == 'involved',
            validFromFloor: e.validFromDepth > 0 ? e.validFromDepth : 1,
            invalidAtFloor: e.invalidAtDepth,
          );
        })
        .toList(growable: false);

    return StarMapProjectionVm(
      nodes: nodes,
      edges: edges,
      minFloor: 1,
      maxFloor: maxFloor,
      clockLabel: clockLabel,
    );
  }

  /// 将原生 `sdk.RecallXRay` 映射为召回透视视图模型，完整保留有限原始分值（含负分）
  /// 以及阶段 1 真实模式、入选/淘汰、热桥接区与选中因果边。
  @visibleForTesting
  static RecallXRayVm mapRecallXRay(
    sdk.RecallXRay raw, {
    StarMapProjectionVm? starMap,
  }) {
    final nodeById = <String, StarMapNode>{
      if (starMap != null)
        for (final n in starMap.nodes) n.id: n,
    };
    final bridgeSet = raw.bridgeNodeIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final selectedEdgeSet = raw.selectedEdgeIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();

    final candidates = raw.items
        .asMap()
        .entries
        .map((entry) {
          final idx = entry.key;
          final item = entry.value;
          final matched = nodeById[item.id];
          final known = matched?.isKnownToActor ?? true;
          final rawScore = item.score.toDouble();
          final score = rawScore.isFinite ? rawScore : 0.0;
          final rawKind = item.kind.trim().toLowerCase();
          final isBridge =
              rawKind == 'bridge' ||
              bridgeSet.contains(item.id) ||
              item.sources.contains('bridge');
          final kind = matched?.kind ??
              switch (rawKind) {
                'entity' => StarMapNodeKind.entity,
                'thread' => StarMapNodeKind.loop,
                _ => StarMapNodeKind.event,
              };
          final trimmedReason = item.reason.trim();
          final reason = trimmedReason.isNotEmpty
              ? trimmedReason
              : item.sources.isNotEmpty
              ? '来源：${item.sources.join(' · ')}'
              : (item.included ? '记忆图谱命中' : '未入选');
          final floor = item.depth > 0
              ? item.depth
              : (matched?.exactFloor ?? 0);
          return RecallCandidateVm(
            id: item.id.isNotEmpty ? 'rc_${item.id}_$idx' : 'rc_$idx',
            label: item.text.length > 26
                ? '${item.text.substring(0, 26)}…'
                : item.text,
            kind: kind,
            score: score,
            included: item.included,
            reason: reason,
            nodeId: item.id,
            floor: floor,
            excerpt: item.text,
            knownToActor: known,
            itemKind: rawKind,
            isBridge: isBridge,
          );
        })
        .toList(growable: false);

    final activeIds = candidates
        .where((c) => c.included && c.knownToActor && c.nodeId.isNotEmpty)
        .map((c) => c.nodeId)
        .toSet();
    const nonGraphKinds = <String>{'clock', 'tracker', 'bridge'};
    final seedId =
        candidates
            .where(
              (c) =>
                  c.included &&
                  c.knownToActor &&
                  c.nodeId.isNotEmpty &&
                  !nonGraphKinds.contains(c.itemKind) &&
                  (nodeById.isEmpty || nodeById.containsKey(c.nodeId)),
            )
            .map((c) => c.nodeId)
            .firstOrNull ??
        candidates
            .where(
              (c) =>
                  c.included &&
                  c.knownToActor &&
                  c.nodeId.isNotEmpty &&
                  (nodeById.isEmpty || nodeById.containsKey(c.nodeId)),
            )
            .map((c) => c.nodeId)
            .firstOrNull;
    final mode = raw.mode.trim() == 'last_generation'
        ? 'last_generation'
        : 'preview';
    return RecallXRayVm(
      recallId: 'rec_${DateTime.now().millisecondsSinceEpoch}',
      tokenBudget: raw.budget > 0 ? raw.budget : 1200,
      tokenUsed: raw.used,
      seedNodeIds: seedId == null ? const <String>{} : <String>{seedId},
      activeNodeIds: activeIds,
      activeEdgeIds: selectedEdgeSet,
      candidates: candidates,
      mode: mode,
      memoryBudget: raw.memoryBudget > 0 ? raw.memoryBudget : null,
      memoryUsed: raw.memoryBudget > 0 ? raw.memoryUsed : null,
      bridgeNodeIds: bridgeSet,
      selectedEdgeIds: selectedEdgeSet,
    );
  }

  Future<StageStateVm> _followGeneration(
    String sessionId,
    sdk.Generation generation, {
    StageStreamCallback? onStream,
  }) async {
    final running = (id: generation.generationId, done: Completer<void>());
    _running[sessionId] = running;
    FinishReasonKind? finishedReason;
    String? finishedNodeId;
    var pseudoStream = false;
    try {
      await for (final event in client.follow(generation)) {
        switch (event) {
          case sdk.EventResetDraft():
            pseudoStream = event.pseudoStream;
            onStream?.call(resetDraft: true);
          case sdk.EventDelta(:final text):
            // 非流式 JSON 也可能产生整段增量；只揭示 Hook 处理后的落库正文。
            if (!pseudoStream) onStream?.call(delta: text);
          case sdk.EventThinkingDelta(:final text):
            if (!pseudoStream) onStream?.call(thinkingDelta: text);
          case sdk.EventToolStatus(:final summary):
            onStream?.call(toolStatus: summary);
          case sdk.EventFailed(:final error, :final userReverted):
            if (userReverted) {
              onStream?.call(userReverted: true);
            }
            throw sdk.ApiFailure(error);
          case sdk.EventFinished(
            :final finishReason,
            :final cancelled,
            :final nodeId,
            :final userReverted,
          ):
            finishedNodeId = nodeId;
            finishedReason = cancelled
                ? FinishReasonKind.cancelled
                : _mapFinishReason(finishReason);
            if (finishedReason != null || pseudoStream || userReverted) {
              onStream?.call(
                finishReason: finishedReason,
                pseudoStreamNodeId: pseudoStream && !cancelled ? nodeId : null,
                userReverted: userReverted,
              );
            }
          case sdk.EventStarted():
            pseudoStream = event.pseudoStream;
          case sdk.EventSynced() ||
              sdk.EventLanSyncFinished() ||
              sdk.EventActiveTasksChanged() ||
              sdk.EventRestored() ||
              sdk.EventPluginKvChanged() ||
              sdk.EventSessionDeleted() ||
              sdk.EventNodeEvolving() ||
              sdk.EventNodeEvolved() ||
              sdk.EventEvolutionFailed() ||
              sdk.EventDirectorBackstageUpdated():
            break;
        }
      }
    } finally {
      running.done.complete();
      if (_running[sessionId] == running) _running.remove(sessionId);
    }
    final loaded = await loadSession(sessionId);
    if (finishedReason != null && finishedNodeId != null) {
      final targetIdx = loaded.passages.indexWhere(
        (p) => p.id == finishedNodeId,
      );
      if (targetIdx >= 0 && loaded.passages[targetIdx].finishReason == null) {
        final patched = List<PassageVm>.from(loaded.passages);
        patched[targetIdx] = patched[targetIdx].copyWith(
          finishReason: finishedReason,
        );
        return loaded.copyWith(passages: patched);
      }
    }
    return loaded;
  }

  @override
  Future<StageStateVm> startSession({
    required String characterId,
    String? worldId,
    int openingIndex = 0,
    String? playerName,
  }) async {
    sdk.Scenario? inline;
    if (worldId != null && worldId.isNotEmpty) {
      final actor =
          _rawCharacters[characterId] ??
          (await client.listCharacters(page: const sdk.Page(limit: 500)))
              .firstWhere((c) => c.id == characterId);
      final world =
          _rawWorlds[worldId] ??
          (await client.listWorlds(page: const sdk.Page(limit: 500)))
              .firstWhere((w) => w.id == worldId);
      inline = sdk.Scenario(
        title: actor.name,
        cast: [actor],
        leadCharacterId: actor.id,
        world: world,
      );
    }
    final created = await client.createSession(
      inlineScenario: inline,
      protagonistCharacterId: inline == null ? characterId : null,
      playerOverrideMode: playerName?.trim().isNotEmpty == true
          ? PlayerOverrideMode.customProfile
          : PlayerOverrideMode.scenarioPreset,
      playerCustomName: (playerName != null && playerName.trim().isNotEmpty)
          ? playerName.trim()
          : null,
      epistemicMode: (_localNarrativeDefaults?.defaultEpistemicStrict ?? true)
          ? sdk.EpistemicMode.strict
          : sdk.EpistemicMode.omniscient,
    );
    return loadSession(created.id);
  }

  @override
  Future<SessionSummaryVm> renameSession(String sessionId, String title) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('剧目名称不能为空');
    }
    await client.updateSession(sessionId, title: trimmed);
    final sessions = await listSessions();
    final updated = sessions.where((s) => s.id == sessionId).firstOrNull;
    if (updated != null) return updated;
    final loaded = await loadSession(sessionId);
    return loaded.session;
  }

  @override
  Future<void> deleteSession(
    String sessionId, {
    List<String> preserveAssetIds = const [],
  }) async {
    await client.deleteSession(sessionId, preserveAssetIds: preserveAssetIds);
    _sessionModelOverrides.remove(sessionId);
    _sessionProtagonistIds.remove(sessionId);
  }

  @override
  Future<sdk.DirectorPreviewResult> previewDirector(
    String sessionId, {
    String? content,
    String? guidance,
    String? profileId,
    bool regenerate = false,
    bool retryPendingUser = false,
    String? avoidSummary,
  }) {
    final overrideId = profileId ?? _sessionModelOverrides[sessionId];
    return client.previewDirector(
      sessionId,
      content: content,
      guidance: guidance,
      profileId: overrideId?.isNotEmpty == true ? overrideId : null,
      regenerate: regenerate,
      retryPendingUser: retryPendingUser,
      avoidSummary: avoidSummary,
    );
  }

  @override
  Future<bool> discardDirectorPreview(
    String sessionId, {
    String? previewId,
  }) => client.discardDirectorPreview(sessionId, previewId: previewId);

  @override
  Future<sdk.DirectorStateView> directorState(String sessionId) =>
      client.directorState(sessionId);

  @override
  Future<sdk.DirectorStateView> refreshDirectorCues(
    String sessionId, {
    String? profileId,
  }) => client.refreshDirectorCues(sessionId, profileId: profileId);

  @override
  Future<sdk.DirectorConferResult> conferDirector(
    String sessionId, {
    required String message,
    List<sdk.DirectorChatTurn> history = const <sdk.DirectorChatTurn>[],
    String? profileId,
  }) => client.conferDirector(
    sessionId,
    message: message,
    history: history,
    profileId: profileId,
  );

  @override
  Future<sdk.DirectorStateView> applyDirectedTrack(
    String sessionId, {
    sdk.DirectedTrack? track,
  }) => client.applyDirectedTrack(sessionId, track: track);

  @override
  Future<sdk.StoryCue> rollInstantCue(
    String sessionId, {
    String? focusHint,
    String? profileId,
  }) => client.rollInstantCue(
    sessionId,
    focusHint: focusHint,
    profileId: profileId,
  );

  @override
  Future<sdk.DirectorStateView> updateDirectorArc(
    String sessionId, {
    String? activateCueId,
    sdk.StoryCue? customCue,
    bool abandonActiveArc = false,
  }) => client.updateDirectorArc(
    sessionId,
    activateCueId: activateCueId,
    customCue: customCue,
    abandonActiveArc: abandonActiveArc,
  );

  @override
  Future<List<PluginKvEntry>> listScenarioKv(String sessionId) =>
      client.listScenarioKv(sessionId);

  @override
  Future<WorldState> loadWorldState(String sessionId) =>
      client.stageState(sessionId);

  @override
  Future<WorldState> commitScenarioState(
    String sessionId, {
    sdk.CognitivePatch? patch,
    List<KvPatchItem> kvPatch = const <KvPatchItem>[],
  }) => client.commitScenarioState(sessionId, patch: patch, kvPatch: kvPatch);

  @override
  Future<StageStateVm> sendMessage(
    String sessionId,
    String text, {
    sdk.CognitivePatch? prePatch,
    List<KvPatchItem> scenarioKvPatch = const <KvPatchItem>[],
    String? outcomeBrief,
    bool skipReply = false,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    final profileId = _sessionModelOverrides[sessionId];
    final pending = client.sendMessage(
      prePatch: prePatch,
      scenarioKvPatch: scenarioKvPatch,
      outcomeBrief: outcomeBrief,
      skipReply: skipReply,
      sessionId,
      text,
      profileId: profileId?.isNotEmpty == true ? profileId : null,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
    );
    final gen = skipReply
        ? await pending
        : await _register(
            sessionId,
            pending.then((result) => result as sdk.Generation),
          );
    // 阶段 1（原生受理）已完成：用户楼、prePatch 与 scenarioKvPatch 均已原子提交。
    onStream?.call(accepted: true);
    var reverted = false;
    try {
      if (skipReply) return await loadSession(sessionId);
      return await _followGeneration(
        sessionId,
        gen as sdk.Generation,
        onStream: ({
          String? pseudoStreamNodeId,
          String? delta,
          bool resetDraft = false,
          String? thinkingDelta,
          String? toolStatus,
          FinishReasonKind? finishReason,
          bool userReverted = false,
          bool accepted = false,
        }) {
          if (userReverted) reverted = true;
          onStream?.call(
            pseudoStreamNodeId: pseudoStreamNodeId,
            delta: delta,
            resetDraft: resetDraft,
            thinkingDelta: thinkingDelta,
            toolStatus: toolStatus,
            finishReason: finishReason,
            userReverted: userReverted,
            accepted: accepted,
          );
        },
      );
    } catch (error) {
      throw AcceptedMessageFailure(error, userReverted: reverted);
    }
  }

  @override
  Future<StageStateVm> nextTurn(
    String sessionId, {
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    bool retryPendingUser = false,
    StageStreamCallback? onStream,
  }) async {
    final profileId = _sessionModelOverrides[sessionId];
    final gen = await _register(
      sessionId,
      client.nextTurn(
        sessionId,
        profileId: profileId?.isNotEmpty == true ? profileId : null,
        directorPreviewId: directorPreviewId,
        directorBriefOverride: directorBriefOverride,
        retryPendingUser: retryPendingUser,
      ),
    );
    return _followGeneration(sessionId, gen, onStream: onStream);
  }

  @override
  Future<StageStateVm> regenerateLast(
    String sessionId, {
    String? guidance,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    final profileId = _sessionModelOverrides[sessionId];
    final gen = await _register(
      sessionId,
      client.regenerateLast(
        guidance: guidance,
        sessionId,
        profileId: profileId?.isNotEmpty == true ? profileId : null,
        directorPreviewId: directorPreviewId,
        directorBriefOverride: directorBriefOverride,
      ),
    );
    onStream?.call(accepted: true);
    return _followGeneration(sessionId, gen, onStream: onStream);
  }

  @override
  Future<ReplyVariantsVm> listReplyVariants(String sessionId) async {
    final raw = await client.listReplyVariants(sessionId);
    return ReplyVariantsVm.fromSdk(raw);
  }

  @override
  Future<StageStateVm> selectReplyVariant(
    String sessionId,
    String nodeId,
  ) async {
    await client.selectReplyVariant(sessionId, nodeId);
    try {
      return await loadSession(sessionId);
    } catch (error) {
      throw ReplyVariantSwitchedReloadFailure(error);
    }
  }

  @override
  Future<bool> stopGeneration(String sessionId) async {
    final start = _starting[sessionId];
    String? id = _running[sessionId]?.id;
    if (start != null) {
      try {
        id = (await start).generationId;
      } catch (_) {
        return false;
      }
    }
    final running = _running[sessionId];
    id ??= (await client.listActiveTasks())
        .where((t) => t.kind == TaskKind.chat && t.sessionId == sessionId)
        .firstOrNull
        ?.taskId;
    if (id == null) return false;
    final requested = await client.stopGeneration(sessionId, generationId: id);
    // stop_generation 只发送取消信号。终态事件在部分正文提交后才发布。
    if (running?.id == id) {
      await running!.done.future;
    } else if (requested) {
      // 扩展发起的任务没有本地跟随流。
      while ((await client.listActiveTasks()).any(
        (task) => task.taskId == id,
      )) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    }
    return requested;
  }

  @override
  Future<StageStateVm> editPassage(
    String sessionId,
    String passageId,
    String content,
  ) async {
    await client.editNode(sessionId, passageId, content);
    return loadSession(sessionId);
  }

  @override
  Future<StageStateVm> deleteFromPassage(
    String sessionId,
    String passageId,
  ) async {
    await client.deleteFromNode(sessionId, passageId);
    try {
      return await loadSession(sessionId);
    } catch (error) {
      throw PassageDeletedReloadFailure(error);
    }
  }

  @override
  Future<StageStateVm> branchFromPassage(
    String sessionId,
    String passageId,
    String branchName,
  ) async {
    await client.forkBranch(sessionId, passageId, branchName);
    try {
      return await loadSession(sessionId);
    } catch (error) {
      throw StageSwitchedReloadFailure(error, actionLabel: '创建并切换世界线');
    }
  }

  @override
  Future<StageStateVm> switchBranch(String sessionId, String branchId) async {
    final refs = await client.refs(sessionId, page: const sdk.Page(limit: 200));
    final target = refs.where((r) => r.id == branchId).firstOrNull;
    final isBookmark = target != null && target.kind == sdk.RefKind.bookmark;
    if (isBookmark) {
      await client.restoreBookmark(branchId);
    } else {
      await client.switchBranch(sessionId, branchId);
    }
    try {
      return await loadSession(sessionId);
    } catch (error) {
      throw StageSwitchedReloadFailure(
        error,
        actionLabel: isBookmark ? '恢复书签' : '切换世界线',
      );
    }
  }

  @override
  Future<StageStateVm> createBookmark(String sessionId, String name) async {
    await client.createBookmark(sessionId, name);
    return loadSession(sessionId);
  }

  @override
  Future<StageStateVm> deleteBookmark(
    String sessionId,
    String bookmarkId,
  ) async {
    await client.deleteBookmark(bookmarkId);
    return loadSession(sessionId);
  }

  @override
  Future<sdk.Session?> updateStageToggles(
    String sessionId, {
    String? activeModelId,
    bool? epistemicStrict,
    bool? autoExtractMemory,
    bool? enableAgentTools,
    bool? enableDirector,
    sdk.DirectorMode? directorMode,
    bool? directorPreview,
    List<sdk.DirectorNote>? directorNotes,
  }) async {
    if (activeModelId != null) {
      _sessionModelOverrides[sessionId] = activeModelId;
    }
    if (epistemicStrict != null ||
        autoExtractMemory != null ||
        enableAgentTools != null ||
        enableDirector != null ||
        directorMode != null ||
        directorPreview != null ||
        directorNotes != null) {
      return client.updateSession(
        sessionId,
        epistemicMode: epistemicStrict == null
            ? null
            : (epistemicStrict
                  ? sdk.EpistemicMode.strict
                  : sdk.EpistemicMode.omniscient),
        autoExtractMemory: autoExtractMemory,
        enableAgentTools: enableAgentTools,
        enableDirector: enableDirector,
        directorMode: directorMode,
        directorPreview: directorPreview,
        directorNotes: directorNotes,
      );
    }
    return null;
  }

  @override
  Future<StageStateVm> updateClaim(
    String sessionId,
    String claimId, {
    String? value,
    bool? confirmed,
    bool? forget,
  }) async {
    if (forget == true) {
      await client.changeClaim(sessionId, claimId, sdk.ClaimAction.forget);
    } else {
      if (value != null) {
        await client.editClaim(sessionId, claimId, value);
      }
      if (confirmed != null) {
        await client.changeClaim(
          sessionId,
          claimId,
          confirmed ? sdk.ClaimAction.confirm : sdk.ClaimAction.retract,
        );
      }
    }
    return loadSession(sessionId);
  }

  @override
  Future<StageStateVm> advanceOffscreenThread(
    String sessionId,
    String threadId,
  ) async {
    await client.advanceThread(sessionId, threadId);
    return loadSession(sessionId);
  }

  @override
  Future<sdk.NodeMeta> backfillChronicle(
    String sessionId,
    String nodeId, {
    bool force = false,
  }) => client.backfillChronicle(sessionId, nodeId, force: force);

  @override
  Future<String> exportCognition(
    String sessionId, {
    String perspective = 'public',
  }) async {
    final p = switch (perspective) {
      'player' => sdk.Perspective.player,
      'actor' => sdk.Perspective.actor,
      'director' => sdk.Perspective.director,
      _ => sdk.Perspective.public,
    };
    final exported = await client.exportCognition(sessionId, perspective: p);
    return const JsonEncoder.withIndent('  ').convert(exported.toJson());
  }

  @override
  Future<StarMapProjectionVm> queryStarMap(
    String sessionId, {
    required bool strict,
    int? maxDepth,
    String? viewerEntityId,
  }) async {
    final p = await _perspectiveForSession(sessionId, strict: strict);
    final effectiveViewer = resolveViewerEntityId(
      strict: strict,
      viewerEntityId: viewerEntityId,
    );
    final raw = await client.starMap(
      sessionId,
      perspective: p,
      maxDepth: maxDepth,
      viewerEntityId: effectiveViewer,
    );
    final clockLabel = raw.state.time.trim().isNotEmpty
        ? raw.state.time.trim()
        : WorldVm.formatCalendar(raw.state.clock.calendar);
    return mapStarMap(raw, clockLabel: clockLabel, strict: strict);
  }

  @override
  Future<void> forgetClaimForEntity(
    String sessionId,
    String entityId,
    String claimId,
  ) async {
    await client.forgetClaimForEntity(sessionId, entityId, claimId);
  }

  @override
  Future<void> reviseEntityBelief(
    String sessionId,
    String entityId,
    String claimId, {
    required sdk.Attitude attitude,
    String? believedValue,
  }) async {
    await client.reviseEntityBelief(
      sessionId,
      entityId,
      claimId,
      attitude,
      believedValue: believedValue,
    );
  }

  @override
  Future<(StarMapProjectionVm, RecallXRayVm)> queryRecallXRay(
    String sessionId, {
    required bool strict,
    String query = '',
  }) async {
    final p = await _perspectiveForSession(sessionId, strict: strict);
    final (rawMap, rawRay) = await (
      client.starMap(sessionId, perspective: p),
      client.recallXRay(sessionId, text: query, perspective: p),
    ).wait;
    final clockLabel = rawMap.state.time.trim().isNotEmpty
        ? rawMap.state.time.trim()
        : WorldVm.formatCalendar(rawMap.state.clock.calendar);
    final map = mapStarMap(rawMap, clockLabel: clockLabel, strict: strict);
    return (map, mapRecallXRay(rawRay, starMap: map));
  }

  @override
  Future<RecallXRayVm> queryRecallOnly(
    String sessionId, {
    required bool strict,
    String query = '',
  }) async {
    final p = await _perspectiveForSession(sessionId, strict: strict);
    final rawRay = await client.recallXRay(
      sessionId,
      text: query,
      perspective: p,
    );
    return mapRecallXRay(rawRay);
  }

  @override
  Future<StageStateVm> generateIllustration(
    String sessionId, {
    required String passageId,
    required List<StoryAnnotationAnchor> anchors,
    required StoryGenerationIntent intent,
    required String modelId,
  }) async {
    final profiles = await client.listImageProfiles(
      page: const sdk.Page(limit: 100),
    );
    final matchedProfile = profiles
        .where((p) => p.id == modelId || p.name == modelId)
        .firstOrNull;
    final mode = intent == StoryGenerationIntent.multiPanel
        ? sdk.RenderMode.naiMultiPanel
        : sdk.RenderMode.single;

    if (anchors.isEmpty) {
      await client.createIllustrationDraft(
        sessionId,
        passageId,
        imageProfileId: matchedProfile?.id,
        autoRender: true,
        mode: mode,
      );
    } else {
      final nodes = await _allPages(
        (page) => client.story(sessionId, page: page),
      );
      final passageText = nodes
          .where((n) => n.id == passageId)
          .firstOrNull
          ?.content;
      for (final a in anchors) {
        final startScalar = passageText == null
            ? a.start
            : utf16OffsetToUnicodeScalar(passageText, a.start);
        final endScalar = passageText == null
            ? a.end
            : utf16OffsetToUnicodeScalar(passageText, a.end);
        await client.createIllustrationDraft(
          sessionId,
          passageId,
          startChar: startScalar,
          endChar: endScalar,
          imageProfileId: matchedProfile?.id,
          autoRender: null,
          mode: mode,
        );
      }
    }
    return loadSession(sessionId);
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
    String? maskAssetId;
    if (hasMask && maskPngBytes != null && maskPngBytes.isNotEmpty) {
      final uploaded = await client.uploadAsset(
        maskPngBytes,
        mimeType: 'image/png',
        cache: true,
      );
      maskAssetId = uploaded.id;
    }

    final profiles = await client.listImageProfiles(
      page: const sdk.Page(limit: 100),
    );
    final matchedProfile = profiles
        .where((p) => p.id == modelName || p.name == modelName)
        .firstOrNull;
    final styles = await client.listImageStylePresets(
      page: const sdk.Page(limit: 100),
    );
    final matchedStyle = styles.where((s) => s.name == styleName).firstOrNull;
    final prefix = matchedStyle?.positivePrefix.trim() ?? '';
    final suffix = matchedStyle?.positiveSuffix.trim() ?? '';
    final fullPrompt = <String>[
      if (prefix.isNotEmpty) prefix,
      promptDraft,
      if (suffix.isNotEmpty) suffix,
    ].join(', ');

    final annotationId =
        _mediaToAnnotation[parentCandidateId] ?? illustrationId;
    await client.renderIllustration(
      annotationId,
      draft: sdk.IllustrationDraft(
        positive: fullPrompt,
        negative: matchedStyle?.negativePrompt ?? '',
        imageProfileId: matchedProfile?.id,
        references: (referenceAssetId != null && referenceAssetId.isNotEmpty)
            ? <sdk.ImageReference>[
                sdk.ImageReference(assetId: referenceAssetId),
              ]
            : const <sdk.ImageReference>[],
      ),
      imageProfileId: matchedProfile?.id,
      parentMediaId: parentCandidateId,
      maskAssetId: maskAssetId,
    );
    return loadSession(sessionId);
  }

  @override
  Future<StageStateVm> selectIllustrationCandidate(
    String sessionId,
    String candidateId,
  ) async {
    await client.selectMediaCandidate(candidateId);
    return loadSession(sessionId);
  }

  @override
  Future<StageStateVm> toggleIllustrationFavorite(
    String sessionId,
    String candidateId,
  ) async {
    await client.toggleMediaFavorite(candidateId);
    return loadSession(sessionId);
  }

  // 媒体库按创建时间、行号倒序返回，首条即最新候选。
  static sdk.Media? _audioTrack(Iterable<sdk.Media> candidates) {
    final audio = candidates.where((m) => m.kind == sdk.MediaKind.audio);
    return audio.where((m) => m.isSelected).firstOrNull ?? audio.firstOrNull;
  }

  final _scripts = <(String, String), Future<List<sdk.Annotation>>>{};
  final _synthesis = <(String, String?, String?, bool), Future<AudioLineVm>>{};
  @override
  Future<List<AudioLineVm>> prepareAndSynthesizeAudio(
    String sessionId,
    String passageId, {
    bool? runDirector,
    bool force = false,
    String? ttsProfileId,
    String? voice,
  }) async {
    final target = (sessionId, passageId);
    final annotations = await _scripts.putIfAbsent(target, () async {
      try {
        final existing = (await client.listAnnotations(passageId))
            .where(
              (a) =>
                  a.status != 'detached' &&
                  (a.kind == 'audio' || a.line != null),
            )
            .toList();
        if (existing.isNotEmpty && runDirector != true) return existing;
        return await client.prepareAudioScript(
          sessionId,
          passageId,
          runDirector: runDirector,
          ttsProfileId: ttsProfileId,
        );
      } finally {
        _scripts.remove(target);
      }
    });
    final candidates =
        !force && voice == null && ttsProfileId == null && runDirector != true
        ? await _allPages(
            (page) => client.listMediaLibrary(
              nodeId: passageId,
              kind: sdk.MediaKind.audio,
              page: page,
            ),
          )
        : const <sdk.Media>[];
    AudioLineVm line(sdk.Annotation ann, [sdk.Media? media]) {
      final spoken = ann.line?.spokenText.isNotEmpty == true
          ? ann.line!.spokenText
          : ann.quote;
      final key = (ann.id, ttsProfileId, voice, force);
      return AudioLineVm(
        id: media?.id ?? ann.id,
        passageId: passageId,
        annotationId: ann.id,
        startChar: ann.startChar,
        endChar: ann.endChar,
        assetId: media?.assetId,
        isReady: media != null,
        mimeType: media?.mimeType.isNotEmpty == true
            ? media!.mimeType
            : 'audio/mpeg',
        speakerName: ann.line?.speaker.isNotEmpty == true
            ? ann.line!.speaker
            : '旁白',
        voiceName: media?.providerName.isNotEmpty == true
            ? media!.providerName
            : voice ?? '默认声线',
        duration: Duration(seconds: (spoken.length / 5).ceil().clamp(2, 25)),
        spokenText: spoken,
        expressiveText: ann.line?.expressiveText,
        expressiveDialect: _fromSdkDialect(ann.line?.expressiveDialect),
        emotion: ann.line?.emotion ?? '',
        direction: ann.line?.direction ?? '',
        synthesize: media != null
            ? null
            : () => _synthesis.putIfAbsent(
                key,
                () => client
                    .synthesizeAudioLine(
                      ann.id,
                      ttsProfileId: ttsProfileId,
                      voice: voice,
                      force: force,
                    )
                    .then((result) => line(ann, result))
                    .whenComplete(() {
                      _synthesis.remove(key);
                    }),
              ),
      );
    }

    // 首句也延迟到播放层复核令牌后再合成。
    return [
      for (final ann in annotations)
        if (ann.status != 'detached')
          line(
            ann,
            _audioTrack(candidates.where((m) => m.annotationId == ann.id)),
          ),
    ]..sort((a, b) => a.startChar!.compareTo(b.startChar!));
  }

  @override
  Future<AudioLineVm?> updateAudioLine(
    String annotationId, {
    String? spokenText,
    String? expressiveText,
    String? speaker,
    String? emotion,
    String? direction,
  }) async {
    final ann = await client.updateAudioLine(
      annotationId,
      spokenText: spokenText,
      expressiveText: expressiveText,
      speaker: speaker,
      emotion: emotion,
      direction: direction,
    );
    final line = ann.line;
    final spoken = line?.spokenText.isNotEmpty == true
        ? line!.spokenText
        : ann.quote;
    return AudioLineVm(
      id: ann.id,
      startChar: ann.startChar,
      endChar: ann.endChar,
      passageId: ann.nodeId,
      annotationId: ann.id,
      speakerName: line?.speaker.isNotEmpty == true ? line!.speaker : '旁白',
      voiceName: '默认声线',
      duration: Duration(seconds: (spoken.length / 5).ceil().clamp(2, 25)),
      isReady: false,
      spokenText: spoken,
      expressiveText: line?.expressiveText,
      expressiveDialect: _fromSdkDialect(line?.expressiveDialect),
      emotion: line?.emotion ?? '',
      direction: line?.direction ?? '',
    );
  }

  @override
  Future<MicroImage?> readMicroImage(String assetId) async {
    final asset = await client.asset(assetId);
    _assetMetaCache[assetId] = asset.info;
    if (!kAllowedMicroAssetMimes.contains(asset.info.mimeType)) return null;
    return (mimeType: asset.info.mimeType, bytes: await asset.readAll());
  }

  @override
  Future<({Uint8List bytes, String mimeType})?> readScenarioRemoteMedia(
    String sessionId,
    String relPath,
  ) async {
    if (safeMode || _disposed || client.isClosed) return null;
    final sid = sessionId.trim();
    if (sid.isEmpty || !isValidRemoteMediaRelPath(relPath)) return null;
    try {
      final resolved = await client.resolveScenarioRemoteMedia(
        sid,
        relPath,
      );
      if (safeMode || _disposed || client.isClosed) return null;
      final cachePath = resolved.cachePath.trim();
      if (cachePath.isEmpty) return null;
      if (!kAllowedRemoteMediaMimes.contains(resolved.mimeType)) return null;
      final file = File(cachePath);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      return (bytes: bytes, mimeType: resolved.mimeType);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<sdk.AssetInfo?> getAssetMeta(String assetId) async {
    final id = assetId.trim();
    if (id.isEmpty) return null;
    final cached = _assetMetaCache[id];
    if (cached != null) return cached;
    try {
      final asset = await client.asset(id);
      _assetMetaCache[id] = asset.info;
      return asset.info;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List?> readAssetBytes(String assetId) async {
    if (assetId.trim().isEmpty) return null;
    try {
      return await assetCache.readRawBytes(assetId);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> stopMedia(String taskId) => client.stopMedia(taskId);

  // ---- 资源库：角色 / 世界 / 风格 / 技艺 / 媒体 ----

  @override
  Future<List<CharacterVm>> listCharacters() async {
    final raw = await _allPages((page) => client.listCharacters(page: page));
    _rawCharacters.clear();
    final mapped = <CharacterVm>[];
    for (final c in raw) {
      mapped.add(await _mapCharacter(c));
    }
    return mapped;
  }

  @override
  Future<CharacterVm> saveCharacter(CharacterVm character) async {
    final existing = _rawCharacters[character.id];
    final actor = character.toActor();
    return _mapCharacter(
      await client.putCharacter(
        sdk.Character.fromJson({...actor.toJson(), 'id': existing?.id ?? ''}),
      ),
    );
  }

  @override
  Future<void> deleteCharacters(List<String> ids) async {
    if (ids.isEmpty) return;
    await client.bulkDeleteResources(sdk.ResourceKind.character, ids);
    for (final id in ids) {
      _rawCharacters.remove(id);
    }
  }

  @override
  Future<void> restoreCharacters(List<CharacterVm> characters) async {
    for (final item in characters) {
      await client.restoreTrash(sdk.TrashKind.character, item.id);
    }
  }

  @override
  Future<List<WorldVm>> listWorlds() async {
    final raw = await _allPages((page) => client.listWorlds(page: page));
    _rawWorlds.clear();
    final mapped = <WorldVm>[];
    for (final w in raw) {
      mapped.add(await _mapWorld(w));
    }
    return mapped;
  }

  @override
  Future<WorldVm> saveWorld(WorldVm world) async {
    final sdkWorld = _rawWorlds.containsKey(world.id)
        ? world.world
        : sdk.World.fromJson({...world.world.toJson(), 'id': ''});
    final saved = await client.putWorld(sdkWorld);
    return _mapWorld(saved);
  }

  @override
  Future<void> deleteWorlds(List<String> ids) async {
    if (ids.isEmpty) return;
    await client.bulkDeleteResources(sdk.ResourceKind.world, ids);
    for (final id in ids) {
      _rawWorlds.remove(id);
    }
  }

  @override
  Future<void> restoreWorlds(
    List<WorldVm> worlds, {
    Map<String, String> previousCharacterWorldIds = const {},
  }) async {
    for (final w in worlds) {
      await client.restoreTrash(sdk.TrashKind.world, w.id);
    }
  }

  @override
  Future<StyleCatalogVm> getStyleCatalog() async {
    final catalog = await client.getStyleCatalog();
    return StyleCatalogVm(
      catalog.axes.map(StyleAxisVm.fromSdk).toList(),
      catalog.components,
      catalog.recipes.map(StyleVm.fromSdk).toList(),
    );
  }

  @override
  Future<String> exportNarrativeStyle(String id) =>
      client.exportResource(sdk.ResourceKind.narrativeStyle, id);

  @override
  Future<StyleVm> importNarrativeStyle(String json) async {
    decodeStyleDocument(json);
    return _mapStyle(
      sdk.NarrativeStyle.fromJson(await client.importResource(json)),
    );
  }

  @override
  Future<StyleReviewVm> reviewStyleDrift(
    String sessionId, {
    int turns = 5,
    String? profileId,
  }) => client.reviewStyleDrift(sessionId, turns: turns, profileId: profileId);

  @override
  Future<StyleVm> extractStyleFromSample(
    String sampleText, {
    String? name,
    String? profileId,
  }) async => StyleVm.fromSdk(
    await client.extractStyleFromSample(
      sampleText,
      name: name,
      profileId: profileId,
    ),
  );

  @override
  Future<List<StyleVm>> listStyles() async {
    final raw = await _allPages(
      (page) => client.listNarrativeStyles(page: page),
    );
    _styleIds.clear();
    return raw.map(_mapStyle).toList(growable: false);
  }

  @override
  Future<StyleVm> saveStyle(StyleVm style) async {
    final value = _styleIds.contains(style.id) ? style : style.copyWith(id: '');
    final saved = await client.putNarrativeStyle(value.toSdk());
    return _mapStyle(saved);
  }

  @override
  Future<void> deleteStyles(List<String> ids) async {
    if (ids.isEmpty) return;
    await client.bulkDeleteResources(sdk.ResourceKind.narrativeStyle, ids);
    for (final id in ids) {
      _styleIds.remove(id);
    }
  }

  @override
  Future<void> restoreStyles(List<StyleVm> styles) async {
    for (final item in styles) {
      await client.restoreTrash(sdk.TrashKind.narrativeStyle, item.id);
    }
  }

  @override
  Future<List<SkillVm>> listSkills() async {
    final raw = await _allPages((page) => client.listSkills(page: page));
    _rawSkills.clear();
    return raw.map(_mapSkill).toList(growable: false);
  }

  @override
  Future<SkillVm> saveSkill(SkillVm skill) async {
    final existing = _rawSkills[skill.id];
    final saved = await client.putSkill(
      sdk.Skill(
        id: existing == null ? '' : existing.id,
        name: skill.name,
        group: skill.group.trim().isEmpty ? null : skill.group.trim(),
        triggerHint: skill.triggerHint,
        instructions: skill.instructions,
        enabled: skill.enabled,
      ),
    );
    return _mapSkill(saved);
  }

  @override
  Future<void> deleteSkills(List<String> ids) async {
    if (ids.isEmpty) return;
    await client.bulkDeleteResources(sdk.ResourceKind.skill, ids);
    for (final id in ids) {
      _rawSkills.remove(id);
    }
  }

  @override
  Future<void> restoreSkills(List<SkillVm> skills) async {
    for (final item in skills) {
      await client.restoreTrash(sdk.TrashKind.skill, item.id);
    }
  }

  @override
  Future<void> bulkUpdateResourceGroup({
    required String resourceKind,
    required List<String> ids,
    required String group,
  }) async {
    if (ids.isEmpty) return;
    final clean = group.trim().isEmpty ? null : group.trim();
    switch (resourceKind) {
      case 'scenario':
        await client.bulkUpdateGroup(sdk.ResourceKind.scenario, ids, clean);
      case 'character':
        await client.bulkUpdateGroup(sdk.ResourceKind.character, ids, clean);
      case 'world':
        await client.bulkUpdateGroup(sdk.ResourceKind.world, ids, clean);
      case 'style':
        await client.bulkUpdateGroup(
          sdk.ResourceKind.narrativeStyle,
          ids,
          clean,
        );
      case 'skill':
        await client.bulkUpdateGroup(sdk.ResourceKind.skill, ids, clean);
      case 'media':
        await updateMediaGroup(ids, group);
    }
  }

  MediaItemVm _mapMedia(sdk.Media m) {
    if (m.annotationId.isNotEmpty) {
      _mediaToAnnotation[m.id] = m.annotationId;
    }
    final isAudio = m.kind == sdk.MediaKind.audio;
    final refs = m.usedBy
        .map(
          (u) => MediaReferenceVm(
            targetKind: u.kind,
            targetId: u.id,
            label: u.name.isNotEmpty ? u.name : u.kind,
          ),
        )
        .toList(growable: false);
    return MediaItemVm(
      id: m.id,
      assetId: m.assetId,
      kind: isAudio ? MediaItemKind.audio : MediaItemKind.image,
      title: m.quote.isNotEmpty ? m.quote : (isAudio ? '语音片段' : '舞台插画'),
      subtitle: m.providerName.isNotEmpty
          ? '${m.providerName} · ${StorageStatsVm.formatBytes(m.byteLength)}'
          : StorageStatsVm.formatBytes(m.byteLength),
      group: _mediaGroups[m.id] ?? (m.sessionId.isEmpty ? '未分组' : '舞台媒体'),
      resolvedImage: isAudio
          ? null
          : assetCache.providerFor(
              m.assetId,
              priority: AssetLoadPriority.low,
              cacheWidth: 480,
            ),
      mimeType: m.mimeType.isNotEmpty
          ? m.mimeType
          : (isAudio ? 'audio/mpeg' : 'image/png'),
      quote: m.quote.isEmpty ? null : m.quote,
      modelName: m.providerName.isEmpty ? null : m.providerName,
      positivePrompt: _extractPromptField(m.prompt, 'positive'),
      negativePrompt: _extractPromptField(m.prompt, 'negative'),
      seed: m.seed,
      fileSizeBytes: m.byteLength,
      isStarred: m.isFavorite,
      isNsfw: m.nsfwHint,
      lineageOperation: m.parentMediaId == null ? 'generate' : 'img2img',
      parentMediaId: m.parentMediaId,
      references: refs,
      createdAtLabel: _formatTimestampLabel(m.createdAt),
    );
  }

  @override
  Future<List<MediaItemVm>> listMedia() async {
    final raw = await client.listMediaLibrary(page: const sdk.Page(limit: 500));
    return raw.map(_mapMedia).toList(growable: false);
  }

  @override
  Future<MediaItemVm?> toggleMediaFavorite(String mediaId) async {
    final updated = await client.toggleMediaFavorite(mediaId);
    return _mapMedia(updated);
  }

  @override
  Future<MediaItemVm?> setMediaNsfw(String mediaId, bool nsfw) async {
    final updated = await client.setMediaNsfw(mediaId, nsfw);
    return _mapMedia(updated);
  }

  @override
  Future<void> updateMediaGroup(List<String> ids, String group) async {
    for (final id in ids) {
      _mediaGroups[id] = group;
    }
  }

  @override
  Future<void> deleteMediaCards(List<String> ids) async {
    for (final id in ids) {
      await client.deleteMedia(id);
    }
  }

  @override
  Future<void> restoreMediaCards(List<MediaItemVm> items) async {
    // 原生数据库删除媒体记录后仅刷新列表（底层共享资产在 GC 前保持安全）
  }

  @override
  Future<void> assignCharacterMedia({
    required String characterId,
    required String assetId,
    required bool asAvatar,
  }) async {
    await client.bindAssetToCharacter(
      assetId,
      characterId,
      asAvatar ? sdk.AssetSlot.avatar : sdk.AssetSlot.reference,
    );
  }

  // ---- AI 共创助手 & .vela 剧本包 ----

  @override
  Future<String> assistAuthoring({
    required String kind,
    required String instruction,
    required String currentDraft,
  }) async {
    if (kind == 'appearance') {
      final source = instruction.trim().isNotEmpty
          ? '$currentDraft\n$instruction'
          : currentDraft;
      final visuals = await client.extractCharacterVisuals(source);
      return visuals.description;
    }
    final idea = instruction.trim().isNotEmpty
        ? '$instruction\n\n参考现有草稿：\n$currentDraft'
        : currentDraft;
    final draft = await client.cocreateDraft(idea);
    if (kind == 'world') {
      return draft.scenario.world?.premise ?? draft.scenario.summary;
    }
    return draft.scenario.cast.firstOrNull?.profile ?? draft.scenario.summary;
  }

  // ---- 设置、凭据库、备份、WebDAV ----

  @override
  Future<List<ProviderVm>> listProviders() async {
    final res = await Future.wait<Object>(<Future<Object>>[
      _allPages((page) => client.listLlmProfiles(page: page)),
      client.listImageProfiles(page: const sdk.Page(limit: 100)),
      client.listTtsProfiles(page: const sdk.Page(limit: 100)),
      client.listSttProfiles(page: const sdk.Page(limit: 100)),
      client.listSearchProfiles(page: const sdk.Page(limit: 100)),
      client.listMcpServers(page: const sdk.Page(limit: 100)),
    ]);

    final llms = res[0] as List<sdk.LlmProfile>;
    final imgs = res[1] as List<sdk.ImageProfile>;
    final tts = res[2] as List<sdk.TtsProfile>;
    final stt = res[3] as List<sdk.SttProfile>;
    final searches = res[4] as List<sdk.SearchProfile>;
    final mcps = res[5] as List<sdk.McpServer>;

    _rawLlms
      ..clear()
      ..addEntries(llms.map((e) => MapEntry(e.id, e)));
    _rawImages
      ..clear()
      ..addEntries(imgs.map((e) => MapEntry(e.id, e)));
    _rawTts
      ..clear()
      ..addEntries(tts.map((e) => MapEntry(e.id, e)));
    _rawStt
      ..clear()
      ..addEntries(stt.map((e) => MapEntry(e.id, e)));
    _rawSearches
      ..clear()
      ..addEntries(searches.map((e) => MapEntry(e.id, e)));
    _rawMcps
      ..clear()
      ..addEntries(mcps.map((e) => MapEntry(e.id, e)));

    final list = <ProviderVm>[
      for (final p in llms) _mapLlmProfileToVm(p),
      for (final p in imgs)
        ProviderVm(
          id: p.id,
          kind: ProviderKind.image,
          name: p.name,
          presetKey: p.backendType.value,
          endpoint: p.baseUrl,
          modelId: switch (p.backendType) {
            sdk.ImageBackendType.nai =>
              (p.naiParams?.model ?? sdk.NaiModel.naiDiffusion5Full).value,
            sdk.ImageBackendType.comfyUi => 'comfyui-workflow',
            sdk.ImageBackendType.openAi =>
              p.openaiParams?.model.isNotEmpty == true
                  ? p.openaiParams!.model
                  : 'gpt-image-1',
          },
          hasApiKey: p.secretRef != null && p.secretRef!.isNotEmpty,
          apiKeyMask: (p.secretRef != null && p.secretRef!.isNotEmpty)
              ? '系统凭据已存'
              : '',
          isDefault: p.isDefault,
        ),
      for (final p in tts)
        ProviderVm(
          id: p.id,
          kind: ProviderKind.tts,
          name: p.name,
          presetKey: p.providerKind.value,
          endpoint: p.baseUrl,
          modelId: p.model.isNotEmpty ? p.model : p.voiceId,
          hasApiKey: p.secretRef != null && p.secretRef!.isNotEmpty,
          apiKeyMask: (p.secretRef != null && p.secretRef!.isNotEmpty)
              ? '系统凭据已存'
              : '',
          isDefault: p.isDefault,
        ),
      for (final p in stt)
        ProviderVm(
          id: p.id,
          kind: ProviderKind.stt,
          name: p.name,
          presetKey: 'openai_stt',
          endpoint: p.baseUrl,
          modelId: p.model,
          hasApiKey: p.secretRef != null && p.secretRef!.isNotEmpty,
          apiKeyMask: (p.secretRef != null && p.secretRef!.isNotEmpty)
              ? '系统凭据已存'
              : '',
        ),
      for (final p in searches)
        ProviderVm(
          id: p.id,
          kind: ProviderKind.search,
          name: p.name,
          presetKey: p.providerKind.value,
          endpoint: p.baseUrl,
          modelId: p.providerKind.value,
          hasApiKey: p.secretRef != null && p.secretRef!.isNotEmpty,
          apiKeyMask: (p.secretRef != null && p.secretRef!.isNotEmpty)
              ? '系统凭据已存'
              : '',
          enabled: p.enabled,
        ),
      for (final m in mcps)
        ProviderVm(
          id: m.id,
          kind: ProviderKind.mcp,
          name: m.name,
          presetKey: m.transport.value,
          endpoint: m.transport == sdk.Transport.stdio ? m.command : m.url,
          modelId: m.transport.value,
          enabled: m.enabled,
        ),
    ];
    return list;
  }

  static ProviderVm _mapLlmProfileToVm(sdk.LlmProfile p) => ProviderVm(
    id: p.id,
    kind: ProviderKind.llm,
    name: p.name,
    presetKey: p.providerKind.value,
    endpoint: p.baseUrl,
    modelId: p.model,
    hasApiKey: p.secretRef != null && p.secretRef!.isNotEmpty,
    apiKeyMask: (p.secretRef != null && p.secretRef!.isNotEmpty)
        ? '系统凭据已存'
        : '',
    isDefault: p.isDefault,
    transportNote: p.providerKind == sdk.ProviderKind.ollama ? '本机运行' : '',
    temperature: p.temperature?.toDouble(),
    topP: p.topP?.toDouble(),
    contextWindow: p.contextWindow,
    streamMode: switch (p.streamMode) {
      sdk.StreamMode.streaming => LlmStreamModeVm.streaming,
      sdk.StreamMode.pseudoStream => LlmStreamModeVm.pseudoStream,
    },
    maxOutputTokens: p.maxOutputTokens,
    topK: p.topK,
    frequencyPenalty: p.frequencyPenalty?.toDouble(),
    presencePenalty: p.presencePenalty?.toDouble(),
    thinkingBudget: p.thinkingBudget,
    reasoningEffort: _fromSdkReasoningEffort(p.reasoningEffort),
    extraHeaders: Map<String, String>.unmodifiable(p.extraHeaders),
    extraBodyJson: p.extraBodyJson,
  );

  static sdk.ProviderKind _mapLlmKind(String presetKey) => switch (presetKey) {
    'anthropic' => sdk.ProviderKind.anthropic,
    'gemini' => sdk.ProviderKind.gemini,
    'ollama' => sdk.ProviderKind.ollama,
    _ => sdk.ProviderKind.openAiCompat,
  };

  static sdk.ProviderKind _toSdkLlmProviderKind(LlmBackendKindVm backend) =>
      switch (backend) {
        LlmBackendKindVm.openAiCompat => sdk.ProviderKind.openAiCompat,
        LlmBackendKindVm.anthropic => sdk.ProviderKind.anthropic,
        LlmBackendKindVm.gemini => sdk.ProviderKind.gemini,
        LlmBackendKindVm.ollama => sdk.ProviderKind.ollama,
      };

  @override
  Future<ProviderVm> duplicateModelProfile(
    String profileId, {
    String? name,
  }) async {
    final copy = await client.duplicateLlmProfile(profileId, name: name);
    _rawLlms[copy.id] = copy;
    return _mapLlmProfileToVm(copy);
  }

  @override
  Future<List<ProviderModelOptionVm>> listProviderModels({
    required LlmBackendKindVm backend,
    required String baseUrl,
    String? profileId,
    String? apiKey,
    Map<String, String> extraHeaders = const <String, String>{},
  }) async {
    final res = await client.listProviderModels(
      providerKind: _toSdkLlmProviderKind(backend),
      baseUrl: baseUrl,
      profileId: profileId,
      apiKey: apiKey,
      extraHeaders: extraHeaders,
    );
    return res.models
        .map((m) => ProviderModelOptionVm(id: m.id, label: m.label))
        .toList(growable: false);
  }

  @override
  Future<AppUpdateInfoVm> checkAppUpdate() async {
    final info = await client.checkAppUpdate();
    return AppUpdateInfoVm(
      status: switch (info.status) {
        sdk.AppUpdateStatus.upToDate => AppUpdateStatusVm.upToDate,
        sdk.AppUpdateStatus.updateAvailable => AppUpdateStatusVm.updateAvailable,
        sdk.AppUpdateStatus.noRelease => AppUpdateStatusVm.noRelease,
      },
      hasUpdate: info.hasUpdate,
      currentVersion: info.currentVersion,
      latestVersion: info.latestVersion,
      releaseName: info.releaseName,
      notes: info.notes,
      releaseUrl: info.releaseUrl,
      publishedAt: info.publishedAt,
      assets: info.assets
          .map(
            (a) => AppUpdateAssetVm(
              name: a.name,
              downloadUrl: a.downloadUrl,
              size: a.size,
            ),
          )
          .toList(growable: false),
    );
  }

  static sdk.ImageBackendType _toSdkBackend(ImageBackendKind k) => switch (k) {
    ImageBackendKind.nai => sdk.ImageBackendType.nai,
    ImageBackendKind.comfyUi => sdk.ImageBackendType.comfyUi,
    ImageBackendKind.openAi => sdk.ImageBackendType.openAi,
  };

  static ImageBackendKind _fromSdkBackend(sdk.ImageBackendType k) =>
      switch (k) {
        sdk.ImageBackendType.nai => ImageBackendKind.nai,
        sdk.ImageBackendType.comfyUi => ImageBackendKind.comfyUi,
        sdk.ImageBackendType.openAi => ImageBackendKind.openAi,
      };

  static sdk.ImageBackendType _mapImageBackendFromPreset(String presetKey) =>
      switch (presetKey) {
        'comfy_ui' || 'comfyui' => sdk.ImageBackendType.comfyUi,
        'open_ai' ||
        'open_ai_images' ||
        'open_ai_chat' ||
        'openai' => sdk.ImageBackendType.openAi,
        _ => sdk.ImageBackendType.nai,
      };

  static sdk.PromptMode _toSdkPromptMode(ImagePromptModeVm m) => switch (m) {
    ImagePromptModeVm.tags => sdk.PromptMode.tags,
    ImagePromptModeVm.hybrid => sdk.PromptMode.hybrid,
    ImagePromptModeVm.natural => sdk.PromptMode.natural,
  };

  static ImagePromptModeVm _fromSdkPromptMode(sdk.PromptMode m) => switch (m) {
    sdk.PromptMode.tags => ImagePromptModeVm.tags,
    sdk.PromptMode.hybrid => ImagePromptModeVm.hybrid,
    sdk.PromptMode.natural => ImagePromptModeVm.natural,
  };

  static sdk.SizePreset _toSdkSizePreset(ImageSizePresetVm s) => switch (s) {
    ImageSizePresetVm.portrait => sdk.SizePreset.portrait,
    ImageSizePresetVm.landscape => sdk.SizePreset.landscape,
    ImageSizePresetVm.square => sdk.SizePreset.square,
    ImageSizePresetVm.custom => sdk.SizePreset.custom,
  };

  static ImageSizePresetVm _fromSdkSizePreset(sdk.SizePreset s) => switch (s) {
    sdk.SizePreset.portrait => ImageSizePresetVm.portrait,
    sdk.SizePreset.landscape => ImageSizePresetVm.landscape,
    sdk.SizePreset.square => ImageSizePresetVm.square,
    sdk.SizePreset.custom => ImageSizePresetVm.custom,
  };

  static sdk.NaiModel _toSdkNaiModel(NaiModelVm m) => switch (m) {
    NaiModelVm.naiDiffusion5Full => sdk.NaiModel.naiDiffusion5Full,
    NaiModelVm.naiDiffusion5FullMedium => sdk.NaiModel.naiDiffusion5FullMedium,
    NaiModelVm.naiDiffusion5Curated => sdk.NaiModel.naiDiffusion5Curated,
    NaiModelVm.naiDiffusion45Full => sdk.NaiModel.naiDiffusion45Full,
    NaiModelVm.naiDiffusion45Curated => sdk.NaiModel.naiDiffusion45Curated,
  };

  static NaiModelVm _fromSdkNaiModel(sdk.NaiModel m) => switch (m) {
    sdk.NaiModel.naiDiffusion5Full => NaiModelVm.naiDiffusion5Full,
    sdk.NaiModel.naiDiffusion5FullMedium => NaiModelVm.naiDiffusion5FullMedium,
    sdk.NaiModel.naiDiffusion5Curated => NaiModelVm.naiDiffusion5Curated,
    sdk.NaiModel.naiDiffusion45Full => NaiModelVm.naiDiffusion45Full,
    sdk.NaiModel.naiDiffusion45Curated => NaiModelVm.naiDiffusion45Curated,
  };

  static sdk.NaiSampler _toSdkNaiSampler(NaiSamplerVm s) => switch (s) {
    NaiSamplerVm.kEulerAncestral => sdk.NaiSampler.kEulerAncestral,
    NaiSamplerVm.kEuler => sdk.NaiSampler.kEuler,
    NaiSamplerVm.kDpmpp2sAncestral => sdk.NaiSampler.kDpmpp2sAncestral,
    NaiSamplerVm.kDpmpp2m => sdk.NaiSampler.kDpmpp2m,
    NaiSamplerVm.kDpmpp2mSde => sdk.NaiSampler.kDpmpp2mSde,
    NaiSamplerVm.kDpmppSde => sdk.NaiSampler.kDpmppSde,
    NaiSamplerVm.ddim => sdk.NaiSampler.ddim,
  };

  static NaiSamplerVm _fromSdkNaiSampler(sdk.NaiSampler s) => switch (s) {
    sdk.NaiSampler.kEulerAncestral => NaiSamplerVm.kEulerAncestral,
    sdk.NaiSampler.kEuler => NaiSamplerVm.kEuler,
    sdk.NaiSampler.kDpmpp2sAncestral => NaiSamplerVm.kDpmpp2sAncestral,
    sdk.NaiSampler.kDpmpp2m => NaiSamplerVm.kDpmpp2m,
    sdk.NaiSampler.kDpmpp2mSde => NaiSamplerVm.kDpmpp2mSde,
    sdk.NaiSampler.kDpmppSde => NaiSamplerVm.kDpmppSde,
    sdk.NaiSampler.ddim => NaiSamplerVm.ddim,
  };

  static sdk.NaiNoiseSchedule _toSdkNoiseSchedule(NaiNoiseScheduleVm n) =>
      switch (n) {
        NaiNoiseScheduleVm.karras => sdk.NaiNoiseSchedule.karras,
        NaiNoiseScheduleVm.native => sdk.NaiNoiseSchedule.native,
        NaiNoiseScheduleVm.exponential => sdk.NaiNoiseSchedule.exponential,
        NaiNoiseScheduleVm.polyexponential =>
          sdk.NaiNoiseSchedule.polyexponential,
      };

  static NaiNoiseScheduleVm _fromSdkNoiseSchedule(sdk.NaiNoiseSchedule n) =>
      switch (n) {
        sdk.NaiNoiseSchedule.karras => NaiNoiseScheduleVm.karras,
        sdk.NaiNoiseSchedule.native => NaiNoiseScheduleVm.native,
        sdk.NaiNoiseSchedule.exponential => NaiNoiseScheduleVm.exponential,
        sdk.NaiNoiseSchedule.polyexponential =>
          NaiNoiseScheduleVm.polyexponential,
      };

  static ExpressiveDialectVm? _fromSdkDialect(sdk.ExpressiveDialect? d) =>
      switch (d) {
        sdk.ExpressiveDialect.fishAudio => ExpressiveDialectVm.fishAudio,
        sdk.ExpressiveDialect.mimoTts => ExpressiveDialectVm.mimoTts,
        null => null,
      };

  static sdk.TtsProviderKind _toSdkTtsProvider(TtsProviderKindVm k) =>
      switch (k) {
        TtsProviderKindVm.openAi => sdk.TtsProviderKind.openAi,
        TtsProviderKindVm.fishAudio => sdk.TtsProviderKind.fishAudio,
        TtsProviderKindVm.miMo => sdk.TtsProviderKind.miMo,
        TtsProviderKindVm.miniMax => sdk.TtsProviderKind.miniMax,
        TtsProviderKindVm.gptSovits => sdk.TtsProviderKind.gptSovits,
      };

  static TtsProviderKindVm _fromSdkTtsProvider(sdk.TtsProviderKind k) =>
      switch (k) {
        sdk.TtsProviderKind.openAi => TtsProviderKindVm.openAi,
        sdk.TtsProviderKind.fishAudio => TtsProviderKindVm.fishAudio,
        sdk.TtsProviderKind.miMo => TtsProviderKindVm.miMo,
        sdk.TtsProviderKind.miniMax => TtsProviderKindVm.miniMax,
        sdk.TtsProviderKind.gptSovits => TtsProviderKindVm.gptSovits,
      };

  static sdk.AudioFormat _toSdkAudioFormat(AudioFormatVm f) => switch (f) {
    AudioFormatVm.mp3 => sdk.AudioFormat.mp3,
    AudioFormatVm.ogg => sdk.AudioFormat.ogg,
    AudioFormatVm.wav => sdk.AudioFormat.wav,
  };

  static AudioFormatVm _fromSdkAudioFormat(sdk.AudioFormat f) => switch (f) {
    sdk.AudioFormat.mp3 => AudioFormatVm.mp3,
    sdk.AudioFormat.ogg => AudioFormatVm.ogg,
    sdk.AudioFormat.wav => AudioFormatVm.wav,
  };

  static sdk.TtsProviderKind _mapTtsKind(String presetKey) =>
      switch (presetKey) {
        'fish' || 'fish_audio' => sdk.TtsProviderKind.fishAudio,
        'minimax' || 'mini_max' => sdk.TtsProviderKind.miniMax,
        'mi_mo' => sdk.TtsProviderKind.miMo,
        'gpt_sovits' => sdk.TtsProviderKind.gptSovits,
        _ => sdk.TtsProviderKind.openAi,
      };

  static sdk.SearchKind _mapSearchKind(String presetKey) => switch (presetKey) {
    'searxng' => sdk.SearchKind.searxng,
    'serper' => sdk.SearchKind.serper,
    _ => sdk.SearchKind.tavily,
  };

  Future<String?> _storeSecretIfProvided({
    required String kind,
    required String? existingRef,
    required String idHint,
    required String? plaintext,
  }) async {
    if (plaintext == null || plaintext.isEmpty) {
      return existingRef;
    }
    final ref = (existingRef != null && existingRef.isNotEmpty)
        ? existingRef
        : 'velaria.$kind.$idHint';
    await client.setSecret(ref, plaintext);
    return ref;
  }

  @override
  Future<ProviderVm> saveProvider(
    ProviderVm provider, {
    String? apiKeyPlaintext,
  }) async {
    switch (provider.kind) {
      case ProviderKind.llm:
        final existing = _rawLlms[provider.id];
        final kind = _mapLlmKind(provider.presetKey);
        final backendChanged =
            existing != null && existing.providerKind != kind;
        final originChanged =
            existing != null &&
            hasEndpointOriginChanged(existing.baseUrl, provider.endpoint);
        final preserveExistingSecret =
            existing != null && !backendChanged && !originChanged;
        final secretRef = preserveExistingSecret ? existing.secretRef : null;

        // 后端 PutLlmProfile 会在同一事务内校验采样参数并保证默认正文 AI 单选互斥。
        final saved = await client.putLlmProfile(
          sdk.LlmProfile(
            id: existing == null ? '' : existing.id,
            name: provider.name,
            providerKind: kind,
            baseUrl: provider.endpoint,
            model: provider.modelId,
            secretRef: secretRef,
            contextWindow: provider.contextWindow ?? defaultLlmContextWindow,
            streamMode: switch (provider.streamMode) {
              LlmStreamModeVm.streaming => sdk.StreamMode.streaming,
              LlmStreamModeVm.pseudoStream => sdk.StreamMode.pseudoStream,
            },
            maxOutputTokens: provider.maxOutputTokens,
            temperature: provider.temperature,
            topP: provider.topP,
            topK: provider.topK,
            frequencyPenalty: provider.frequencyPenalty,
            presencePenalty: provider.presencePenalty,
            thinkingBudget: provider.thinkingBudget,
            reasoningEffort: _toSdkReasoningEffort(provider.reasoningEffort),
            extraHeaders: Map<String, String>.from(provider.extraHeaders),
            extraBodyJson: provider.extraBodyJson,
            isDefault: provider.isDefault,
          ),
          apiKey: apiKeyPlaintext?.isNotEmpty == true ? apiKeyPlaintext : null,
        );
        _rawLlms[saved.id] = saved;
        return provider.copyWith(
          id: saved.id,
          presetKey: saved.providerKind.value,
          isDefault: saved.isDefault,
          hasApiKey: saved.secretRef != null && saved.secretRef!.isNotEmpty,
          apiKeyMask: (saved.secretRef != null && saved.secretRef!.isNotEmpty)
              ? '系统凭据已存'
              : '',
          temperature: saved.temperature?.toDouble(),
          clearTemperature: saved.temperature == null,
          topP: saved.topP?.toDouble(),
          clearTopP: saved.topP == null,
          contextWindow: saved.contextWindow,
          maxOutputTokens: saved.maxOutputTokens,
          clearMaxOutputTokens: saved.maxOutputTokens == null,
          topK: saved.topK,
          clearTopK: saved.topK == null,
          frequencyPenalty: saved.frequencyPenalty?.toDouble(),
          clearFrequencyPenalty: saved.frequencyPenalty == null,
          presencePenalty: saved.presencePenalty?.toDouble(),
          clearPresencePenalty: saved.presencePenalty == null,
          thinkingBudget: saved.thinkingBudget,
          clearThinkingBudget: saved.thinkingBudget == null,
          reasoningEffort: _fromSdkReasoningEffort(saved.reasoningEffort),
          clearReasoningEffort: saved.reasoningEffort == null,
          extraHeaders: Map<String, String>.unmodifiable(saved.extraHeaders),
          extraBodyJson: saved.extraBodyJson,
        );

      case ProviderKind.image:
        final existing = _rawImages[provider.id];
        final backend = _mapImageBackendFromPreset(provider.presetKey);
        final backendChanged =
            existing != null && existing.backendType != backend;
        final originChanged =
            existing != null &&
            hasEndpointOriginChanged(existing.baseUrl, provider.endpoint);
        final preserveExistingSecret =
            existing != null && !backendChanged && !originChanged;
        final secretRef = await _storeSecretIfProvided(
          kind: 'image',
          existingRef: preserveExistingSecret ? existing.secretRef : null,
          idHint: provider.id,
          plaintext: apiKeyPlaintext,
        );
        final saved = await client.putImageProfile(
          sdk.ImageProfile(
            id: existing == null ? '' : existing.id,
            name: provider.name,
            backendType: backend,
            connectionId: existing?.connectionId,
            baseUrl: provider.endpoint,
            secretRef: secretRef,
            promptMode: existing?.promptMode ?? sdk.PromptMode.tags,
            llmPresetId: existing?.llmPresetId,
            defaultStylePresetId: existing?.defaultStylePresetId,
            defaultSize: existing?.defaultSize ?? sdk.SizePreset.portrait,
            width: existing?.width ?? 832,
            height: existing?.height ?? 1216,
            coverAssetId: existing?.coverAssetId,
            naiParams: backend == sdk.ImageBackendType.nai
                ? (existing?.naiParams ?? const sdk.NaiSamplingParams())
                : existing?.naiParams,
            comfyParams: existing?.comfyParams,
            openaiParams: backend == sdk.ImageBackendType.openAi
                ? sdk.OpenAiImageParams(
                    model: provider.modelId,
                    apiMode:
                        existing?.openaiParams?.apiMode ??
                        sdk.OpenAiImageApiMode.images,
                    sizeParam:
                        existing?.openaiParams?.sizeParam ??
                        sdk.OpenAiImageSizeParam.size,
                    responseFormat:
                        existing?.openaiParams?.responseFormat ??
                        sdk.OpenAiImageResponseFormat.auto,
                    quality: existing?.openaiParams?.quality ?? '',
                    extraBodyJson: existing?.openaiParams?.extraBodyJson ?? '',
                  )
                : existing?.openaiParams,
            isDefault:
                provider.isDefault || (existing?.isDefault ?? false),
          ),
        );
        _rawImages[saved.id] = saved;
        return provider.copyWith(
          id: saved.id,
          hasApiKey: saved.secretRef != null && saved.secretRef!.isNotEmpty,
          apiKeyMask: (saved.secretRef != null && saved.secretRef!.isNotEmpty)
              ? '系统凭据已存'
              : '',
        );

      case ProviderKind.tts:
        final existing = _rawTts[provider.id];
        final ttsKind = _mapTtsKind(provider.presetKey);
        final providerChanged =
            existing != null && existing.providerKind != ttsKind;
        final originChanged =
            existing != null &&
            hasEndpointOriginChanged(existing.baseUrl, provider.endpoint);
        final preserveExistingSecret =
            existing != null && !providerChanged && !originChanged;
        final secretRef = await _storeSecretIfProvided(
          kind: 'tts',
          existingRef: preserveExistingSecret ? existing.secretRef : null,
          idHint: provider.id,
          plaintext: apiKeyPlaintext,
        );
        final saved = await client.putTtsProfile(
          sdk.TtsProfile(
            id: existing == null ? '' : existing.id,
            name: provider.name,
            providerKind: ttsKind,
            baseUrl: provider.endpoint,
            model: provider.modelId,
            voiceId: existing?.voiceId.isNotEmpty == true
                ? existing!.voiceId
                : provider.modelId,
            secretRef: secretRef,
            isDefault:
                provider.isDefault || (existing?.isDefault ?? false),
          ),
        );
        _rawTts[saved.id] = saved;
        return provider.copyWith(
          id: saved.id,
          hasApiKey: saved.secretRef != null && saved.secretRef!.isNotEmpty,
          apiKeyMask: (saved.secretRef != null && saved.secretRef!.isNotEmpty)
              ? '系统凭据已存'
              : '',
        );

      case ProviderKind.stt:
        final existing = _rawStt[provider.id];
        final secretRef = await _storeSecretIfProvided(
          kind: 'stt',
          existingRef: existing?.secretRef,
          idHint: provider.id,
          plaintext: apiKeyPlaintext,
        );
        final saved = await client.putSttProfile(
          sdk.SttProfile(
            id: existing == null ? '' : existing.id,
            name: provider.name,
            baseUrl: provider.endpoint,
            model: provider.modelId,
            language: existing?.language.isNotEmpty == true
                ? existing!.language
                : 'zh',
            secretRef: secretRef,
            isDefault: existing?.isDefault ?? true,
          ),
        );
        _rawStt[saved.id] = saved;
        return provider;

      case ProviderKind.search:
        final existing = _rawSearches[provider.id];
        final secretRef = await _storeSecretIfProvided(
          kind: 'search',
          existingRef: existing?.secretRef,
          idHint: provider.id,
          plaintext: apiKeyPlaintext,
        );
        final saved = await client.putSearchProfile(
          sdk.SearchProfile(
            id: existing == null ? '' : existing.id,
            name: provider.name,
            providerKind: _mapSearchKind(provider.presetKey),
            baseUrl: provider.endpoint,
            secretRef: secretRef,
            enabled: provider.enabled,
            isDefault: existing?.isDefault ?? true,
          ),
        );
        _rawSearches[saved.id] = saved;
        return provider;

      case ProviderKind.mcp:
        final existing = _rawMcps[provider.id];
        final isHttp =
            provider.presetKey == 'http' ||
            provider.presetKey == 'streamable_http' ||
            provider.endpoint.startsWith('http://') ||
            provider.endpoint.startsWith('https://');
        final parts = isHttp
            ? const <String>[]
            : provider.endpoint.trim().split(RegExp(r'\s+'));
        final saved = await client.putMcpServer(
          sdk.McpServer(
            id: existing == null ? '' : existing.id,
            name: provider.name,
            transport: isHttp
                ? sdk.Transport.streamableHttp
                : sdk.Transport.stdio,
            url: isHttp ? provider.endpoint.trim() : '',
            command: isHttp || parts.isEmpty ? '' : parts.first,
            args: isHttp || parts.length <= 1
                ? const <String>[]
                : parts.sublist(1),
            enabled: provider.enabled,
          ),
        );
        _rawMcps[saved.id] = saved;
        return provider;
    }
  }

  @override
  Future<void> deleteProvider(String providerId) async {
    if (_rawLlms.containsKey(providerId)) {
      await client.deleteResource(sdk.ResourceKind.llmProfile, providerId);
      _rawLlms.remove(providerId);
      _sessionModelOverrides.removeWhere((_, modelId) => modelId == providerId);
    } else if (_rawImages.containsKey(providerId)) {
      await client.deleteResource(sdk.ResourceKind.imageProfile, providerId);
      _rawImages.remove(providerId);
    } else if (_rawTts.containsKey(providerId)) {
      await client.deleteResource(sdk.ResourceKind.ttsProfile, providerId);
      _rawTts.remove(providerId);
    } else if (_rawStt.containsKey(providerId)) {
      await client.deleteResource(sdk.ResourceKind.sttProfile, providerId);
      _rawStt.remove(providerId);
    } else if (_rawSearches.containsKey(providerId)) {
      await client.deleteResource(sdk.ResourceKind.searchProfile, providerId);
      _rawSearches.remove(providerId);
    } else if (_rawMcps.containsKey(providerId)) {
      await client.deleteResource(sdk.ResourceKind.mcpServer, providerId);
      _rawMcps.remove(providerId);
    }
  }

  // ---- Wave 4.5A 完整生图连接 / 写词预设 / 画风预设 / 模型方案 / 5 家 TTS / MediaSettings ----

  ImageConnectionVm _mapImageConnection(sdk.ImageConnection c) {
    _rawImageConnections[c.id] = c;
    final hasSecret = c.secretRef != null && c.secretRef!.isNotEmpty;
    return ImageConnectionVm(
      id: c.id,
      name: c.name,
      backendType: _fromSdkBackend(c.backendType),
      endpoint: c.endpoint,
      autoAppendPath: c.autoAppendPath,
      authHeaderName: c.authHeaderName,
      hasSecret: hasSecret,
      secretMask: hasSecret ? '系统凭据已存' : '',
      timeoutMs: c.timeoutMs,
    );
  }

  @override
  Future<List<ImageConnectionVm>> listImageConnections() async {
    final raw = await client.listImageConnections(
      page: const sdk.Page(limit: 200),
    );
    _rawImageConnections.clear();
    return raw.map(_mapImageConnection).toList(growable: false);
  }

  @override
  Future<ImageConnectionVm> saveImageConnection(
    ImageConnectionVm connection, {
    String? secretPlaintext,
  }) async {
    final existing = _rawImageConnections[connection.id];
    final backendChanged =
        existing != null &&
        _fromSdkBackend(existing.backendType) != connection.backendType;
    final originChanged =
        existing != null &&
        hasEndpointOriginChanged(existing.endpoint, connection.endpoint);
    final preserveExistingSecret =
        existing != null &&
        !backendChanged &&
        !originChanged &&
        connection.hasSecret;
    final secretRef = await _storeSecretIfProvided(
      kind: 'image_conn',
      existingRef: preserveExistingSecret ? existing.secretRef : null,
      idHint: connection.id.isNotEmpty
          ? connection.id
          : '${DateTime.now().millisecondsSinceEpoch}',
      plaintext: secretPlaintext,
    );
    final saved = await client.putImageConnection(
      sdk.ImageConnection(
        id: existing == null ? '' : existing.id,
        name: connection.name,
        backendType: _toSdkBackend(connection.backendType),
        endpoint: connection.endpoint,
        autoAppendPath: connection.autoAppendPath,
        authHeaderName: connection.authHeaderName?.trim().isEmpty == true
            ? null
            : connection.authHeaderName?.trim(),
        secretRef: secretRef,
        timeoutMs: connection.timeoutMs,
        createdAt: existing?.createdAt ?? 0,
        updatedAt: existing?.updatedAt ?? 0,
      ),
    );
    return _mapImageConnection(saved);
  }

  @override
  Future<void> deleteImageConnection(String id) async {
    await client.deleteResource(sdk.ResourceKind.imageConnection, id);
    _rawImageConnections.remove(id);
  }

  ImagePromptPresetVm _mapImagePromptPreset(sdk.ImagePromptPreset p) {
    _rawImagePrompts[p.id] = p;
    return ImagePromptPresetVm(
      id: p.id,
      name: p.name,
      backendType: _fromSdkBackend(p.backendType),
      note: p.note,
      builtin: p.builtin,
      multiPanel: p.multiPanel,
      systemRules: p.systemRules,
      extraRules: p.extraRules,
      contextTemplate: p.contextTemplate,
    );
  }

  @override
  Future<List<ImagePromptPresetVm>> listImagePromptPresets() async {
    final raw = await client.listImagePromptPresets(
      page: const sdk.Page(limit: 200),
    );
    _rawImagePrompts.clear();
    return raw.map(_mapImagePromptPreset).toList(growable: false);
  }

  @override
  Future<ImagePromptPresetVm> saveImagePromptPreset(
    ImagePromptPresetVm preset,
  ) async {
    final existing = _rawImagePrompts[preset.id];
    final saved = await client.putImagePromptPreset(
      sdk.ImagePromptPreset(
        id: existing == null ? '' : existing.id,
        name: preset.name,
        note: preset.note,
        builtin: existing?.builtin ?? preset.builtin,
        backendType: _toSdkBackend(preset.backendType),
        multiPanel: preset.multiPanel,
        systemRules: preset.systemRules,
        extraRules: preset.extraRules,
        contextTemplate: preset.contextTemplate,
        createdAt: existing?.createdAt ?? 0,
        updatedAt: existing?.updatedAt ?? 0,
      ),
    );
    return _mapImagePromptPreset(saved);
  }

  @override
  Future<void> deleteImagePromptPreset(String id) async {
    await client.deleteResource(sdk.ResourceKind.imagePromptPreset, id);
    _rawImagePrompts.remove(id);
  }

  ImageStylePresetVm _mapImageStyle(sdk.ImageStylePreset e) {
    _rawImageStyles[e.id] = e;
    return ImageStylePresetVm(
      id: e.id,
      name: e.name,
      backendType: _fromSdkBackend(e.backendType),
      builtin: e.builtin,
      positivePrefix: e.positivePrefix,
      positiveSuffix: e.positiveSuffix,
      negativePrompt: e.negativePrompt,
      isDefault: e.isDefault,
    );
  }

  @override
  Future<List<ImageStylePresetVm>> listImageStyles() async {
    final raw = await client.listImageStylePresets(
      page: const sdk.Page(limit: 200),
    );
    _rawImageStyles.clear();
    return raw.map(_mapImageStyle).toList(growable: false);
  }

  @override
  Future<ImageStylePresetVm> saveImageStyle(ImageStylePresetVm preset) async {
    final existing = _rawImageStyles[preset.id];
    final saved = await client.putImageStylePreset(
      sdk.ImageStylePreset(
        id: existing == null ? '' : existing.id,
        name: preset.name,
        backendType: _toSdkBackend(preset.backendType),
        builtin: existing?.builtin ?? preset.builtin,
        positivePrefix: preset.positivePrefix,
        positiveSuffix: preset.positiveSuffix,
        negativePrompt: preset.negativePrompt,
        isDefault: preset.isDefault,
        createdAt: existing?.createdAt ?? 0,
        updatedAt: existing?.updatedAt ?? 0,
      ),
    );
    return _mapImageStyle(saved);
  }

  @override
  Future<void> deleteImageStyle(String id) async {
    await client.deleteResource(sdk.ResourceKind.imageStylePreset, id);
    _rawImageStyles.remove(id);
  }

  @override
  Future<ImageStylePresetVm> importStylePresetJson(String json) async {
    final imported = await client.importStylePresetJson(json);
    return _mapImageStyle(imported);
  }

  ImageProfileVm _mapImageProfile(sdk.ImageProfile p) {
    _rawImages[p.id] = p;
    final nai = p.naiParams ?? const sdk.NaiSamplingParams();
    final comfy = p.comfyParams ?? const sdk.ComfyProfileParams();
    final oai = p.openaiParams ?? const sdk.OpenAiImageParams();
    final coverId = p.coverAssetId;
    return ImageProfileVm(
      id: p.id,
      name: p.name,
      backendType: _fromSdkBackend(p.backendType),
      connectionId: p.connectionId,
      baseUrl: p.baseUrl,
      promptMode: _fromSdkPromptMode(p.promptMode),
      llmPresetId: p.llmPresetId,
      defaultStylePresetId: p.defaultStylePresetId,
      defaultSize: _fromSdkSizePreset(p.defaultSize),
      width: p.width,
      height: p.height,
      coverAssetId: coverId,
      resolvedCover: coverId == null || coverId.isEmpty
          ? null
          : assetCache.providerFor(
              coverId,
              priority: AssetLoadPriority.low,
              cacheWidth: 240,
            ),
      naiParams: NaiSamplingParamsVm(
        model: _fromSdkNaiModel(nai.model),
        steps: nai.steps,
        scale: nai.scale.toDouble(),
        cfgRescale: nai.cfgRescale.toDouble(),
        sampler: _fromSdkNaiSampler(nai.sampler),
        noiseSchedule: _fromSdkNoiseSchedule(nai.noiseSchedule),
        useCharCaptions: nai.useCharCaptions,
        legacyUc: nai.legacyUc,
        varietyBoost: nai.varietyBoost,
        decrisper: nai.decrisper,
        seed: nai.seed,
        editStrength: nai.editStrength.toDouble(),
        editNoise: nai.editNoise.toDouble(),
      ),
      comfyParams: ComfyProfileParamsVm(workflowJson: comfy.workflowJson),
      openaiParams: OpenAiImageParamsVm(
        model: oai.model,
        apiMode: oai.apiMode == sdk.OpenAiImageApiMode.chat
            ? OpenAiImageApiModeVm.chat
            : OpenAiImageApiModeVm.images,
        sizeParam: switch (oai.sizeParam) {
          sdk.OpenAiImageSizeParam.size => OpenAiImageSizeParamVm.size,
          sdk.OpenAiImageSizeParam.aspectRatio =>
            OpenAiImageSizeParamVm.aspectRatio,
          sdk.OpenAiImageSizeParam.none => OpenAiImageSizeParamVm.none,
        },
        responseFormat: switch (oai.responseFormat) {
          sdk.OpenAiImageResponseFormat.auto =>
            OpenAiImageResponseFormatVm.auto,
          sdk.OpenAiImageResponseFormat.b64Json =>
            OpenAiImageResponseFormatVm.b64Json,
          sdk.OpenAiImageResponseFormat.url => OpenAiImageResponseFormatVm.url,
        },
        quality: oai.quality,
        extraBodyJson: oai.extraBodyJson,
      ),
      isDefault: p.isDefault,
    );
  }

  @override
  Future<List<ImageProfileVm>> listImageProfiles() async {
    final raw = await client.listImageProfiles(
      page: const sdk.Page(limit: 200),
    );
    _rawImages.clear();
    return raw.map(_mapImageProfile).toList(growable: false);
  }

  @override
  Future<ImageProfileVm> saveImageProfile(
    ImageProfileVm profile, {
    String? secretPlaintext,
  }) async {
    final existing = _rawImages[profile.id];
    final backendChanged =
        existing != null &&
        _fromSdkBackend(existing.backendType) != profile.backendType;
    final originChanged =
        existing != null &&
        hasEndpointOriginChanged(existing.baseUrl, profile.baseUrl);
    final preserveExistingSecret =
        existing != null && !backendChanged && !originChanged;
    final secretRef = await _storeSecretIfProvided(
      kind: 'image',
      existingRef: preserveExistingSecret ? existing.secretRef : null,
      idHint: profile.id.isNotEmpty
          ? profile.id
          : '${DateTime.now().millisecondsSinceEpoch}',
      plaintext: secretPlaintext,
    );
    final saved = await client.putImageProfile(
      sdk.ImageProfile(
        id: existing == null ? '' : existing.id,
        name: profile.name,
        backendType: _toSdkBackend(profile.backendType),
        connectionId: profile.connectionId?.trim().isEmpty == true
            ? null
            : profile.connectionId?.trim(),
        baseUrl: profile.baseUrl,
        secretRef: secretRef,
        promptMode: _toSdkPromptMode(profile.promptMode),
        llmPresetId: profile.llmPresetId?.trim().isEmpty == true
            ? null
            : profile.llmPresetId?.trim(),
        defaultStylePresetId:
            profile.defaultStylePresetId?.trim().isEmpty == true
            ? null
            : profile.defaultStylePresetId?.trim(),
        defaultSize: _toSdkSizePreset(profile.defaultSize),
        width: profile.effectiveWidth,
        height: profile.effectiveHeight,
        coverAssetId: profile.coverAssetId,
        naiParams: profile.backendType == ImageBackendKind.nai
            ? sdk.NaiSamplingParams(
                model: _toSdkNaiModel(profile.naiParams.model),
                steps: profile.naiParams.steps,
                scale: profile.naiParams.scale,
                cfgRescale: profile.naiParams.cfgRescale,
                sampler: _toSdkNaiSampler(profile.naiParams.sampler),
                noiseSchedule: _toSdkNoiseSchedule(
                  profile.naiParams.noiseSchedule,
                ),
                useCharCaptions: profile.naiParams.useCharCaptions,
                legacyUc: profile.naiParams.legacyUc,
                varietyBoost: profile.naiParams.varietyBoost,
                decrisper: profile.naiParams.decrisper,
                seed: profile.naiParams.seed,
                editStrength: profile.naiParams.editStrength,
                editNoise: profile.naiParams.editNoise,
              )
            : existing?.naiParams,
        comfyParams: profile.backendType == ImageBackendKind.comfyUi
            ? sdk.ComfyProfileParams(
                workflowJson: profile.comfyParams.workflowJson,
              )
            : existing?.comfyParams,
        openaiParams: profile.backendType == ImageBackendKind.openAi
            ? sdk.OpenAiImageParams(
                model: profile.openaiParams.model,
                apiMode:
                    profile.openaiParams.apiMode == OpenAiImageApiModeVm.chat
                    ? sdk.OpenAiImageApiMode.chat
                    : sdk.OpenAiImageApiMode.images,
                sizeParam: switch (profile.openaiParams.sizeParam) {
                  OpenAiImageSizeParamVm.size => sdk.OpenAiImageSizeParam.size,
                  OpenAiImageSizeParamVm.aspectRatio =>
                    sdk.OpenAiImageSizeParam.aspectRatio,
                  OpenAiImageSizeParamVm.none => sdk.OpenAiImageSizeParam.none,
                },
                responseFormat: switch (profile.openaiParams.responseFormat) {
                  OpenAiImageResponseFormatVm.auto =>
                    sdk.OpenAiImageResponseFormat.auto,
                  OpenAiImageResponseFormatVm.b64Json =>
                    sdk.OpenAiImageResponseFormat.b64Json,
                  OpenAiImageResponseFormatVm.url =>
                    sdk.OpenAiImageResponseFormat.url,
                },
                quality: profile.openaiParams.quality,
                extraBodyJson: profile.openaiParams.extraBodyJson,
              )
            : existing?.openaiParams,
        isDefault: profile.isDefault,
        createdAt: existing?.createdAt ?? 0,
        updatedAt: existing?.updatedAt ?? 0,
      ),
    );
    return _mapImageProfile(saved);
  }

  @override
  Future<void> deleteImageProfile(String id) async {
    await client.deleteResource(sdk.ResourceKind.imageProfile, id);
    _rawImages.remove(id);
  }

  @override
  Future<ImageProfileVm> bindAssetToProfileCover({
    required String assetId,
    required String profileId,
  }) async {
    final updated = await client.bindAssetToProfileCover(assetId, profileId);
    return _mapImageProfile(updated);
  }

  TtsProfileVm _mapTtsProfile(sdk.TtsProfile p) {
    _rawTts[p.id] = p;
    final hasSecret = p.secretRef != null && p.secretRef!.isNotEmpty;
    final oai = p.openaiParams ?? const sdk.OpenAiTtsParams();
    final fish = p.fishAudioParams ?? const sdk.FishAudioParams();
    final mimo = p.mimoParams ?? const sdk.MimoParams();
    final mm = p.minimaxParams ?? const sdk.MiniMaxParams();
    final sov = p.gptsovitsParams ?? const sdk.GptSovitsParams();
    return TtsProfileVm(
      id: p.id,
      name: p.name,
      providerKind: _fromSdkTtsProvider(p.providerKind),
      baseUrl: p.baseUrl,
      model: p.model,
      voiceId: p.voiceId,
      narratorVoiceId: p.narratorVoiceId,
      format: _fromSdkAudioFormat(p.format),
      speed: p.speed.toDouble(),
      volume: (p.volume ?? 1.0).toDouble(),
      instructions: p.instructions,
      hasSecret: hasSecret,
      secretMask: hasSecret ? '系统凭据已存' : '',
      isDefault: p.isDefault,
      openaiParams: OpenAiTtsParamsVm(
        model: oai.model,
        instructions: oai.instructions,
        extraBodyJson: oai.extraBodyJson,
      ),
      fishAudioParams: FishAudioParamsVm(
        model: switch (fish.model) {
          sdk.FishAudioModel.s3ProFree => FishAudioModelVm.s3ProFree,
          sdk.FishAudioModel.s3Pro => FishAudioModelVm.s3Pro,
          sdk.FishAudioModel.drama3 => FishAudioModelVm.drama3,
        },
        latency: fish.latency == sdk.FishAudioLatency.balanced
            ? FishAudioLatencyVm.balanced
            : FishAudioLatencyVm.normal,
        normalize: fish.normalize,
        emotionTags: fish.emotionTags,
      ),
      mimoParams: MimoParamsVm(
        model: mimo.model == sdk.MimoModel.mimoV25TtsVoicedesign
            ? MimoModelVm.mimoV25TtsVoicedesign
            : MimoModelVm.mimoV25Tts,
        styleInstruction: mimo.styleInstruction,
        emotionTags: mimo.emotionTags,
      ),
      minimaxParams: MiniMaxParamsVm(
        groupId: mm.groupId,
        model: mm.model,
        sampleRate: mm.sampleRate,
        bitrate: mm.bitrate,
        languageBoost: mm.languageBoost,
      ),
      gptsovitsParams: GptSovitsParamsVm(
        textLang: sov.textLang,
        promptLang: sov.promptLang,
        refAudioPath: sov.refAudioPath,
        promptText: sov.promptText,
        topK: sov.topK,
        topP: sov.topP.toDouble(),
        temperature: sov.temperature.toDouble(),
        textSplitMethod: sov.textSplitMethod,
      ),
    );
  }

  @override
  Future<List<TtsProfileVm>> listTtsProfiles() async {
    final raw = await client.listTtsProfiles(page: const sdk.Page(limit: 200));
    _rawTts.clear();
    return raw.map(_mapTtsProfile).toList(growable: false);
  }

  @override
  Future<TtsProfileVm> saveTtsProfile(
    TtsProfileVm profile, {
    String? secretPlaintext,
  }) async {
    final existing = _rawTts[profile.id];
    final providerChanged =
        existing != null &&
        _fromSdkTtsProvider(existing.providerKind) != profile.providerKind;
    final originChanged =
        existing != null &&
        hasEndpointOriginChanged(existing.baseUrl, profile.baseUrl);
    final preserveExistingSecret =
        existing != null &&
        !providerChanged &&
        !originChanged &&
        profile.hasSecret;
    final secretRef = await _storeSecretIfProvided(
      kind: 'tts',
      existingRef: preserveExistingSecret ? existing.secretRef : null,
      idHint: profile.id.isNotEmpty
          ? profile.id
          : '${DateTime.now().millisecondsSinceEpoch}',
      plaintext: secretPlaintext,
    );
    final saved = await client.putTtsProfile(
      sdk.TtsProfile(
        id: existing == null ? '' : existing.id,
        name: profile.name,
        providerKind: _toSdkTtsProvider(profile.providerKind),
        baseUrl: profile.baseUrl,
        model: profile.model,
        voiceId: profile.voiceId,
        narratorVoiceId: profile.narratorVoiceId?.trim().isEmpty == true
            ? null
            : profile.narratorVoiceId?.trim(),
        format: _toSdkAudioFormat(profile.format),
        speed: profile.speed,
        volume: profile.volume,
        instructions: profile.instructions,
        secretRef: secretRef,
        isDefault: profile.isDefault,
        reference: existing?.reference,
        emotionReferences: existing?.emotionReferences ?? const {},
        openaiParams: profile.providerKind == TtsProviderKindVm.openAi
            ? sdk.OpenAiTtsParams(
                model: profile.openaiParams.model,
                instructions: profile.openaiParams.instructions,
                extraBodyJson: profile.openaiParams.extraBodyJson,
              )
            : existing?.openaiParams,
        fishAudioParams: profile.providerKind == TtsProviderKindVm.fishAudio
            ? sdk.FishAudioParams(
                model: switch (profile.fishAudioParams.model) {
                  FishAudioModelVm.s3ProFree => sdk.FishAudioModel.s3ProFree,
                  FishAudioModelVm.s3Pro => sdk.FishAudioModel.s3Pro,
                  FishAudioModelVm.drama3 => sdk.FishAudioModel.drama3,
                },
                latency:
                    profile.fishAudioParams.latency ==
                        FishAudioLatencyVm.balanced
                    ? sdk.FishAudioLatency.balanced
                    : sdk.FishAudioLatency.normal,
                normalize: profile.fishAudioParams.normalize,
                emotionTags: profile.fishAudioParams.emotionTags,
              )
            : existing?.fishAudioParams,
        mimoParams: profile.providerKind == TtsProviderKindVm.miMo
            ? sdk.MimoParams(
                model:
                    profile.mimoParams.model ==
                        MimoModelVm.mimoV25TtsVoicedesign
                    ? sdk.MimoModel.mimoV25TtsVoicedesign
                    : sdk.MimoModel.mimoV25Tts,
                styleInstruction: profile.mimoParams.styleInstruction,
                emotionTags: profile.mimoParams.emotionTags,
              )
            : existing?.mimoParams,
        minimaxParams: profile.providerKind == TtsProviderKindVm.miniMax
            ? sdk.MiniMaxParams(
                groupId: profile.minimaxParams.groupId,
                model: profile.minimaxParams.model,
                sampleRate: profile.minimaxParams.sampleRate,
                bitrate: profile.minimaxParams.bitrate,
                languageBoost: profile.minimaxParams.languageBoost,
              )
            : existing?.minimaxParams,
        gptsovitsParams: profile.providerKind == TtsProviderKindVm.gptSovits
            ? sdk.GptSovitsParams(
                textLang: profile.gptsovitsParams.textLang,
                promptLang: profile.gptsovitsParams.promptLang,
                refAudioPath: profile.gptsovitsParams.refAudioPath,
                promptText: profile.gptsovitsParams.promptText,
                topK: profile.gptsovitsParams.topK,
                topP: profile.gptsovitsParams.topP,
                temperature: profile.gptsovitsParams.temperature,
                textSplitMethod: profile.gptsovitsParams.textSplitMethod,
              )
            : existing?.gptsovitsParams,
        createdAt: existing?.createdAt ?? 0,
        updatedAt: existing?.updatedAt ?? 0,
      ),
    );
    return _mapTtsProfile(saved);
  }

  @override
  Future<void> deleteTtsProfile(String id) async {
    await client.deleteResource(sdk.ResourceKind.ttsProfile, id);
    _rawTts.remove(id);
  }

  @override
  Future<MediaSettingsVm> loadMediaSettings() async {
    final s = await client.getMediaSettings();
    return MediaSettingsVm(
      contextPreviousMessages: s.contextPreviousMessages,
      autoSelectMaxSentences: s.autoSelectMaxSentences,
      autoGenerateAfterPrompt: s.autoGenerateAfterPrompt,
      imageRequestIntervalSec: s.imageRequestIntervalSec.toDouble(),
      ttsScriptMode: s.ttsScriptMode == sdk.TtsScriptMode.director
          ? TtsScriptModeVm.director
          : TtsScriptModeVm.rule,
      ttsAutoContinueNextFloor: s.ttsAutoContinueNextFloor,
      ttsPlaybackRate: s.ttsPlaybackRate.toDouble(),
      ttsDirectorExtraRules: s.ttsDirectorExtraRules,
    );
  }

  @override
  Future<MediaSettingsVm> saveMediaSettings(MediaSettingsVm settings) async {
    final saved = await client.putMediaSettings(
      sdk.MediaSettings(
        contextPreviousMessages: settings.contextPreviousMessages,
        autoSelectMaxSentences: settings.autoSelectMaxSentences,
        autoGenerateAfterPrompt: settings.autoGenerateAfterPrompt,
        imageRequestIntervalSec: settings.imageRequestIntervalSec,
        ttsScriptMode: settings.ttsScriptMode == TtsScriptModeVm.director
            ? sdk.TtsScriptMode.director
            : sdk.TtsScriptMode.rule,
        ttsAutoContinueNextFloor: settings.ttsAutoContinueNextFloor,
        ttsPlaybackRate: settings.ttsPlaybackRate,
        ttsDirectorExtraRules: settings.ttsDirectorExtraRules,
      ),
    );
    return MediaSettingsVm(
      contextPreviousMessages: saved.contextPreviousMessages,
      autoSelectMaxSentences: saved.autoSelectMaxSentences,
      autoGenerateAfterPrompt: saved.autoGenerateAfterPrompt,
      imageRequestIntervalSec: saved.imageRequestIntervalSec.toDouble(),
      ttsScriptMode: saved.ttsScriptMode == sdk.TtsScriptMode.director
          ? TtsScriptModeVm.director
          : TtsScriptModeVm.rule,
      ttsAutoContinueNextFloor: saved.ttsAutoContinueNextFloor,
      ttsPlaybackRate: saved.ttsPlaybackRate.toDouble(),
      ttsDirectorExtraRules: saved.ttsDirectorExtraRules,
    );
  }

  static bool _sameDirectorNotes(
    List<sdk.DirectorNote> a,
    List<sdk.DirectorNote> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].text != b[i].text ||
          a[i].enabled != b[i].enabled) {
        return false;
      }
    }
    return true;
  }

  @override
  Future<NarrativePolicyVm> loadNarrativePolicy() async {
    final (app, recall) = await (
      client.appSettings(),
      client.recallSettings(),
    ).wait;
    _settings = app;
    return _localNarrativeDefaults = NarrativePolicyVm(
      defaultEpistemicStrict:
          _localNarrativeDefaults?.defaultEpistemicStrict ?? true,
      enableSilentHistorian: app.enableHistorian,
      enableDirector: app.enableDirector,
      directorNotes: List<sdk.DirectorNote>.unmodifiable(app.directorNotes),
      enableAgentTools: app.enableAgentTools,
      enableIllustrations: app.enableIllustrations,
      enableVoice: app.enableVoice,
      enableEmbeddingRecall: recall.enableEmbedding,
      enableRerank: recall.enableRerank,
      modelBindings: Map<String, String>.unmodifiable(app.modelBindings),
    );
  }

  @override
  Future<NarrativePolicyVm> saveNarrativePolicy(
    NarrativePolicyVm policy,
  ) async {
    final current = _localNarrativeDefaults ?? await loadNarrativePolicy();
    if (current.enableSilentHistorian != policy.enableSilentHistorian ||
        current.enableDirector != policy.enableDirector ||
        !_sameDirectorNotes(current.directorNotes, policy.directorNotes) ||
        current.enableAgentTools != policy.enableAgentTools ||
        current.enableIllustrations != policy.enableIllustrations ||
        current.enableVoice != policy.enableVoice) {
      await _updateSettings({
        'enableHistorian': policy.enableSilentHistorian,
        'enableDirector': policy.enableDirector,
        'directorNotes': policy.directorNotes
            .map((n) => n.toJson())
            .toList(growable: false),
        'enableAgentTools': policy.enableAgentTools,
        'enableIllustrations': policy.enableIllustrations,
        'enableVoice': policy.enableVoice,
      });
    }
    if (current.enableEmbeddingRecall != policy.enableEmbeddingRecall ||
        current.enableRerank != policy.enableRerank) {
      await client.putRecallSettings(
        sdk.RecallSettings(
          enableEmbedding: policy.enableEmbeddingRecall,
          enableRerank: policy.enableRerank,
        ),
      );
    }
    return _localNarrativeDefaults = policy.copyWith(
      directorNotes: List<sdk.DirectorNote>.unmodifiable(_settings.directorNotes),
      modelBindings: Map<String, String>.unmodifiable(_settings.modelBindings),
    );
  }

  @override
  Future<Map<String, String>> setModelBinding(
    String slotKey,
    String? profileId,
  ) async {
    final cleaned = profileId?.trim() ?? '';
    final saved = await _mutateSettings((current) {
      final nextBindings = Map<String, String>.from(current.modelBindings);
      if (cleaned.isEmpty) {
        nextBindings.remove(slotKey);
      } else {
        nextBindings[slotKey] = cleaned;
      }
      return sdk.AppSettings.fromJson({
        ...current.toJson(),
        'modelBindings': nextBindings,
      });
    });
    final bindings = Map<String, String>.unmodifiable(saved.modelBindings);
    if (_localNarrativeDefaults != null) {
      _localNarrativeDefaults = _localNarrativeDefaults!.copyWith(
        modelBindings: bindings,
      );
    }
    return bindings;
  }

  @override
  Future<ReadingAppearanceVm> loadAppearance() async {
    final raw = await client.appSettings();
    _settings = raw;
    final themeStr = raw.theme.toLowerCase();
    final values = themeStr.split(':');
    double option(String key, double fallback) {
      final part = values.where((v) => v.startsWith('$key=')).firstOrNull;
      final value = double.tryParse(part?.split('=').last ?? '');
      return value != null && value.isFinite ? value : fallback;
    }

    final isDark = themeStr.contains('dark');
    final useSerif = !themeStr.contains('sans');
    final hideStatusBar = themeStr.contains('hide_status_bar');
    final scale = (raw.fontSize ?? 1.0).toDouble().clamp(0.92, 1.12);
    return ReadingAppearanceVm(
      isDark: isDark,
      useSerif: useSerif,
      fontScale: scale,
      lineHeight: option('lh', 1.85).clamp(1.4, 2.4),
      lineWidth: option('lw', 700).clamp(480, 960),
      reduceMotion: raw.reduceMotion,
      hideStatusBar: hideStatusBar,
    );
  }

  Future<void> _settingsWrite = Future.value();
  Future<sdk.AppSettings> _mutateSettings(
    sdk.AppSettings Function(sdk.AppSettings current) mutate,
  ) {
    final write = _settingsWrite.then((_) async {
      final current = await client.appSettings();
      final saved = await client.putAppSettings(mutate(current));
      _settings = saved;
      return saved;
    });
    _settingsWrite = write.then((_) {}, onError: (_) {});
    return write;
  }

  Future<void> _updateSettings(Map<String, Object?> changes) => _mutateSettings(
    (current) => sdk.AppSettings.fromJson({...current.toJson(), ...changes}),
  );

  @override
  Future<void> setSafeMode(bool value) async {
    await _updateSettings({'safeMode': value});
    if (_recovery) {
      _recovery = false;
      if (await _startupFile.exists()) await _startupFile.delete();
    }
  }

  @override
  Future<ReadingAppearanceVm> saveAppearance(
    ReadingAppearanceVm appearance,
  ) async {
    final theme =
        '''${appearance.isDark ? 'dark' : 'light'}:${appearance.useSerif ? 'serif' : 'sans'}${appearance.hideStatusBar ? ':hide_status_bar' : ''}:lh=${appearance.lineHeight}:lw=${appearance.lineWidth}''';
    await _updateSettings({
      'theme': theme,
      'fontSize': appearance.fontScale,
      'reduceMotion': appearance.reduceMotion,
    });
    return appearance;
  }

  @override
  Future<StorageStatsVm> loadStorageStats() async {
    final stats = await client.storageStats();
    final media = await client.listMediaLibrary(
      page: const sdk.Page(limit: 500),
    );
    return StorageStatsVm(
      topConsumers: stats.topConsumers,
      storyKnowledgeBytes: stats.storyBytes + stats.databaseBytes,
      imageBytes: stats.imageBytes,
      audioBytes: stats.audioBytes,
      reclaimableCacheBytes: stats.reclaimableBytes,
      mediaCount: media.length,
      unreferencedAssetCount: stats.reclaimableBytes > 0 ? 1 : 0,
    );
  }

  @override
  Future<StorageStatsVm> runSafeGc() async {
    await client.garbageCollectAssets();
    return loadStorageStats();
  }

  @override
  Future<RemoteMediaCacheStats> loadRemoteMediaCacheStats() =>
      client.remoteMediaCacheStats();

  @override
  Future<RemoteMediaCacheStats> clearRemoteMediaCache() =>
      client.clearRemoteMediaCache();

  @override
  Future<String> createLocalBackup({
    required bool encrypted,
    String? passphrase,
    String? outputPath,
  }) async {
    final backupDir = Directory(p.join(p.dirname(databasePath), 'backups'));
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }
    final ts = DateTime.now().millisecondsSinceEpoch;
    final path =
        outputPath ??
        p.join(
          backupDir.path,
          encrypted
              ? 'velaria-full-$ts.vela.enc'
              : 'velaria-snapshot-$ts.sqlite',
        );
    await client.backup(
      path,
      passphrase: encrypted ? passphrase : null,
      includeSecrets: encrypted,
    );
    return path;
  }

  @override
  Future<void> restoreLocalBackup(String path, {String? passphrase}) async {
    await client.restore(path, passphrase: passphrase);
    assetCache.evictAll();
    _uiBundleHtmlCache.clear();
  }

  @override
  Future<WebDavConfigVm> loadWebDavConfig({
    bool includeSnapshots = true,
  }) async {
    final profiles = await client.listWebDavProfiles(
      page: const sdk.Page(limit: 20),
    );
    if (profiles.isEmpty) {
      _activeWebDav = null;
      return const WebDavConfigVm(
        enabled: false,
        serverUrl: '',
        username: '',
        remotePath: '/VelariaBackups',
      );
    }
    final profile = profiles.first;
    _activeWebDav = profile;
    List<WebDavSnapshotVm> snapshots = const <WebDavSnapshotVm>[];
    if (includeSnapshots) {
      try {
        final rawSnaps = await client.listWebDavBackups(profile.id);
        snapshots = rawSnaps
            .map(
              (b) => WebDavSnapshotVm(
                id: b.name,
                filename: b.name,
                sizeBytes: b.size,
                createdAtLabel: b.modified.isNotEmpty ? b.modified : '云端快照',
                encrypted: b.encrypted,
              ),
            )
            .toList(growable: false);
      } catch (_) {}
    }

    return WebDavConfigVm(
      enabled: true,
      serverUrl: profile.baseUrl,
      username: profile.username,
      remotePath: profile.remoteDir,
      hasPassword: profile.secretRef.isNotEmpty,
      lastBackupLabel: snapshots.isNotEmpty
          ? snapshots.first.createdAtLabel
          : '已配置',
      snapshots: snapshots,
    );
  }

  @override
  Future<WebDavConfigVm> saveWebDavConfig(
    WebDavConfigVm config, {
    String? passwordPlaintext,
  }) async {
    final existing = _activeWebDav;
    final secretRef = await _storeSecretIfProvided(
      kind: 'webdav',
      existingRef: existing?.secretRef,
      idHint: existing?.id.isNotEmpty == true ? existing!.id : 'primary',
      plaintext: passwordPlaintext,
    );
    final saved = await client.putWebDav(
      sdk.WebDavProfile(
        id: existing?.id ?? '',
        name: existing?.name.isNotEmpty == true ? existing!.name : '默认 WebDAV',
        baseUrl: config.serverUrl,
        username: config.username,
        remoteDir: config.remotePath,
        secretRef: secretRef ?? '',
      ),
    );
    _activeWebDav = saved;
    return loadWebDavConfig();
  }

  @override
  Future<bool> testWebDav() async {
    final profile = _activeWebDav;
    if (profile == null) return false;
    return client.testWebDav(profile.id);
  }

  @override
  Future<WebDavConfigVm> uploadWebDavSnapshot({
    required bool encrypted,
    String? passphrase,
  }) async {
    final profile = _activeWebDav;
    if (profile == null) {
      throw const sdk.ApiFailure(
        sdk.ApiError(code: 'webdav.missing', message: '请先保存 WebDAV 配置。'),
      );
    }
    await client.uploadWebDavBackup(
      profile.id,
      passphrase: encrypted ? passphrase : null,
      includeSecrets: encrypted,
    );
    return loadWebDavConfig();
  }

  @override
  Future<String> restoreWebDavSnapshot(
    String snapshotId, {
    String? passphrase,
  }) async {
    final profile = _activeWebDav;
    if (profile == null) {
      throw const sdk.ApiFailure(
        sdk.ApiError(code: 'webdav.missing', message: '请先配置 WebDAV。'),
      );
    }
    await client.restoreWebDavBackup(
      profile.id,
      snapshotId,
      passphrase: passphrase,
    );
    assetCache.evictAll();
    _uiBundleHtmlCache.clear();
    return '已从云端快照「$snapshotId」恢复完成';
  }

  @override
  Future<WebDavConfigVm> deleteWebDavSnapshot(String snapshotId) async {
    final profile = _activeWebDav;
    if (profile == null) return loadWebDavConfig();
    await client.deleteWebDavBackup(profile.id, snapshotId);
    return loadWebDavConfig();
  }

  // ---- 开发者诊断环 ----

  static sdk.DevLogCategory _toSdkLogCategory(DevLogCategoryVm c) =>
      switch (c) {
        DevLogCategoryVm.llm => sdk.DevLogCategory.llm,
        DevLogCategoryVm.agentTool => sdk.DevLogCategory.agentTool,
        DevLogCategoryVm.cognition => sdk.DevLogCategory.cognition,
        DevLogCategoryVm.media => sdk.DevLogCategory.media,
        DevLogCategoryVm.backup => sdk.DevLogCategory.backup,
        DevLogCategoryVm.system => sdk.DevLogCategory.system,
      };

  static DevLogCategoryVm _fromSdkLogCategory(sdk.DevLogCategory c) =>
      switch (c) {
        sdk.DevLogCategory.llm => DevLogCategoryVm.llm,
        sdk.DevLogCategory.agentTool => DevLogCategoryVm.agentTool,
        sdk.DevLogCategory.cognition => DevLogCategoryVm.cognition,
        sdk.DevLogCategory.media => DevLogCategoryVm.media,
        sdk.DevLogCategory.backup => DevLogCategoryVm.backup,
        sdk.DevLogCategory.system => DevLogCategoryVm.system,
      };

  static sdk.DevLogLevel _toSdkLogLevel(DevLogLevelVm l) => switch (l) {
    DevLogLevelVm.info => sdk.DevLogLevel.info,
    DevLogLevelVm.warn => sdk.DevLogLevel.warn,
    DevLogLevelVm.error => sdk.DevLogLevel.error,
  };

  static DevLogLevelVm _fromSdkLogLevel(sdk.DevLogLevel l) => switch (l) {
    sdk.DevLogLevel.info => DevLogLevelVm.info,
    sdk.DevLogLevel.warn => DevLogLevelVm.warn,
    sdk.DevLogLevel.error => DevLogLevelVm.error,
  };

  @override
  Future<List<DevLogEntryVm>> listDevLogs({
    DevLogCategoryVm? category,
    DevLogLevelVm? level,
    String? traceId,
    String? search,
    int? limit,
  }) async {
    final raw = await client.listDevLogs(
      category: category == null ? null : _toSdkLogCategory(category),
      level: level == null ? null : _toSdkLogLevel(level),
      traceId: traceId?.trim().isEmpty == true ? null : traceId?.trim(),
      search: search?.trim().isEmpty == true ? null : search?.trim(),
      limit: limit,
    );
    return raw
        .map(
          (e) => DevLogEntryVm(
            id: e.id,
            timestampMs: e.timestampMs,
            category: _fromSdkLogCategory(e.category),
            level: _fromSdkLogLevel(e.level),
            traceId: e.traceId,
            summary: e.summary,
            details: e.details,
            durationMs: e.durationMs,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<void> clearDevLogs() => client.clearDevLogs();

  // ---- Wave 6B：开放界面扩展包、通用 JSON 分发桥与本地生命周期 Hook ----

  @override
  Future<List<PluginGroup>> listPlugins() => client.listPlugins();
  @override
  Future<PluginPackagePreview> inspectPluginPackage(String path) =>
      client.inspectPluginPackage(path);
  @override
  Future<PackageExportResult> exportPluginPackage(
    String pluginId, {
    required String outputPath,
  }) => client.exportPluginPackage(pluginId, outputPath: outputPath);
  @override
  Future<PluginGroup> importPluginPackage(String path) =>
      client.importPluginPackage(path);
  @override
  Future<void> togglePlugin(String pluginId, bool enabled) =>
      client.togglePlugin(pluginId, enabled);
  @override
  Future<void> uninstallPlugin(String pluginId, {bool clearKv = false}) =>
      client.uninstallPlugin(pluginId, clearKv: clearKv);
  @override
  Future<PluginUpdatePreview> checkPluginUpdate(String pluginId) =>
      client.checkPluginUpdate(pluginId);
  @override
  Future<PluginGroup> applyPluginUpdate(String pluginId, String stagedToken) =>
      client.applyPluginUpdate(pluginId, stagedToken);
  @override
  Future<void> cancelPluginUpdate(String pluginId, String stagedToken) =>
      client.cancelPluginUpdate(pluginId, stagedToken);
  @override
  Future<PluginGroup> reloadPluginFromDir(
    String? pluginId,
    String dir, {
    bool replaceExisting = false,
  }) => client.reloadPluginFromDir(
    pluginId,
    dir,
    replaceExisting: replaceExisting,
  );

  Future<List<T>> _allPluginParts<T>(
    Future<List<T>> Function({required sdk.Page page}) fetch,
  ) async {
    const limit = 200;
    final result = <T>[];
    while (true) {
      final items = await fetch(
        page: sdk.Page(limit: limit, offset: result.length),
      );
      result.addAll(items);
      if (items.length < limit) return result;
    }
  }

  static sdk.ExtensionSlot _toSdkExtensionSlot(ExtensionSlotVm s) =>
      switch (s) {
        ExtensionSlotVm.sidebarPage => sdk.ExtensionSlot.sidebarPage,
        ExtensionSlotVm.stagePanel => sdk.ExtensionSlot.stagePanel,
      };

  static ExtensionSlotVm _fromSdkExtensionSlot(sdk.ExtensionSlot s) =>
      switch (s) {
        sdk.ExtensionSlot.sidebarPage => ExtensionSlotVm.sidebarPage,
        sdk.ExtensionSlot.stagePanel => ExtensionSlotVm.stagePanel,
      };

  ExtensionPackVm _mapExtension(sdk.ExtensionPack e) {
    _rawExtensions[e.id] = e;
    return ExtensionPackVm(
      assetIds: e.assetIds,
      modelSlots: e.modelSlots,
      id: e.id,
      pluginId: e.pluginId,
      name: e.name,
      version: e.version,
      updatedAt: e.updatedAt,
      author: e.author,
      description: e.description,
      slot: _fromSdkExtensionSlot(e.slot),
      enabled: e.enabled,
      entryHtml: e.entryHtml,
    );
  }

  @visibleForTesting
  static sdk.ExtensionPack buildSdkExtensionPack(
    ExtensionPackVm extension, {
    sdk.ExtensionPack? existing,
  }) => sdk.ExtensionPack(
    id: existing == null ? '' : existing.id,
    pluginId: existing?.pluginId ?? extension.pluginId,
    assetIds: existing?.assetIds ?? extension.assetIds,
    quickActions: existing?.quickActions ?? const [],
    modelSlots: extension.modelSlots.isNotEmpty
        ? extension.modelSlots
        : (existing?.modelSlots ?? const []),
    updateUrl: existing?.updateUrl,
    devDir: existing?.devDir,
    name: extension.name.trim(),
    version: extension.version.trim(),
    author: extension.author.trim(),
    description: extension.description.trim(),
    slot: _toSdkExtensionSlot(extension.slot),
    enabled: extension.enabled,
    entryHtml: extension.entryHtml,
    createdAt: existing?.createdAt ?? 0,
  );

  @override
  Future<List<ExtensionPackVm>> listExtensions() async {
    final list = await _allPluginParts(client.listExtensions);
    _rawExtensions.clear();
    return list.map(_mapExtension).toList(growable: false);
  }

  @override
  Future<ExtensionPackVm> saveExtension(ExtensionPackVm extension) async {
    final existing = _rawExtensions[extension.id];
    final saved = await client.putExtension(
      buildSdkExtensionPack(extension, existing: existing),
    );
    return _mapExtension(saved);
  }

  @override
  Future<void> deleteExtension(String id) async {
    await client.deleteResource(sdk.ResourceKind.extensionPack, id);
    _rawExtensions.remove(id);
  }

  @override
  Future<Object?> dispatchRawRequest(Map<String, Object?> request) async {
    checkExtensionRequest(safeMode, request);
    final parsed = sdk.Request.fromJson(request);
    if (parsed is sdk.RequestCommand &&
        parsed.command is sdk.CommandPutAppSettings) {
      // 从原始请求取增量，避免 SDK 解码时为缺省字段填入默认值。
      final changes = (request['command'] as Map)['value'] as Map;
      await _updateSettings(changes.cast<String, Object?>());
      _localNarrativeDefaults = _localNarrativeDefaults?.copyWith(
        enableSilentHistorian: _settings.enableHistorian,
        enableDirector: _settings.enableDirector,
        directorNotes: List<sdk.DirectorNote>.unmodifiable(
          _settings.directorNotes,
        ),
        enableAgentTools: _settings.enableAgentTools,
        enableIllustrations: _settings.enableIllustrations,
        enableVoice: _settings.enableVoice,
      );
      _bgController.add(const GatewayBackgroundEvent(kind: 'settings_changed'));
      return _settings.toJson();
    }
    if (parsed case sdk.RequestCommand(
      command: sdk.CommandPutRecallSettings(:final value),
    )) {
      final saved = await client.putRecallSettings(value);
      _localNarrativeDefaults = _localNarrativeDefaults?.copyWith(
        enableEmbeddingRecall: saved.enableEmbedding,
        enableRerank: saved.enableRerank,
      );
      _bgController.add(const GatewayBackgroundEvent(kind: 'settings_changed'));
      return saved.toJson();
    }
    return client.dispatch(parsed);
  }

  @override
  Future<List<ChangeLog>> listChangeLogs({int? limit}) =>
      client.listChangeLogs(limit: limit);
  @override
  Future<void> undoChangeLog(String id, {bool force = false}) =>
      client.undoChangeLog(id, force: force);
  @override
  Future<LanSyncHostStatus> startLanSyncHost({String? deviceName, int? port}) =>
      client.startLanSyncHost(deviceName: deviceName, port: port);
  @override
  Future<void> stopLanSyncHost() => client.stopLanSyncHost();
  @override
  Future<LanSyncHostStatus> getLanSyncStatus() => client.getLanSyncStatus();
  @override
  Future<List<LanSyncPeer>> discoverLanSyncPeers({int? timeoutMs}) =>
      client.discoverLanSyncPeers(timeoutMs: timeoutMs);
  @override
  Future<LanSyncSummary> runLanSync({
    required String address,
    required String pairingCode,
    required LanSyncDirection direction,
  }) => client.runLanSync(
    address: address,
    pairingCode: pairingCode,
    direction: direction,
  );

  LifecycleHookVm _mapHook(sdk.LifecycleHook h) {
    _rawHooks[h.id] = h;
    return LifecycleHookVm(
      id: h.id,
      pluginId: h.pluginId,
      order: h.order,
      name: h.name,
      event: HookEventVm.values.byName(h.event.name),
      transport: HookTransportVm.values.byName(h.transport.name),
      script: h.script,
      command: h.command,
      args: List<String>.unmodifiable(h.args),
      url: h.url,
      enabled: h.enabled,
      timeoutMs: h.timeoutMs == 0 ? 5000 : h.timeoutMs,
    );
  }

  @override
  Future<List<LifecycleHookVm>> listLifecycleHooks() async {
    final list = await _allPluginParts(client.listLifecycleHooks);
    _rawHooks.clear();
    return list.map(_mapHook).toList(growable: false);
  }

  @override
  Future<LifecycleHookVm> saveLifecycleHook(LifecycleHookVm hook) async {
    final existing = _rawHooks[hook.id];
    final saved = await client.putLifecycleHook(
      sdk.LifecycleHook(
        id: existing == null ? '' : existing.id,
        pluginId: hook.pluginId,
        order: hook.order,
        name: hook.name.trim(),
        event: sdk.HookEvent.fromJson(hook.event.wireValue),
        transport: sdk.HookTransport.fromJson(hook.transport.wireValue),
        script: hook.script,
        command: hook.command.trim(),
        args: List<String>.from(hook.args),
        url: hook.url.trim(),
        enabled: hook.enabled,
        timeoutMs: hook.timeoutMs,
        createdAt: existing?.createdAt ?? 0,
      ),
    );
    return _mapHook(saved);
  }

  @override
  Future<void> deleteLifecycleHook(String id) async {
    await client.deleteResource(sdk.ResourceKind.lifecycleHook, id);
    _rawHooks.remove(id);
  }
}
