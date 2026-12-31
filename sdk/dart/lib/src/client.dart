import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

import 'models.dart';
import 'native/bridge.dart';
import 'native/frb_generated.dart';

typedef _Json = Map<String, Object?>;
typedef _Read<T> = T Function(_Json);

final class ApiFailure implements Exception {
  const ApiFailure(this.error);
  final ApiError error;
  @override
  String toString() => error.message;
}

const _closed = ApiFailure(
  ApiError(code: 'connection.closed', message: '当前连接已关闭。'),
);
ApiFailure _nativeFailure(String encoded) =>
    ApiFailure(ApiError.fromJson(jsonDecode(encoded) as _Json));

Object? _parse(String encoded) {
  final envelope = jsonDecode(encoded) as _Json;
  final error = envelope['error'];
  if (error != null) throw ApiFailure(ApiError.fromJson(error as _Json));
  if (!envelope.containsKey('result')) throw const FormatException('无效的本机响应');
  return envelope['result'];
}

Future<Object?> _decode(String encoded) async {
  if (encoded.length < 65536) return _parse(encoded);
  return Isolate.run(() => _parse(encoded));
}

final class NativeClient {
  NativeClient._(this._core);
  final NativeCore _core;
  static Future<void>? _loading;
  static String? _identity;
  late final ConnectionInfo connection;
  Future<void>? _closing;
  bool get isClosed => _closing != null;

  static Future<NativeClient> open({
    required String databasePath,
    String? libraryPath,
  }) async {
    final path =
        libraryPath ??
        Platform.environment['VELARIA_NATIVE_LIBRARY'] ??
        (Platform.isWindows ? 'native_adapter.dll' : 'libnative_adapter.so');
    final file = File(path);
    final identity = await file.exists()
        ? await file.resolveSymbolicLinks()
        : path;
    if (_identity != null && _identity != identity) {
      throw const ApiFailure(
        ApiError(code: 'native.library_in_use', message: '本机库已经加载，切换前请重启应用。'),
      );
    }
    _identity = identity;
    _loading ??=
        Future.sync(
          () => RustLib.init(externalLibrary: ExternalLibrary.open(path)),
        ).catchError((Object error) {
          _loading = null;
          _identity = null;
          throw ApiFailure(
            ApiError(
              code: 'native.unavailable',
              message: '无法加载本机库。',
              details: error.toString(),
            ),
          );
        });
    await _loading;
    final NativeCore core;
    try {
      core = await NativeCore.open(databasePath: databasePath);
    } on String catch (error) {
      throw _nativeFailure(error);
    }
    final client = NativeClient._(core);
    try {
      client.connection = await client.status();
      return client;
    } catch (_) {
      await client.close();
      rethrow;
    }
  }

  Future<void> close() => _closing ??= _core.close();

  /// Velaria.dispatch excludes host packages, remote media and private scenario storage.
  /// Host callers use the typed methods, [command] or [query].
  Future<Object?> dispatch(Request request) async {
    if (request
        case RequestQuery(
              query: QueryListScenarioKv() ||
                  QueryRemoteMediaCacheStats() ||
                  QueryInspectScenarioPackage() ||
                  QueryInspectPluginPackage(),
            ) ||
            RequestCommand(
              command: CommandCommitScenarioState() ||
                  CommandResolveScenarioRemoteMedia() ||
                  CommandClearRemoteMediaCache() ||
                  CommandSendMessage(scenarioKvPatch: [_, ...]) ||
                  CommandImportScenarioPackage() ||
                  CommandExportScenarioPackage() ||
                  CommandImportPluginPackage() ||
                  CommandExportPluginPackage() ||
                  CommandReloadPluginFromDir() ||
                  CommandCheckPluginUpdate() ||
                  CommandApplyPluginUpdate() ||
                  CommandCancelPluginUpdate(),
            )) {
      throw const ApiFailure(
        ApiError(code: 'host.only', message: '此操作仅限宿主使用。'),
      );
    }
    return _dispatch(request);
  }

  Future<Object?> _dispatch(Request request) async {
    if (isClosed) throw _closed;
    final encoded = await _core.dispatch(requestJson: jsonEncode(request));
    return _decode(encoded);
  }

  Future<Object?> command(Command value) =>
      _dispatch(RequestCommand(command: value));
  Future<Object?> query(Query value) => _dispatch(RequestQuery(query: value));

  Future<T> _put<T>(Command value, _Read<T> read) async =>
      read(await command(value) as _Json);
  Future<T> _get<T>(Query value, _Read<T> read) async =>
      read(await query(value) as _Json);
  Future<List<T>> _list<T>(Query value, _Read<T> read) async =>
      (await query(value) as List)
          .cast<_Json>()
          .map(read)
          .toList(growable: false);

  Future<List<PluginGroup>> listPlugins() =>
      _list(const QueryListPlugins(), PluginGroup.fromJson);

  /// Host only. Never forward file operations or update tokens via Velaria.dispatch.
  Future<PluginPackagePreview> inspectPluginPackage(String path) => _get(
    QueryInspectPluginPackage(path: path),
    PluginPackagePreview.fromJson,
  );
  Future<PackageExportResult> exportPluginPackage(
    String pluginId, {
    required String outputPath,
  }) => _put(
    CommandExportPluginPackage(pluginId: pluginId, outputPath: outputPath),
    PackageExportResult.fromJson,
  );
  Future<PluginGroup> importPluginPackage(String path) =>
      _put(CommandImportPluginPackage(path: path), PluginGroup.fromJson);
  Future<PluginGroup> applyPluginUpdate(String pluginId, String stagedToken) =>
      _put(
        CommandApplyPluginUpdate(pluginId: pluginId, stagedToken: stagedToken),
        PluginGroup.fromJson,
      );
  Future<void> cancelPluginUpdate(String pluginId, String stagedToken) async {
    await command(
      CommandCancelPluginUpdate(pluginId: pluginId, stagedToken: stagedToken),
    );
  }

  Future<QuickActionResult> runPluginQuickAction(
    String pluginId,
    String actionId, {
    String? sessionId,
  }) => _put(
    CommandRunPluginQuickAction(
      pluginId: pluginId,
      actionId: actionId,
      sessionId: sessionId,
    ),
    QuickActionResult.fromJson,
  );
  Future<void> togglePlugin(String pluginId, bool enabled) async {
    await command(CommandTogglePlugin(pluginId: pluginId, enabled: enabled));
  }

  Future<void> uninstallPlugin(String pluginId, {bool clearKv = false}) async {
    await command(CommandUninstallPlugin(pluginId: pluginId, clearKv: clearKv));
  }

  Future<AppUpdateInfo> checkAppUpdate() =>
      _put(const CommandCheckAppUpdate(), AppUpdateInfo.fromJson);
  Future<PluginUpdatePreview> checkPluginUpdate(String pluginId) => _put(
    CommandCheckPluginUpdate(pluginId: pluginId),
    PluginUpdatePreview.fromJson,
  );
  Future<PluginGroup> reloadPluginFromDir(
    String? pluginId,
    String dir, {
    bool replaceExisting = false,
  }) => _put(
    CommandReloadPluginFromDir(
      pluginId: pluginId,
      dir: dir,
      replaceExisting: replaceExisting,
    ),
    PluginGroup.fromJson,
  );

  Future<Object?> getPluginKv(
    String pluginId,
    String key, {
    String? sessionId,
  }) => query(
    QueryGetPluginKv(pluginId: pluginId, key: key, sessionId: sessionId),
  );
  Future<_Json> listPluginKv(String pluginId, {String? sessionId}) async =>
      await query(QueryListPluginKv(pluginId: pluginId, sessionId: sessionId))
          as _Json;
  Future<Object?> putPluginKv(
    String pluginId,
    String key,
    Object? value, {
    String? sessionId,
  }) => command(
    CommandPutPluginKv(
      pluginId: pluginId,
      key: key,
      value: value,
      sessionId: sessionId,
    ),
  );
  Future<void> deletePluginKv(
    String pluginId,
    String key, {
    String? sessionId,
  }) async {
    await command(
      CommandDeletePluginKv(pluginId: pluginId, key: key, sessionId: sessionId),
    );
  }

  Future<List<ChangeLog>> listChangeLogs({int? limit}) =>
      _list(QueryListChangeLogs(limit: limit), ChangeLog.fromJson);
  Future<void> undoChangeLog(String id, {bool force = false}) async {
    await command(CommandUndoChangeLog(id: id, force: force));
  }

  Future<LanSyncHostStatus> startLanSyncHost({String? deviceName, int? port}) =>
      _put(
        CommandStartLanSyncHost(deviceName: deviceName, port: port),
        LanSyncHostStatus.fromJson,
      );
  Future<void> stopLanSyncHost() async {
    await command(const CommandStopLanSyncHost());
  }

  Future<LanSyncHostStatus> getLanSyncStatus() =>
      _get(const QueryGetLanSyncStatus(), LanSyncHostStatus.fromJson);
  Future<List<LanSyncPeer>> discoverLanSyncPeers({int? timeoutMs}) => _list(
    QueryDiscoverLanSyncPeers(timeoutMs: timeoutMs),
    LanSyncPeer.fromJson,
  );
  Future<LanSyncSummary> runLanSync({
    required String address,
    required String pairingCode,
    LanSyncDirection direction = LanSyncDirection.bidirectional,
  }) => _put(
    CommandRunLanSync(
      address: address,
      pairingCode: pairingCode,
      direction: direction,
    ),
    LanSyncSummary.fromJson,
  );

  Future<ConnectionInfo> status() =>
      _get(const QueryStatus(), ConnectionInfo.fromJson);
  Future<_Json> resource(ResourceKind kind, String id) async =>
      await query(QueryGetResource(kind: kind, id: id)) as _Json;
  Future<void> deleteResource(ResourceKind kind, String id) async {
    await command(CommandDeleteResource(kind: kind, id: id));
  }

  Future<Skill> putSkill(Skill value) =>
      _put(CommandPutSkill(value: value), Skill.fromJson);
  Future<List<Skill>> listSkills({Page page = const Page()}) =>
      _list(QueryListSkills(page: page), Skill.fromJson);
  Future<SearchProfile> putSearchProfile(SearchProfile value) =>
      _put(CommandPutSearchProfile(value: value), SearchProfile.fromJson);
  Future<List<SearchProfile>> listSearchProfiles({Page page = const Page()}) =>
      _list(QueryListSearchProfiles(page: page), SearchProfile.fromJson);
  Future<ExtensionPack> putExtension(ExtensionPack value) =>
      _put(CommandPutExtension(value: value), ExtensionPack.fromJson);
  Future<List<ExtensionPack>> listExtensions({Page page = const Page()}) =>
      _list(QueryListExtensions(page: page), ExtensionPack.fromJson);
  Future<LifecycleHook> putLifecycleHook(LifecycleHook value) =>
      _put(CommandPutLifecycleHook(value: value), LifecycleHook.fromJson);
  Future<List<LifecycleHook>> listLifecycleHooks({Page page = const Page()}) =>
      _list(QueryListLifecycleHooks(page: page), LifecycleHook.fromJson);
  Future<McpServer> putMcpServer(McpServer value) =>
      _put(CommandPutMcpServer(value: value), McpServer.fromJson);
  Future<List<McpServer>> listMcpServers({Page page = const Page()}) =>
      _list(QueryListMcpServers(page: page), McpServer.fromJson);
  Future<WorldState> stageState(String sessionId) =>
      _get(QueryStageState(sessionId: sessionId), WorldState.fromJson);
  Future<WorldState> exportCognition(
    String sessionId, {
    Perspective perspective = Perspective.public,
  }) => _get(
    QueryExportCognition(sessionId: sessionId, perspective: perspective),
    WorldState.fromJson,
  );
  Future<StarMap> starMap(
    String sessionId, {
    Perspective perspective = Perspective.player,
    int? maxDepth,
    String? viewerEntityId,
  }) => _get(
    QueryStarMap(
      sessionId: sessionId,
      perspective: perspective,
      maxDepth: maxDepth,
      viewerEntityId: viewerEntityId,
    ),
    StarMap.fromJson,
  );
  Future<RecallXRay> recallXRay(
    String sessionId, {
    String text = '',
    Perspective perspective = Perspective.player,
    String? profileId,
  }) => _get(
    QueryRecallXRay(
      sessionId: sessionId,
      perspective: perspective,
      text: text,
      profileId: profileId,
    ),
    RecallXRay.fromJson,
  );
  Future<List<PluginKvEntry>> listScenarioKv(String sessionId) =>
      _list(QueryListScenarioKv(sessionId: sessionId), PluginKvEntry.fromJson);

  Future<WorldState> commitScenarioState(
    String sessionId, {
    CognitivePatch? patch,
    List<KvPatchItem> kvPatch = const [],
  }) => _put(
    CommandCommitScenarioState(
      sessionId: sessionId,
      patch: patch,
      kvPatch: kvPatch,
    ),
    WorldState.fromJson,
  );

  Future<WorldState> commitCognition(String sessionId, CognitivePatch patch) =>
      _put(
        CommandCommitCognition(sessionId: sessionId, patch: patch),
        WorldState.fromJson,
      );
  Future<WorldState> forgetClaimForEntity(
    String sessionId,
    String entityId,
    String claimId,
  ) => _put(
    CommandForgetClaimForEntity(
      sessionId: sessionId,
      entityId: entityId,
      claimId: claimId,
    ),
    WorldState.fromJson,
  );
  Future<WorldState> reviseEntityBelief(
    String sessionId,
    String entityId,
    String claimId,
    Attitude attitude, {
    String? believedValue,
    String? aboutEntityId,
  }) => _put(
    CommandReviseEntityBelief(
      sessionId: sessionId,
      entityId: entityId,
      claimId: claimId,
      attitude: attitude,
      believedValue: believedValue,
      aboutEntityId: aboutEntityId,
    ),
    WorldState.fromJson,
  );
  Future<WorldState> editClaim(
    String sessionId,
    String claimId,
    String value,
  ) => _put(
    CommandEditClaim(sessionId: sessionId, claimId: claimId, value: value),
    WorldState.fromJson,
  );
  Future<WorldState> changeClaim(
    String sessionId,
    String claimId,
    ClaimAction action,
  ) => _put(
    CommandChangeClaim(sessionId: sessionId, claimId: claimId, action: action),
    WorldState.fromJson,
  );
  Future<Thread> advanceThread(String sessionId, String threadId) => _put(
    CommandAdvanceThread(sessionId: sessionId, threadId: threadId),
    Thread.fromJson,
  );
  Future<NodeMeta> backfillChronicle(
    String sessionId,
    String nodeId, {
    bool force = false,
  }) => _put(
    CommandBackfillChronicle(
      sessionId: sessionId,
      nodeId: nodeId,
      force: force,
    ),
    NodeMeta.fromJson,
  );

  Future<Character> putCharacter(Character value) =>
      _put(CommandPutCharacter(value: value), Character.fromJson);
  Future<List<Character>> listCharacters({Page page = const Page()}) =>
      _list(QueryListCharacters(page: page), Character.fromJson);
  Future<World> putWorld(World value) =>
      _put(CommandPutWorld(value: value), World.fromJson);
  Future<List<World>> listWorlds({Page page = const Page()}) =>
      _list(QueryListWorlds(page: page), World.fromJson);
  Future<StyleCatalog> getStyleCatalog() =>
      _get(const QueryGetStyleCatalog(), StyleCatalog.fromJson);
  Future<StyleReviewResult> reviewStyleDrift(
    String sessionId, {
    int? turns,
    String? profileId,
  }) => _put(
    CommandReviewStyleDrift(
      sessionId: sessionId,
      turns: turns,
      profileId: profileId,
    ),
    StyleReviewResult.fromJson,
  );
  Future<NarrativeStyle> extractStyleFromSample(
    String sampleText, {
    String? name,
    String? profileId,
  }) => _put(
    CommandExtractStyleFromSample(
      sampleText: sampleText,
      name: name,
      profileId: profileId,
    ),
    NarrativeStyle.fromJson,
  );
  Future<NarrativeStyle> putNarrativeStyle(NarrativeStyle value) =>
      _put(CommandPutNarrativeStyle(value: value), NarrativeStyle.fromJson);
  Future<List<NarrativeStyle>> listNarrativeStyles({
    Page page = const Page(),
  }) => _list(QueryListNarrativeStyles(page: page), NarrativeStyle.fromJson);
  Future<LlmProfile> putLlmProfile(LlmProfile value, {String? apiKey}) => _put(
    CommandPutLlmProfile(value: value, apiKey: apiKey),
    LlmProfile.fromJson,
  );
  Future<LlmProfile> duplicateLlmProfile(String profileId, {String? name}) =>
      _put(
        CommandDuplicateLlmProfile(profileId: profileId, name: name),
        LlmProfile.fromJson,
      );
  Future<ProviderModelList> listProviderModels({
    required ProviderKind providerKind,
    required String baseUrl,
    String? profileId,
    String? apiKey,
    Map<String, String> extraHeaders = const {},
  }) => _put(
    CommandListProviderModels(
      providerKind: providerKind,
      baseUrl: baseUrl,
      profileId: profileId,
      apiKey: apiKey,
      extraHeaders: extraHeaders,
    ),
    ProviderModelList.fromJson,
  );
  Future<List<LlmProfile>> listLlmProfiles({Page page = const Page()}) =>
      _list(QueryListLlmProfiles(page: page), LlmProfile.fromJson);
  Future<ImageConnection> putImageConnection(ImageConnection value) =>
      _put(CommandPutImageConnection(value: value), ImageConnection.fromJson);
  Future<List<ImageConnection>> listImageConnections({
    Page page = const Page(),
  }) => _list(QueryListImageConnections(page: page), ImageConnection.fromJson);
  Future<ImagePromptPreset> putImagePromptPreset(ImagePromptPreset value) =>
      _put(
        CommandPutImagePromptPreset(value: value),
        ImagePromptPreset.fromJson,
      );
  Future<List<ImagePromptPreset>> listImagePromptPresets({
    Page page = const Page(),
  }) => _list(
    QueryListImagePromptPresets(page: page),
    ImagePromptPreset.fromJson,
  );
  Future<ImageStylePreset> importStylePresetJson(String json) =>
      _put(CommandImportStylePresetJson(json: json), ImageStylePreset.fromJson);
  Future<ImageProfile> bindAssetToProfileCover(
    String assetId,
    String profileId,
  ) => _put(
    CommandBindAssetToProfileCover(assetId: assetId, profileId: profileId),
    ImageProfile.fromJson,
  );
  Future<MediaSettings> getMediaSettings() =>
      _get(const QueryGetMediaSettings(), MediaSettings.fromJson);
  Future<MediaSettings> putMediaSettings(MediaSettings value) =>
      _put(CommandPutMediaSettings(value: value), MediaSettings.fromJson);
  Future<ImageProfile> putImageProfile(ImageProfile value) =>
      _put(CommandPutImageProfile(value: value), ImageProfile.fromJson);
  Future<List<ImageProfile>> listImageProfiles({Page page = const Page()}) =>
      _list(QueryListImageProfiles(page: page), ImageProfile.fromJson);
  Future<ImageStylePreset> putImageStylePreset(ImageStylePreset value) =>
      _put(CommandPutImageStylePreset(value: value), ImageStylePreset.fromJson);
  Future<List<ImageStylePreset>> listImageStylePresets({
    Page page = const Page(),
  }) =>
      _list(QueryListImageStylePresets(page: page), ImageStylePreset.fromJson);
  Future<TtsProfile> putTtsProfile(TtsProfile value) =>
      _put(CommandPutTtsProfile(value: value), TtsProfile.fromJson);
  Future<List<TtsProfile>> listTtsProfiles({Page page = const Page()}) =>
      _list(QueryListTtsProfiles(page: page), TtsProfile.fromJson);
  Future<SttProfile> putSttProfile(SttProfile value) =>
      _put(CommandPutSttProfile(value: value), SttProfile.fromJson);
  Future<List<SttProfile>> listSttProfiles({Page page = const Page()}) =>
      _list(QueryListSttProfiles(page: page), SttProfile.fromJson);
  Future<AppSettings> appSettings() =>
      _get(const QueryAppSettings(), AppSettings.fromJson);
  Future<RecallSettings> recallSettings() =>
      _get(const QueryRecallSettings(), RecallSettings.fromJson);
  Future<AppSettings> putAppSettings(AppSettings value) =>
      _put(CommandPutAppSettings(value: value), AppSettings.fromJson);
  Future<RecallSettings> putRecallSettings(RecallSettings value) =>
      _put(CommandPutRecallSettings(value: value), RecallSettings.fromJson);
  Future<void> setSecret(String reference, String secret) async {
    await command(CommandSetSecret(reference: reference, secret: secret));
  }

  Future<List<Scenario>> listScenarios({Page page = const Page()}) =>
      _list(QueryListScenarios(page: page), Scenario.fromJson);
  Future<Scenario> putScenario(Scenario value) =>
      _put(CommandPutScenario(value: value), Scenario.fromJson);
  Future<List<PlayerProfile>> listPlayerProfiles({Page page = const Page()}) =>
      _list(QueryListPlayerProfiles(page: page), PlayerProfile.fromJson);
  Future<PlayerProfile> putPlayerProfile(PlayerProfile value) =>
      _put(CommandPutPlayerProfile(value: value), PlayerProfile.fromJson);

  Future<Session> createSession({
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
    EpistemicMode? epistemicMode,
    bool? enableAgentTools,
    bool? enableDirector,
    DirectorMode? directorMode,
    bool? directorPreview,
    List<DirectorNote>? directorNotes,
    bool? autoExtractMemory,
  }) => _put(
    CommandCreateSession(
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
      enableAgentTools: enableAgentTools,
      enableDirector: enableDirector,
      directorMode: directorMode,
      directorPreview: directorPreview,
      directorNotes: directorNotes,
      autoExtractMemory: autoExtractMemory,
      epistemicMode: epistemicMode,
    ),
    Session.fromJson,
  );

  Future<Session> updateSession(
    String sessionId, {
    String? title,
    String? styleId,
    NarrativeStyle? styleOverride,
    String? playerProfileId,
    PlayerOverrideMode? playerOverrideMode,
    String? playerCustomName,
    String? playerCustomNote,
    String? playerCustomAppearance,
    EpistemicMode? epistemicMode,
    bool? autoExtractMemory,
    bool? enableAgentTools,
    bool? enableDirector,
    DirectorMode? directorMode,
    bool? directorPreview,
    List<DirectorNote>? directorNotes,
    bool? autoIllustrate,
  }) => _put(
    CommandUpdateSession(
      sessionId: sessionId,
      title: title,
      styleId: styleId,
      styleOverride: styleOverride,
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
    ),
    Session.fromJson,
  );
  Future<void> deleteSession(
    String sessionId, {
    List<String> preserveAssetIds = const [],
  }) async {
    await command(
      CommandDeleteSession(
        sessionId: sessionId,
        preserveAssetIds: preserveAssetIds,
      ),
    );
  }

  Future<Session> session(String sessionId) =>
      _get(QueryGetSession(sessionId: sessionId), Session.fromJson);
  Future<List<Session>> listSessions({Page page = const Page()}) =>
      _list(QueryListSessions(page: page), Session.fromJson);
  Future<List<StoryNode>> story(String sessionId, {Page page = const Page()}) =>
      _list(QueryStory(sessionId: sessionId, page: page), StoryNode.fromJson);
  Future<ReplyVariants> listReplyVariants(String sessionId) =>
      _get(QueryListReplyVariants(sessionId: sessionId), ReplyVariants.fromJson);
  Future<StoryNode> selectReplyVariant(String sessionId, String nodeId) => _put(
    CommandSelectReplyVariant(sessionId: sessionId, nodeId: nodeId),
    StoryNode.fromJson,
  );
  Future<StoryNode> appendMessage(
    String sessionId,
    String content, {
    StoryRole role = StoryRole.user,
  }) => _put(
    CommandAppendMessage(sessionId: sessionId, role: role, content: content),
    StoryNode.fromJson,
  );
  Future<StoryNode> editNode(String sessionId, String nodeId, String content) =>
      _put(
        CommandEditNode(sessionId: sessionId, nodeId: nodeId, content: content),
        StoryNode.fromJson,
      );
  Future<void> deleteFromNode(String sessionId, String nodeId) async {
    await command(CommandDeleteFromNode(sessionId: sessionId, nodeId: nodeId));
  }

  Future<DirectorPreviewResult> previewDirector(
    String sessionId, {
    String? content,
    String? guidance,
    String? profileId,
    bool regenerate = false,
    bool retryPendingUser = false,
    String? avoidSummary,
  }) => _put(
    CommandPreviewDirector(
      sessionId: sessionId,
      content: content,
      guidance: guidance,
      profileId: profileId,
      regenerate: regenerate,
      retryPendingUser: retryPendingUser,
      avoidSummary: avoidSummary,
    ),
    DirectorPreviewResult.fromJson,
  );
  Future<bool> discardDirectorPreview(
    String sessionId, {
    String? previewId,
  }) async => await command(
    CommandDiscardDirectorPreview(sessionId: sessionId, previewId: previewId),
  ) as bool;
  Future<DirectorStateView> directorState(String sessionId) => _get(
    QueryDirectorState(sessionId: sessionId),
    DirectorStateView.fromJson,
  );
  Future<DirectorStateView> refreshDirectorCues(
    String sessionId, {
    String? profileId,
  }) => _put(
    CommandRefreshDirectorCues(sessionId: sessionId, profileId: profileId),
    DirectorStateView.fromJson,
  );
  Future<DirectorConferResult> conferDirector(
    String sessionId, {
    required String message,
    List<DirectorChatTurn> history = const [],
    String? profileId,
  }) => _put(
    CommandConferDirector(
      sessionId: sessionId,
      message: message,
      history: history,
      profileId: profileId,
    ),
    DirectorConferResult.fromJson,
  );
  Future<DirectorStateView> applyDirectedTrack(
    String sessionId, {
    DirectedTrack? track,
  }) => _put(
    CommandApplyDirectedTrack(sessionId: sessionId, track: track),
    DirectorStateView.fromJson,
  );
  Future<StoryCue> rollInstantCue(
    String sessionId, {
    String? focusHint,
    String? profileId,
  }) => _put(
    CommandRollInstantCue(
      sessionId: sessionId,
      focusHint: focusHint,
      profileId: profileId,
    ),
    StoryCue.fromJson,
  );
  Future<DirectorStateView> updateDirectorArc(
    String sessionId, {
    String? activateCueId,
    StoryCue? customCue,
    bool abandonActiveArc = false,
  }) => _put(
    CommandUpdateDirectorArc(
      sessionId: sessionId,
      activateCueId: activateCueId,
      customCue: customCue,
      abandonActiveArc: abandonActiveArc,
    ),
    DirectorStateView.fromJson,
  );

  /// Returns a [Generation], or the committed [StoryNode] when [skipReply] is true.
  Future<dynamic> sendMessage(
    String sessionId,
    String content, {
    String? profileId,
    CognitivePatch? prePatch,
    List<KvPatchItem> scenarioKvPatch = const [],
    String? outcomeBrief,
    bool skipReply = false,
    String? directorPreviewId,
    DirectorBriefPatch? directorBriefOverride,
  }) => _put(
    CommandSendMessage(
      prePatch: prePatch,
      scenarioKvPatch: scenarioKvPatch,
      outcomeBrief: outcomeBrief,
      skipReply: skipReply,
      sessionId: sessionId,
      content: content,
      profileId: profileId,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
    ),
    skipReply ? StoryNode.fromJson : Generation.fromJson,
  );
  Future<Generation> nextTurn(
    String sessionId, {
    String? profileId,
    String? directorPreviewId,
    DirectorBriefPatch? directorBriefOverride,
    bool retryPendingUser = false,
  }) => _put(
    CommandNextTurn(
      sessionId: sessionId,
      profileId: profileId,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      retryPendingUser: retryPendingUser,
    ),
    Generation.fromJson,
  );
  Future<Generation> regenerateLast(
    String sessionId, {
    String? profileId,
    String? guidance,
    String? directorPreviewId,
    DirectorBriefPatch? directorBriefOverride,
  }) => _put(
    CommandRegenerateLast(
      sessionId: sessionId,
      profileId: profileId,
      guidance: guidance,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
    ),
    Generation.fromJson,
  );
  Future<bool> stopGeneration(String sessionId, {String? generationId}) async =>
      await command(
        CommandStopGeneration(sessionId: sessionId, generationId: generationId),
      ) as bool;

  Future<List<StoryRef>> refs(
    String sessionId, {
    RefKind? kind,
    Page page = const Page(),
  }) => _list(
    QueryRefs(sessionId: sessionId, kind: kind, page: page),
    StoryRef.fromJson,
  );
  Future<Session> forkBranch(String sessionId, String nodeId, String name) =>
      _put(
        CommandForkBranch(sessionId: sessionId, nodeId: nodeId, name: name),
        Session.fromJson,
      );
  Future<Session> switchBranch(String sessionId, String refId) => _put(
    CommandSwitchBranch(sessionId: sessionId, refId: refId),
    Session.fromJson,
  );
  Future<StoryRef> createBookmark(
    String sessionId,
    String name, {
    String note = '',
  }) => _put(
    CommandCreateBookmark(sessionId: sessionId, name: name, note: note),
    StoryRef.fromJson,
  );
  Future<Session> restoreBookmark(String refId) =>
      _put(CommandRestoreBookmark(refId: refId), Session.fromJson);
  Future<void> deleteBookmark(String refId) async {
    await command(CommandDeleteBookmark(refId: refId));
  }

  Future<List<SearchHit>> search(String text, {Page page = const Page()}) =>
      _list(QuerySearch(text: text, page: page), SearchHit.fromJson);
  Future<int> bulkUpdateGroup(
    ResourceKind kind,
    List<String> ids,
    String? group,
  ) async =>
      await command(CommandBulkUpdateGroup(kind: kind, ids: ids, group: group))
          as int;
  Future<int> bulkDeleteResources(ResourceKind kind, List<String> ids) async =>
      await command(CommandBulkDeleteResources(kind: kind, ids: ids)) as int;
  Future<List<DevLogEntry>> listDevLogs({
    DevLogCategory? category,
    DevLogLevel? level,
    String? traceId,
    String? search,
    int? limit,
  }) => _list(
    QueryListDevLogs(
      category: category,
      level: level,
      traceId: traceId,
      search: search,
      limit: limit,
    ),
    DevLogEntry.fromJson,
  );

  Future<void> clearDevLogs() async {
    await command(const CommandClearDevLogs());
  }

  Future<StorageStats> storageStats() =>
      _get(const QueryStorageStats(), StorageStats.fromJson);
  Future<int> garbageCollectAssets() async =>
      await command(const CommandGarbageCollectAssets()) as int;
  Future<List<Media>> listMediaLibrary({
    MediaKind? kind,
    String? sessionId,
    String? nodeId,
    String? annotationId,
    bool favoriteOnly = false,
    String? keyword,
    Page page = const Page(),
  }) => _list(
    QueryListMediaLibrary(
      kind: kind,
      sessionId: sessionId,
      nodeId: nodeId,
      annotationId: annotationId,
      favoriteOnly: favoriteOnly,
      keyword: keyword,
      page: page,
    ),
    Media.fromJson,
  );
  Future<List<Annotation>> listAnnotations(String nodeId) =>
      _list(QueryListAnnotations(nodeId: nodeId), Annotation.fromJson);
  Future<List<Annotation>> listAnnotationsForNodes(List<String> nodeIds) =>
      _list(
        QueryListAnnotationsForNodes(nodeIds: nodeIds),
        Annotation.fromJson,
      );
  Future<void> deleteMedia(String mediaId) async {
    await command(CommandDeleteMedia(mediaId: mediaId));
  }

  Future<Media> selectMediaCandidate(String mediaId) =>
      _put(CommandSelectMediaCandidate(mediaId: mediaId), Media.fromJson);
  Future<Media> toggleMediaFavorite(String mediaId) =>
      _put(CommandToggleMediaFavorite(mediaId: mediaId), Media.fromJson);
  Future<Media> setMediaNsfw(String mediaId, bool nsfw) =>
      _put(CommandSetMediaNsfw(mediaId: mediaId, nsfw: nsfw), Media.fromJson);
  Future<Character> bindAssetToCharacter(
    String assetId,
    String characterId,
    AssetSlot slot,
  ) => _put(
    CommandBindAssetToCharacter(
      assetId: assetId,
      characterId: characterId,
      slot: slot,
    ),
    Character.fromJson,
  );
  Future<List<Annotation>> _annotations(Command cmd) async =>
      (await command(cmd) as List)
          .cast<_Json>()
          .map(Annotation.fromJson)
          .toList(growable: false);
  Future<List<Annotation>> createIllustrationDraft(
    String sessionId,
    String nodeId, {
    int? startChar,
    int? endChar,
    String? styleId,
    String? imageProfileId,
    String? profileId,
    bool? autoRender,
    RenderMode mode = RenderMode.single,
  }) => _annotations(
    CommandCreateIllustrationDraft(
      sessionId: sessionId,
      nodeId: nodeId,
      startChar: startChar,
      endChar: endChar,
      styleId: styleId,
      imageProfileId: imageProfileId,
      profileId: profileId,
      autoRender: autoRender,
      mode: mode,
    ),
  );
  Future<Media> renderIllustration(
    String annotationId, {
    IllustrationDraft? draft,
    String? imageProfileId,
    int? seed,
    String? parentMediaId,
    String? maskAssetId,
  }) => _put(
    CommandRenderIllustration(
      annotationId: annotationId,
      draft: draft,
      imageProfileId: imageProfileId,
      seed: seed,
      parentMediaId: parentMediaId,
      maskAssetId: maskAssetId,
    ),
    Media.fromJson,
  );
  Future<List<Annotation>> prepareAudioScript(
    String sessionId,
    String nodeId, {
    bool? runDirector,
    String? ttsProfileId,
    String? profileId,
  }) => _annotations(
    CommandPrepareAudioScript(
      sessionId: sessionId,
      nodeId: nodeId,
      runDirector: runDirector,
      ttsProfileId: ttsProfileId,
      profileId: profileId,
    ),
  );
  Future<Annotation> updateAudioLine(
    String annotationId, {
    String? spokenText,
    String? expressiveText,
    String? speaker,
    String? emotion,
    String? direction,
  }) => _put(
    CommandUpdateAudioLine(
      annotationId: annotationId,
      spokenText: spokenText,
      expressiveText: expressiveText,
      speaker: speaker,
      emotion: emotion,
      direction: direction,
    ),
    Annotation.fromJson,
  );
  Future<Media> synthesizeAudioLine(
    String annotationId, {
    String? ttsProfileId,
    String? voice,
    bool force = false,
  }) => _put(
    CommandSynthesizeAudioLine(
      annotationId: annotationId,
      ttsProfileId: ttsProfileId,
      voice: voice,
      force: force,
    ),
    Media.fromJson,
  );

  /// Use the node ID for drafting or directing and the annotation ID for rendering or speech.
  Future<bool> stopMedia(String taskId) async =>
      await command(CommandStopMedia(taskId: taskId)) as bool;
  Future<CharacterAppearance> extractCharacterVisuals(
    String profile, {
    String? profileId,
  }) => _put(
    CommandExtractCharacterVisuals(profile: profile, profileId: profileId),
    CharacterAppearance.fromJson,
  );
  Future<AssistTextResult> assistText({
    required AssistTextMode mode,
    required String prompt,
    String? context,
    String? profileId,
  }) => _put(
    CommandAssistText(
      mode: mode,
      prompt: prompt,
      context: context,
      profileId: profileId,
    ),
    AssistTextResult.fromJson,
  );
  Future<ScenarioDraftResult> cocreateDraft(
    String idea, {
    String? profileId,
    String? stage,
    Scenario? currentScenario,
    List<String> lockedFields = const [],
  }) => _put(
    CommandCocreateDraft(
      idea: idea,
      profileId: profileId,
      stage: stage,
      currentScenario: currentScenario,
      lockedFields: lockedFields,
    ),
    ScenarioDraftResult.fromJson,
  );
  Future<List<ScenarioHealthIssue>> checkScenarioHealth(Scenario scenario) =>
      _list(
        QueryCheckScenarioHealth(scenario: scenario),
        ScenarioHealthIssue.fromJson,
      );
  Future<ScenarioPackagePreview> inspectScenarioPackage(String path) => _get(
    QueryInspectScenarioPackage(path: path),
    ScenarioPackagePreview.fromJson,
  );
  Future<PackageExportResult> exportScenarioPackage({
    required String outputPath,
    String? scenarioId,
    Scenario? scenario,
  }) => _put(
    CommandExportScenarioPackage(
      outputPath: outputPath,
      scenarioId: scenarioId,
      scenario: scenario,
    ),
    PackageExportResult.fromJson,
  );
  Future<Scenario> importScenarioPackage(
    String path, {
    ScenarioImportMode mode = ScenarioImportMode.copy,
    String? targetScenarioId,
  }) => _put(
    CommandImportScenarioPackage(
      path: path,
      mode: mode,
      targetScenarioId: targetScenarioId,
    ),
    Scenario.fromJson,
  );
  Future<List<TrashItem>> listTrash() =>
      _list(const QueryListTrash(), TrashItem.fromJson);
  Future<void> restoreTrash(TrashKind kind, String id) async {
    await command(CommandRestoreTrash(kind: kind, id: id));
  }

  Future<int> purgeTrash({TrashKind? kind, String? id}) async =>
      await command(CommandPurgeTrash(kind: kind, id: id)) as int;
  Future<DiagnosticsSnapshot> diagnosticsSnapshot() =>
      _get(const QueryDiagnosticsSnapshot(), DiagnosticsSnapshot.fromJson);
  Future<List<ActiveTask>> listActiveTasks() =>
      _list(const QueryListActiveTasks(), ActiveTask.fromJson);
  Future<bool> cancelTask(String taskId) async =>
      await command(CommandCancelTask(taskId: taskId)) as bool;
  Future<RequestUrlResponse> requestUrl(
    String url, {
    String? method,
    Map<String, String> headers = const {},
    String? body,
    int? timeoutMs,
  }) => _put(
    CommandRequestUrl(
      url: url,
      method: method,
      headers: headers,
      body: body,
      timeoutMs: timeoutMs,
    ),
    RequestUrlResponse.fromJson,
  );
  Future<void> backup(
    String path, {
    String? passphrase,
    bool includeSecrets = false,
  }) async {
    await command(
      CommandBackup(
        path: path,
        passphrase: passphrase,
        includeSecrets: includeSecrets,
      ),
    );
  }

  Future<int> restore(String path, {String? passphrase}) async =>
      await command(CommandRestore(path: path, passphrase: passphrase)) as int;
  Future<WebDavProfile> putWebDav(WebDavProfile value) =>
      _put(CommandPutWebDav(value: value), WebDavProfile.fromJson);
  Future<List<WebDavProfile>> listWebDavProfiles({Page page = const Page()}) =>
      _list(QueryListWebDavProfiles(page: page), WebDavProfile.fromJson);
  Future<bool> testWebDav(String profileId) async =>
      await command(CommandTestWebDav(profileId: profileId)) as bool;
  Future<String> uploadWebDavBackup(
    String profileId, {
    String? name,
    String? passphrase,
    bool includeSecrets = false,
  }) async => await command(
    CommandUploadWebDavBackup(
      profileId: profileId,
      name: name,
      passphrase: passphrase,
      includeSecrets: includeSecrets,
    ),
  ) as String;
  Future<List<WebDavBackup>> listWebDavBackups(String profileId) => _list(
    QueryListWebDavBackups(profileId: profileId),
    WebDavBackup.fromJson,
  );
  Future<int> restoreWebDavBackup(
    String profileId,
    String name, {
    String? passphrase,
  }) async => await command(
    CommandRestoreWebDavBackup(
      profileId: profileId,
      name: name,
      passphrase: passphrase,
    ),
  ) as int;
  Future<void> deleteWebDavBackup(String profileId, String name) async {
    await command(CommandDeleteWebDavBackup(profileId: profileId, name: name));
  }

  Future<String> exportResource(ResourceKind kind, String id) async =>
      await query(QueryExportResource(kind: kind, id: id)) as String;
  Future<_Json> importResource(String json) async =>
      await command(CommandImportResource(json: json)) as _Json;

  Future<AssetInfo> uploadAsset(
    Uint8List bytes, {
    required String mimeType,
    bool cache = false,
  }) async {
    final encoded = bytes.length < 65536
        ? base64Encode(bytes)
        : await Isolate.run(() => base64Encode(bytes));
    return _put(
      CommandUploadAsset(mimeType: mimeType, base64: encoded, cache: cache),
      AssetInfo.fromJson,
    );
  }

  Future<AssetReader> asset(String id) async => AssetReader._(
    this,
    await _get(QueryAssetInfo(assetId: id), AssetInfo.fromJson),
  );
  Future<int> clearCache() async =>
      await command(const CommandClearCache()) as int;

  /// Host only. Keep the local cache path private to the host.
  Future<ResolvedRemoteMedia> resolveScenarioRemoteMedia(
    String sessionId,
    String relPath,
  ) => _put(
    CommandResolveScenarioRemoteMedia(sessionId: sessionId, relPath: relPath),
    ResolvedRemoteMedia.fromJson,
  );
  Future<RemoteMediaCacheStats> remoteMediaCacheStats() =>
      _get(const QueryRemoteMediaCacheStats(), RemoteMediaCacheStats.fromJson);
  Future<RemoteMediaCacheStats> clearRemoteMediaCache() => _put(
    const CommandClearRemoteMediaCache(),
    RemoteMediaCacheStats.fromJson,
  );

  Future<List<EventRecord>> events({
    int after = 0,
    int limit = 100,
    Duration wait = Duration.zero,
  }) => _list(
    QueryEvents(after: after, limit: limit, waitMs: wait.inMilliseconds),
    EventRecord.fromJson,
  );
  EventPoller eventPoller({int? after}) =>
      EventPoller._(this, after ?? connection.eventCursor);

  /// Replay from the acceptance cursor so an immediate response cannot be lost.
  Stream<Event> follow(Generation generation) async* {
    final poller = eventPoller(after: generation.cursor);
    while (!isClosed) {
      for (final record in await poller.wait()) {
        final event = record.event;
        final id = switch (event) {
          EventToolStatus(:final generationId) ||
          EventStarted(:final generationId) ||
          EventResetDraft(:final generationId) ||
          EventDelta(:final generationId) ||
          EventThinkingDelta(:final generationId) ||
          EventFailed(:final generationId) ||
          EventFinished(:final generationId) => generationId,
          EventSynced() ||
          EventLanSyncFinished() ||
          EventActiveTasksChanged() ||
          EventRestored() ||
          EventSessionDeleted() ||
          EventNodeEvolving() ||
          EventNodeEvolved() ||
          EventEvolutionFailed() ||
          EventPluginKvChanged() ||
          EventDirectorBackstageUpdated() => null,
        };
        if (event is EventRestored ||
            (event is EventSessionDeleted &&
                event.sessionId == generation.sessionId))
          return;
        if (id == generation.generationId) {
          yield event;
          if (event is EventFinished || event is EventFailed) return;
        }
      }
    }
  }
}

final class AssetReader {
  AssetReader._(this._client, this.info);
  final NativeClient _client;
  final AssetInfo info;
  static const chunkSize = 256 * 1024;

  Future<Uint8List> read({int offset = 0, int limit = chunkSize}) async {
    if (_client.isClosed) throw _closed;
    RangeError.checkValueInInterval(offset, 0, info.byteLength);
    RangeError.checkValueInInterval(limit, 1, 1024 * 1024);
    if (offset == info.byteLength) return Uint8List(0);
    try {
      return await _client._core.assetBytes(
        assetId: info.id,
        offset: offset,
        limit: limit,
      );
    } on String catch (error) {
      throw _nativeFailure(error);
    }
  }

  Stream<Uint8List> chunks() async* {
    var offset = 0;
    while (offset < info.byteLength) {
      final data = await read(
        offset: offset,
        limit: min(chunkSize, info.byteLength - offset),
      );
      if (data.isEmpty) throw const FormatException('文件内容不完整。');
      offset += data.length;
      yield data;
    }
  }

  Future<Uint8List> readAll() async {
    final bytes = BytesBuilder(copy: false);
    await for (final data in chunks()) {
      bytes.add(data);
    }
    return bytes.takeBytes();
  }
}

/// No timer is started. Each explicit wait observes the in-memory replay window once.
final class EventPoller {
  EventPoller._(this._client, this._cursor);
  final NativeClient _client;
  int _cursor;
  int get cursor => _cursor;
  Future<List<EventRecord>>? _pending;

  Future<List<EventRecord>> poll({int limit = 100}) =>
      wait(timeout: Duration.zero, limit: limit);
  Future<List<EventRecord>> wait({
    Duration timeout = const Duration(seconds: 20),
    int limit = 100,
  }) {
    return _pending ??= _read(limit, timeout).whenComplete(() {
      _pending = null;
    });
  }

  Future<List<EventRecord>> _read(int limit, Duration timeout) async {
    final page = await _client.events(
      after: _cursor,
      limit: limit,
      wait: timeout,
    );
    if (page.isNotEmpty) _cursor = page.last.cursor;
    return page;
  }
}

extension CharacterSummary on Character {
  String get summary => profile.trim().split(RegExp(r'\r?\n\s*\r?\n')).first;
}
