import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../design/vela_controls.dart';
import '../widgets/engines/engines.dart';
import 'models.dart';
import 'demo_style_catalog.dart';

export 'models.dart'
    show
        AcceptedMessageFailure,
        extractApiError,
        formatApiError,
        formatVelariaError,
        unwrapVelariaError;

// 在通用导入命令执行前限定资源类型，避免误导入其他资源。
Map<String, dynamic> decodeStyleDocument(String json) {
  final doc = jsonDecode(json);
  if (doc case {
    'format': 'velaria-v1',
    'type': 'narrative_style',
    'resource': final Map<String, dynamic> value,
  }) {
    return value;
  }
  throw const FormatException('请选择 .velastyle.json 风格文件');
}

const safeModeHint = '安全模式已开启，请在设置 → 扩展与模块中关闭后再试';

void checkExtensionRequest(bool safeMode, Map<String, Object?> request) {
  if (!safeMode) return;
  final query = request['query'];
  if (request['type'] == 'query' &&
      query is Map &&
      const {
        'get_style_catalog',
        'list_sessions',
        'list_characters',
        'list_worlds',
        'stage_state',
        'status',
      }.contains(query['type'])) {
    return;
  }
  throw StateError(safeModeHint);
}

/// 已删除目标楼层，但随后重新加载会话快照失败。
class PassageDeletedReloadFailure implements Exception {
  const PassageDeletedReloadFailure(this.cause);
  final Object cause;
  @override
  String toString() => cause.toString();
}

/// 后端已提交舞台切换（如切换回复版本 / 创建分支 / 切换分支 / 恢复书签），但随后重新加载会话快照失败。
class StageSwitchedReloadFailure implements Exception {
  const StageSwitchedReloadFailure(this.cause, {this.actionLabel = '切换舞台'});
  final Object cause;
  final String actionLabel;
  @override
  String toString() => cause.toString();
}

/// 已切换目标末楼回复版本，但随后重新加载会话快照失败。
class ReplyVariantSwitchedReloadFailure extends StageSwitchedReloadFailure {
  const ReplyVariantSwitchedReloadFailure(super.cause)
    : super(actionLabel: '切换回复版本');
}

String formatClaimBriefSummary(
  String subjectName,
  String predicate,
  String value,
) {
  final left = [
    subjectName.trim(),
    predicate.trim(),
  ].where((s) => s.isNotEmpty).join(' · ');
  final right = value.trim();
  if (left.isEmpty) return right;
  if (right.isEmpty) return left;
  return '$left: $right';
}

/// 构造 B 层沙箱微前端统一状态快照（单一真相源，供 `loadSession` 与 `applyWorldStateToStage` 共享）。
///
/// 严格按顺序写入：先写入自定义 Tracker 别名键值，最后写入所有固定契约字段，
/// 确保任何自定义 Tracker 名称绝不会覆盖固定契约键。
Map<String, Object?> buildMicroFrontendState({
  required String sessionId,
  required String workId,
  required String headCommitId,
  int kvRevision = 0,
  required String clockLabel,
  required int floorCount,
  required Map<String, String> assets,
  required Map<String, String> dataAssets,
  required List<String> suggestions,
  required List<TrackerValueVm> trackers,
  required List<sdk.TrackerState> rawTrackers,
  required List<EntityVm> entities,
  required List<sdk.Claim> rawClaims,
  required List<sdk.Thread> rawThreads,
  required Map<String, String> entityNameById,
  required Set<String> knownClaimIds,
  required bool strict,
  String presentation = 'inline',
  String? initialTab,
}) {
  final visibleClaims = <Map<String, Object?>>[
    for (final c in rawClaims)
      if (!strict ||
          c.visibility == sdk.Visibility.public ||
          knownClaimIds.contains(c.id))
        <String, Object?>{
          'id': c.id,
          'subjectEntityId': c.subjectEntityId,
          'predicate': c.predicate,
          'value': c.value,
          'summary': formatClaimBriefSummary(
            entityNameById[c.subjectEntityId] ?? c.subjectEntityId,
            c.predicate,
            c.value,
          ),
          'confirmed': c.confirmed,
        },
  ];
  return <String, Object?>{
    // 先写入自定义 Tracker 别名键值
    for (final t in trackers)
      t.label: t.kind == TrackerKind.numeric
          ? t.numericValue.round()
          : t.textValue,
    // 最后写入全部固定契约字段，绝不允许自定义 Tracker 名称覆盖
    'sessionId': sessionId,
    'workId': workId,
    'headCommitId': headCommitId,
    'kvRevision': kvRevision,
    'assets': assets,
    'dataAssets': dataAssets,
    'time': clockLabel,
    '时钟': clockLabel,
    '层数': floorCount,
    'suggestions': List<String>.unmodifiable(suggestions),
    'trackers': rawTrackers
        .map(
          (ts) => <String, Object?>{
            'key': ts.definition.key,
            'label': ts.definition.label.isNotEmpty
                ? ts.definition.label
                : ts.definition.key,
            'value': ts.value,
            'max': ts.definition.max,
            'unit': ts.definition.unit.isEmpty ? null : ts.definition.unit,
            'kind': ts.definition.kind.value,
          },
        )
        .toList(growable: false),
    'entities': entities
        .map(
          (e) => <String, Object?>{
            'id': e.id,
            'name': e.name,
            'kind': e.kind,
            'description': e.summary,
            'present': e.presentInScene,
            'characterId': e.characterId,
          },
        )
        .toList(growable: false),
    'threads': rawThreads
        .map(
          (th) => <String, Object?>{
            'id': th.id,
            'title': th.title,
            'status': th.status.value,
            'summary': th.summary,
            'deadline': th.deadline,
          },
        )
        .toList(growable: false),
    'claims': visibleClaims,
    'presentation': presentation,
    'initialTab': initialTab,
  };
}

/// 将 `WorldState` 统一投影到当前 `StageStateVm`（零 Token 提交与会话加载共享单一真相源）。
StageStateVm applyWorldStateToStage(
  StageStateVm current,
  sdk.WorldState worldState, {
  int kvRevision = 0,
}) {
  final entityNameById = <String, String>{
    for (final e in worldState.entities) e.id: e.name,
  };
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
        def.kind == sdk.TrackerKind.bar || def.kind == sdk.TrackerKind.counter;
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
  final headCommitId = worldState.headCommitId.isNotEmpty
      ? worldState.headCommitId
      : current.resolvedHeadCommitId;
  final scenario = current.session.snapshot?.scenarioSnapshot;
  final latestSuggestions = current.passages.isEmpty
      ? const <String>[]
      : current.passages.last.actionSuggestions
            .map((s) => (s.promptText ?? s.label).trim())
            .where((text) => text.isNotEmpty)
            .toList(growable: false);
  final microState = buildMicroFrontendState(
    sessionId: current.session.id,
    workId: scenario?.workId ?? '',
    headCommitId: headCommitId,
    kvRevision: kvRevision,
    clockLabel: clockLabel,
    floorCount: current.passages.length,
    assets: scenario?.namedUiAssets ?? const <String, String>{},
    dataAssets: scenario?.namedDataAssets ?? const <String, String>{},
    suggestions: latestSuggestions,
    trackers: trackers,
    rawTrackers: worldState.trackers,
    entities: entities,
    rawClaims: worldState.claims,
    rawThreads: worldState.threads,
    entityNameById: entityNameById,
    knownClaimIds: knownClaimIds,
    strict: current.epistemicStrict,
  );

  return current.copyWith(
    session: current.session.copyWith(clockLabel: clockLabel),
    trackers: trackers,
    inventory: inventory,
    entities: entities,
    claims: claims,
    threads: threads,
    microFrontendState: microState,
    headCommitId: headCommitId,
  );
}

/// Velaria 前端统一后端网关抽象契约（纯 Dart，零 UI 耦合）。
///
/// 由 `NativeVelariaGateway` 直连原生 Rust SDK，并保留 `DemoVelariaGateway` 供纯 UI 测试显式注入。
abstract interface class VelariaGateway {
  /// 后台静默事件流（静默史官节点演化、恢复通知、会话删除等）。
  Stream<GatewayBackgroundEvent> get backgroundEvents;

  /// 插件 KV 变更广播流（`pluginId == null` 表示全量备份恢复触发的全局失效）。
  Stream<({String? pluginId, String? sessionId})> get pluginKvChanges;

  Future<void> dispose();

  // 舞台与 Commit DAG
  Future<List<SessionSummaryVm>> listSessions();
  Future<StageStateVm> loadSession(String sessionId);
  Future<StageStateVm> startSession({
    required String characterId,
    String? worldId,
    int openingIndex = 0,
    String? playerName,
  });
  Future<SessionSummaryVm> renameSession(String sessionId, String title);
  Future<void> deleteSession(
    String sessionId, {
    List<String> preserveAssetIds = const [],
  });

  Future<sdk.DirectorPreviewResult> previewDirector(
    String sessionId, {
    String? content,
    String? guidance,
    String? profileId,
    bool regenerate = false,
    bool retryPendingUser = false,
    String? avoidSummary,
  });
  Future<bool> discardDirectorPreview(String sessionId, {String? previewId});
  Future<sdk.DirectorStateView> directorState(String sessionId);
  Future<sdk.DirectorStateView> refreshDirectorCues(
    String sessionId, {
    String? profileId,
  });
  Future<sdk.DirectorConferResult> conferDirector(
    String sessionId, {
    required String message,
    List<sdk.DirectorChatTurn> history = const <sdk.DirectorChatTurn>[],
    String? profileId,
  });
  Future<sdk.DirectorStateView> applyDirectedTrack(
    String sessionId, {
    sdk.DirectedTrack? track,
  });
  Future<sdk.StoryCue> rollInstantCue(
    String sessionId, {
    String? focusHint,
    String? profileId,
  });
  Future<sdk.DirectorStateView> updateDirectorArc(
    String sessionId, {
    String? activateCueId,
    sdk.StoryCue? customCue,
    bool abandonActiveArc = false,
  });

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
  });
  Future<List<PluginKvEntry>> listScenarioKv(String sessionId);
  Future<WorldState> loadWorldState(String sessionId);
  Future<WorldState> commitScenarioState(
    String sessionId, {
    sdk.CognitivePatch? patch,
    List<KvPatchItem> kvPatch = const <KvPatchItem>[],
  });
  Future<StageStateVm> nextTurn(
    String sessionId, {
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    bool retryPendingUser = false,
    StageStreamCallback? onStream,
  });
  Future<StageStateVm> regenerateLast(
    String sessionId, {
    String? guidance,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  });
  Future<ReplyVariantsVm> listReplyVariants(String sessionId);
  Future<StageStateVm> selectReplyVariant(String sessionId, String nodeId);
  Future<bool> stopGeneration(String sessionId);

  Future<StageStateVm> editPassage(
    String sessionId,
    String passageId,
    String content,
  );
  Future<StageStateVm> deleteFromPassage(String sessionId, String passageId);
  Future<StageStateVm> branchFromPassage(
    String sessionId,
    String passageId,
    String branchName,
  );
  Future<StageStateVm> switchBranch(String sessionId, String branchId);
  Future<StageStateVm> createBookmark(String sessionId, String name);
  Future<StageStateVm> deleteBookmark(String sessionId, String bookmarkId);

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
  });
  Future<StageStateVm> updateClaim(
    String sessionId,
    String claimId, {
    String? value,
    bool? confirmed,
    bool? forget,
  });
  Future<StageStateVm> advanceOffscreenThread(
    String sessionId,
    String threadId,
  );
  Future<sdk.NodeMeta> backfillChronicle(
    String sessionId,
    String nodeId, {
    bool force = false,
  });
  Future<String> exportCognition(
    String sessionId, {
    String perspective = 'public',
  });
  Future<StarMapProjectionVm> queryStarMap(
    String sessionId, {
    required bool strict,
    int? maxDepth,
    String? viewerEntityId,
  });
  Future<void> forgetClaimForEntity(
    String sessionId,
    String entityId,
    String claimId,
  );
  Future<void> reviseEntityBelief(
    String sessionId,
    String entityId,
    String claimId, {
    required sdk.Attitude attitude,
    String? believedValue,
  });
  Future<(StarMapProjectionVm, RecallXRayVm)> queryRecallXRay(
    String sessionId, {
    required bool strict,
    String query = '',
  });
  Future<RecallXRayVm> queryRecallOnly(
    String sessionId, {
    required bool strict,
    String query = '',
  });

  // 舞台多媒体与音频
  Future<StageStateVm> generateIllustration(
    String sessionId, {
    required String passageId,
    required List<StoryAnnotationAnchor> anchors,
    required StoryGenerationIntent intent,
    required String modelId,
  });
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
  });
  Future<StageStateVm> selectIllustrationCandidate(
    String sessionId,
    String candidateId,
  );
  Future<StageStateVm> toggleIllustrationFavorite(
    String sessionId,
    String candidateId,
  );
  Future<List<AudioLineVm>> prepareAndSynthesizeAudio(
    String sessionId,
    String passageId, {
    bool? runDirector,
    bool force = false,
    String? ttsProfileId,
    String? voice,
  });
  Future<AudioLineVm?> updateAudioLine(
    String annotationId, {
    String? spokenText,
    String? expressiveText,
    String? speaker,
    String? emotion,
    String? direction,
  });
  Future<MicroImage?> readMicroImage(String assetId);
  Future<({Uint8List bytes, String mimeType})?> readScenarioRemoteMedia(
    String sessionId,
    String relPath,
  );
  Future<AssetInfo?> getAssetMeta(String assetId);
  Future<Uint8List?> readAssetBytes(String assetId);
  Future<String> uploadAsset(Uint8List bytes, String mimeType);
  Future<bool> stopMedia(String taskId);

  // 资源库（角色 / 世界 / 风格 / 技艺 / 媒体）
  Future<List<CharacterVm>> listCharacters();
  Future<CharacterVm> saveCharacter(CharacterVm character);
  Future<void> deleteCharacters(List<String> ids);
  Future<void> restoreCharacters(List<CharacterVm> characters);

  Future<List<WorldVm>> listWorlds();
  Future<WorldVm> saveWorld(WorldVm world);
  Future<void> deleteWorlds(List<String> ids);
  Future<void> restoreWorlds(
    List<WorldVm> worlds, {
    Map<String, String> previousCharacterWorldIds = const <String, String>{},
  });

  Future<StyleCatalogVm> getStyleCatalog();
  Future<String> exportNarrativeStyle(String id);
  Future<StyleVm> importNarrativeStyle(String json);
  Future<StyleReviewVm> reviewStyleDrift(
    String sessionId, {
    int turns = 5,
    String? profileId,
  });
  Future<StyleVm> extractStyleFromSample(
    String sampleText, {
    String? name,
    String? profileId,
  });
  Future<List<StyleVm>> listStyles();
  Future<StyleVm> saveStyle(StyleVm style);
  Future<void> deleteStyles(List<String> ids);
  Future<void> restoreStyles(List<StyleVm> styles);

  Future<List<SkillVm>> listSkills();
  Future<SkillVm> saveSkill(SkillVm skill);
  Future<void> deleteSkills(List<String> ids);
  Future<void> restoreSkills(List<SkillVm> skills);

  /// 按 ID 仅批量更新 `group` 字段（不覆盖对象其余字段）。
  /// [resourceKind] 取值：`character` | `world` | `style` | `skill` | `media`。
  Future<void> bulkUpdateResourceGroup({
    required String resourceKind,
    required List<String> ids,
    required String group,
  });

  Future<List<MediaItemVm>> listMedia();
  Future<MediaItemVm?> toggleMediaFavorite(String mediaId);
  Future<MediaItemVm?> setMediaNsfw(String mediaId, bool nsfw);
  Future<void> updateMediaGroup(List<String> ids, String group);
  Future<void> deleteMediaCards(List<String> ids);
  Future<void> restoreMediaCards(List<MediaItemVm> items);
  Future<void> assignCharacterMedia({
    required String characterId,
    required String assetId,
    required bool asAvatar,
  });

  // AI 共创助手 & .vela 剧本包
  Future<String> assistAuthoring({
    required String kind,
    required String instruction,
    required String currentDraft,
  });
  List<QuickPhraseVm> get quickPhrases;
  Future<void> saveQuickPhrases(List<QuickPhraseVm> phrases);
  Future<QuickActionResultVm> runPluginQuickAction(
    String pluginId,
    String actionId, {
    String? sessionId,
  });
  bool get safeMode;
  Future<void> setSafeMode(bool value);
  Future<List<Scenario>> listScenarios();
  Future<Scenario> putScenario(Scenario value);
  Future<void> deleteScenario(String id);
  Future<void> deleteScenarios(List<String> ids);
  Future<List<PlayerProfile>> listPlayerProfiles();
  Future<PlayerProfile> putPlayerProfile(PlayerProfile value);
  Future<void> deletePlayerProfile(String id);
  Future<List<ScenarioHealthIssue>> checkScenarioHealth(Scenario scenario);
  Future<AssistTextResult> assistText({
    required AssistTextMode mode,
    required String prompt,
    String? context,
    String? profileId,
  });
  Future<ScenarioDraftResult> cocreateDraft(
    String idea, {
    String? profileId,
    String? stage,
    Scenario? currentScenario,
    List<String> lockedFields = const [],
  });
  Future<ScenarioPackagePreview> inspectScenarioPackage(String path);
  Future<PackageExportResult> exportScenarioPackage({
    required String outputPath,
    String? scenarioId,
    Scenario? scenario,
  });
  Future<Scenario> importScenarioPackage(
    String path, {
    ScenarioImportMode mode = ScenarioImportMode.copy,
    String? targetScenarioId,
  });
  Future<List<TrashItem>> listTrash();
  Future<void> restoreTrash(TrashKind kind, String id);
  Future<int> purgeTrash({TrashKind? kind, String? id});
  Future<DiagnosticsSnapshot> diagnosticsSnapshot();
  Future<List<ActiveTask>> listActiveTasks();
  Future<bool> cancelTask(String taskId);
  Future<RequestUrlResponse> requestUrl(
    String url, {
    String? method,
    Map<String, String> headers = const {},
    String? body,
    int? timeoutMs,
  });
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
  });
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
  });

  // 设置、密钥与工坊
  Future<List<ProviderVm>> listProviders();
  Future<ProviderVm> saveProvider(
    ProviderVm provider, {
    String? apiKeyPlaintext,
  });
  Future<void> deleteProvider(String providerId);
  Future<ProviderVm> duplicateModelProfile(String profileId, {String? name});
  Future<List<ProviderModelOptionVm>> listProviderModels({
    required LlmBackendKindVm backend,
    required String baseUrl,
    String? profileId,
    String? apiKey,
    Map<String, String> extraHeaders = const <String, String>{},
  });
  Future<AppUpdateInfoVm> checkAppUpdate();

  // Wave 4.5A 完整生图连接 / 写词预设 / 画风预设 / 模型方案 / 5 家 TTS / MediaSettings
  Future<List<ImageConnectionVm>> listImageConnections();
  Future<ImageConnectionVm> saveImageConnection(
    ImageConnectionVm connection, {
    String? secretPlaintext,
  });
  Future<void> deleteImageConnection(String id);

  Future<List<ImagePromptPresetVm>> listImagePromptPresets();
  Future<ImagePromptPresetVm> saveImagePromptPreset(ImagePromptPresetVm preset);
  Future<void> deleteImagePromptPreset(String id);

  Future<List<ImageStylePresetVm>> listImageStyles();
  Future<ImageStylePresetVm> saveImageStyle(ImageStylePresetVm preset);
  Future<void> deleteImageStyle(String id);
  Future<ImageStylePresetVm> importStylePresetJson(String json);

  Future<List<ImageProfileVm>> listImageProfiles();
  Future<ImageProfileVm> saveImageProfile(
    ImageProfileVm profile, {
    String? secretPlaintext,
  });
  Future<void> deleteImageProfile(String id);
  Future<ImageProfileVm> bindAssetToProfileCover({
    required String assetId,
    required String profileId,
  });

  Future<List<TtsProfileVm>> listTtsProfiles();
  Future<TtsProfileVm> saveTtsProfile(
    TtsProfileVm profile, {
    String? secretPlaintext,
  });
  Future<void> deleteTtsProfile(String id);

  Future<MediaSettingsVm> loadMediaSettings();
  Future<MediaSettingsVm> saveMediaSettings(MediaSettingsVm settings);

  Future<NarrativePolicyVm> loadNarrativePolicy();
  Future<NarrativePolicyVm> saveNarrativePolicy(NarrativePolicyVm policy);
  Future<Map<String, String>> setModelBinding(
    String slotKey,
    String? profileId,
  );
  Future<ReadingAppearanceVm> loadAppearance();
  Future<ReadingAppearanceVm> saveAppearance(ReadingAppearanceVm appearance);

  Future<StorageStatsVm> loadStorageStats();
  Future<StorageStatsVm> runSafeGc();
  Future<RemoteMediaCacheStats> loadRemoteMediaCacheStats();
  Future<RemoteMediaCacheStats> clearRemoteMediaCache();
  Future<String> createLocalBackup({
    required bool encrypted,
    String? passphrase,
    String? outputPath,
  });
  Future<void> restoreLocalBackup(String path, {String? passphrase});
  Future<WebDavConfigVm> loadWebDavConfig({bool includeSnapshots = true});
  Future<WebDavConfigVm> saveWebDavConfig(
    WebDavConfigVm config, {
    String? passwordPlaintext,
  });
  Future<bool> testWebDav();
  Future<WebDavConfigVm> uploadWebDavSnapshot({
    required bool encrypted,
    String? passphrase,
  });
  Future<String> restoreWebDavSnapshot(String snapshotId, {String? passphrase});
  Future<WebDavConfigVm> deleteWebDavSnapshot(String snapshotId);

  // 开发者诊断日志环
  Future<List<DevLogEntryVm>> listDevLogs({
    DevLogCategoryVm? category,
    DevLogLevelVm? level,
    String? traceId,
    String? search,
    int? limit,
  });
  Future<void> clearDevLogs();

  // Wave 6B：开放界面扩展包 + JSON 通用分发桥 + 本地生命周期 Hook
  Future<List<PluginGroup>> listPlugins();
  Future<PluginPackagePreview> inspectPluginPackage(String path);
  Future<PackageExportResult> exportPluginPackage(
    String pluginId, {
    required String outputPath,
  });
  Future<PluginGroup> importPluginPackage(String path);
  Future<void> togglePlugin(String pluginId, bool enabled);
  Future<void> uninstallPlugin(String pluginId, {bool clearKv = false});
  Future<PluginUpdatePreview> checkPluginUpdate(String pluginId);
  Future<PluginGroup> applyPluginUpdate(String pluginId, String stagedToken);
  Future<void> cancelPluginUpdate(String pluginId, String stagedToken);
  Future<PluginGroup> reloadPluginFromDir(
    String? pluginId,
    String dir, {
    bool replaceExisting = false,
  });

  Future<List<ExtensionPackVm>> listExtensions();
  Future<ExtensionPackVm> saveExtension(ExtensionPackVm extension);
  Future<void> deleteExtension(String id);
  Future<Object?> dispatchRawRequest(Map<String, Object?> request);

  Future<List<ChangeLog>> listChangeLogs({int? limit});
  Future<void> undoChangeLog(String id, {bool force = false});
  Future<LanSyncHostStatus> startLanSyncHost({String? deviceName, int? port});
  Future<void> stopLanSyncHost();
  Future<LanSyncHostStatus> getLanSyncStatus();
  Future<List<LanSyncPeer>> discoverLanSyncPeers({int? timeoutMs});
  Future<LanSyncSummary> runLanSync({
    required String address,
    required String pairingCode,
    required LanSyncDirection direction,
  });

  Future<List<LifecycleHookVm>> listLifecycleHooks();
  Future<LifecycleHookVm> saveLifecycleHook(LifecycleHookVm hook);
  Future<void> deleteLifecycleHook(String id);
}

/// 按楼层记录的轨道与微前端快照，供 Demo 分叉时精准回退，绝不残留未来楼层状态。
class _DemoFloorState {
  const _DemoFloorState({
    required this.trackers,
    required this.microFrontendState,
  });

  final List<TrackerValueVm> trackers;
  final Map<String, Object?> microFrontendState;
}

/// 分支与书签独立世界线快照（用于 `DemoVelariaGateway` 完整隔离分叉与读档）。
class _DemoBranchSnapshot {
  const _DemoBranchSnapshot({
    required this.clockLabel,
    required this.lastExcerpt,
    required this.floorCount,
    required this.passages,
    required this.trackers,
    required this.inventory,
    required this.entities,
    required this.claims,
    required this.threads,
    required this.starMap,
    required this.recallXRay,
    required this.microFrontendState,
    this.floorHistory = const <int, _DemoFloorState>{},
    this.scenarioKv = const <String, Object?>{},
  });

  final String clockLabel;
  final String lastExcerpt;
  final int floorCount;
  final List<PassageVm> passages;
  final List<TrackerValueVm> trackers;
  final List<InventoryEntryVm> inventory;
  final List<EntityVm> entities;
  final List<ClaimVm> claims;
  final List<ThreadVm> threads;
  final StarMapProjectionVm starMap;
  final RecallXRayVm recallXRay;
  final Map<String, Object?> microFrontendState;
  final Map<int, _DemoFloorState> floorHistory;
  final Map<String, Object?> scenarioKv;

  factory _DemoBranchSnapshot.fromStage(
    StageStateVm s, {
    Map<int, _DemoFloorState> floorHistory = const <int, _DemoFloorState>{},
    Map<String, Object?> scenarioKv = const <String, Object?>{},
  }) => _DemoBranchSnapshot(
    clockLabel: s.session.clockLabel,
    lastExcerpt: s.session.lastExcerpt,
    floorCount: s.session.floorCount,
    passages: List<PassageVm>.unmodifiable(s.passages),
    trackers: List<TrackerValueVm>.unmodifiable(s.trackers),
    inventory: List<InventoryEntryVm>.unmodifiable(s.inventory),
    entities: List<EntityVm>.unmodifiable(s.entities),
    claims: List<ClaimVm>.unmodifiable(s.claims),
    threads: List<ThreadVm>.unmodifiable(s.threads),
    starMap: s.starMap,
    recallXRay: s.recallXRay,
    microFrontendState: Map<String, Object?>.unmodifiable(
      Map<String, Object?>.from(s.microFrontendState),
    ),
    floorHistory: Map<int, _DemoFloorState>.unmodifiable(
      Map<int, _DemoFloorState>.from(floorHistory),
    ),
    scenarioKv: Map<String, Object?>.unmodifiable(
      Map<String, Object?>.from(scenarioKv),
    ),
  );

  StageStateVm applyTo(
    StageStateVm base, {
    required String activeBranchName,
    required List<BranchRefVm> branches,
  }) {
    return base.copyWith(
      session: base.session.copyWith(
        activeBranchName: activeBranchName,
        clockLabel: clockLabel,
        lastExcerpt: lastExcerpt,
        floorCount: floorCount,
      ),
      passages: List<PassageVm>.from(passages),
      trackers: List<TrackerValueVm>.from(trackers),
      inventory: List<InventoryEntryVm>.from(inventory),
      entities: List<EntityVm>.from(entities),
      claims: List<ClaimVm>.from(claims),
      threads: List<ThreadVm>.from(threads),
      starMap: starMap,
      recallXRay: recallXRay,
      branches: branches,
      microFrontendState: Map<String, Object?>.from(microFrontendState),
    );
  }
}

/// 内存演示网关（显式注入供纯 UI 组件测试与无库预览使用）：
/// - 完整支持分叉与书签独立世界线快照（分叉、续写再切回主线 100% 恢复）；
/// - 支持无世界自由开局与全部删除后的安全降级；
/// - 支持按 ID 精准批量移组、划词重锚、开发者诊断日志环。
class DemoVelariaGateway implements VelariaGateway {
  final bool withPluginSuggestions;
  final Future<List<ProviderModelOptionVm>> Function({
    required LlmBackendKindVm backend,
    required String baseUrl,
    String? profileId,
    String? apiKey,
    required Map<String, String> extraHeaders,
  })?
  onListProviderModels;
  final Future<AppUpdateInfoVm> Function()? onCheckAppUpdate;

  DemoVelariaGateway({
    this.withPluginSuggestions = false,
    this.onListProviderModels,
    this.onCheckAppUpdate,
    List<PluginGroup> initialPlugins = const <PluginGroup>[],
  }) {
    _plugins.addAll(initialPlugins);
    _seedData();
  }

  int _seq = 100;
  int _logSeq = 1;
  String _nextId(String prefix) => '${prefix}_${++_seq}';

  final StreamController<GatewayBackgroundEvent> _bgController =
      StreamController<GatewayBackgroundEvent>.broadcast();
  final StreamController<({String? pluginId, String? sessionId})>
      _pluginKvController =
      StreamController<({String? pluginId, String? sessionId})>.broadcast();

  final List<CharacterVm> _characters = <CharacterVm>[];
  final List<WorldVm> _worlds = <WorldVm>[];
  final Map<String, Map<String, String>> _deletedWorldCharBindings =
      <String, Map<String, String>>{};
  final List<StyleVm> _styles = <StyleVm>[];
  final List<SkillVm> _skills = <SkillVm>[];
  final List<MediaItemVm> _media = <MediaItemVm>[];
  final Map<String, StageStateVm> _sessions = <String, StageStateVm>{};

  /// 按 `sessionId -> refId` 保存每个分支的独立正文与世界快照。
  final Map<String, Map<String, _DemoBranchSnapshot>> _branchSnapshots =
      <String, Map<String, _DemoBranchSnapshot>>{};

  /// 按 `sessionId` 维护演示模式本局剧本私有 KV（随分支快照回滚）。
  final Map<String, Map<String, Object?>> _demoScenarioKv =
      <String, Map<String, Object?>>{};

  /// 按 `sessionId -> bookmarkId` 保存不可变书签快照。
  final Map<String, Map<String, _DemoBranchSnapshot>> _bookmarkSnapshots =
      <String, Map<String, _DemoBranchSnapshot>>{};

  /// 演示模式下的单角色信念纠偏记录：`sessionId|entityId|claimId` -> `knowledgeStatus`。
  final Map<String, String> _demoEntityBeliefs = <String, String>{};

  /// 演示模式下的片场导演暂挂预审（按 `sessionId` 保留最新一份）。
  final Map<String, sdk.DirectorPreviewResult> _directorPreviews =
      <String, sdk.DirectorPreviewResult>{};

  /// 演示模式下的片场导演幕后态（按 `sessionId` 独立维护）。
  final Map<String, sdk.DirectorBackstage> _directorBackstages =
      <String, sdk.DirectorBackstage>{};
  final Map<String, bool> _directorBackstageRunning = <String, bool>{};
  final Map<String, String> _directorBackstageErrors = <String, String>{};

  /// 演示模式下的末楼同父兄弟回复候选（按 `sessionId|branchId|parentPassageId` 维护）。
  final Map<String, List<PassageVm>> _replyVariants =
      <String, List<PassageVm>>{};
  /// 经人工编辑过的段落 ID（与后端对称规则一致：不再参与同父兄弟回复候选切换）。
  final Set<String> _editedPassageIds = <String>{};

  String _backstageErrorKey(String sessionId) {
    final current = _sessions[sessionId];
    final branchId = current == null ? 'main' : _activeBranchIdOf(current);
    return '$sessionId|$branchId';
  }

  @visibleForTesting
  void setDemoDirectorBackstage(
    String sessionId,
    sdk.DirectorBackstage backstage, {
    bool? running,
    String? backstageError,
    bool clearBackstageError = false,
    bool emitEvent = true,
  }) {
    _directorBackstages[sessionId] = backstage;
    if (running != null) {
      _directorBackstageRunning[sessionId] = running;
    }
    final errKey = _backstageErrorKey(sessionId);
    if (clearBackstageError) {
      _directorBackstageErrors.remove(errKey);
    } else if (backstageError != null) {
      final trimmed = backstageError.trim();
      if (trimmed.isEmpty) {
        _directorBackstageErrors.remove(errKey);
      } else {
        _directorBackstageErrors[errKey] = trimmed;
      }
    }
    if (emitEvent && !_bgController.isClosed) {
      _bgController.add(
        GatewayBackgroundEvent(
          kind: 'director_backstage_updated',
          sessionId: sessionId,
        ),
      );
    }
  }

  @visibleForTesting
  void emitDemoDirectorBackstageUpdated(String sessionId) {
    if (!_bgController.isClosed) {
      _bgController.add(
        GatewayBackgroundEvent(
          kind: 'director_backstage_updated',
          sessionId: sessionId,
        ),
      );
    }
  }

  /// 供测试注入一次发送失败，按 `revertOnSendFailure && prePatch == null` 模拟 0 字失败自动回滚孤立用户楼。
  @visibleForTesting
  Object? nextSendFailure;

  @visibleForTesting
  bool revertOnSendFailure = true;

  /// 供测试模拟 0 字取消并由后端安全撤销孤立用户楼。
  @visibleForTesting
  bool nextSendCancelRevert = false;

  /// 按 `sessionId -> branchId -> floor` 保存逐层轨道与微前端态快照。
  final Map<String, Map<String, Map<int, _DemoFloorState>>> _floorHistory =
      <String, Map<String, Map<int, _DemoFloorState>>>{};

  final List<ProviderVm> _providers = <ProviderVm>[];
  final List<ImageConnectionVm> _imageConnections = <ImageConnectionVm>[];
  final List<ImagePromptPresetVm> _imagePromptPresets = <ImagePromptPresetVm>[];
  final List<ImageStylePresetVm> _imageStyles = <ImageStylePresetVm>[];
  final List<ImageProfileVm> _imageProfiles = <ImageProfileVm>[];
  final List<TtsProfileVm> _ttsProfiles = <TtsProfileVm>[];
  MediaSettingsVm _mediaSettings = const MediaSettingsVm(
    ttsAutoContinueNextFloor: true,
  );
  final List<DevLogEntryVm> _devLogs = <DevLogEntryVm>[];
  final List<PluginGroup> _plugins = <PluginGroup>[];
  final List<ExtensionPackVm> _extensions = <ExtensionPackVm>[];
  final List<LifecycleHookVm> _lifecycleHooks = <LifecycleHookVm>[];

  NarrativePolicyVm _policy = const NarrativePolicyVm();
  final Map<String, String> _modelBindings = <String, String>{};
  ReadingAppearanceVm _appearance = const ReadingAppearanceVm();
  StorageStatsVm _storage = const StorageStatsVm(
    storyKnowledgeBytes: 18 * 1024 * 1024,
    imageBytes: 164 * 1024 * 1024,
    audioBytes: 42 * 1024 * 1024,
    reclaimableCacheBytes: 31 * 1024 * 1024,
    mediaCount: 9,
    unreferencedAssetCount: 4,
  );
  WebDavConfigVm _webDav = const WebDavConfigVm(
    enabled: false,
    serverUrl: 'https://dav.example.com/remote.php/dav/files/velaria/',
    username: 'curator',
    remotePath: '/VelariaBackups',
    hasPassword: true,
    lastBackupLabel: '2 天前',
    snapshots: <WebDavSnapshotVm>[
      WebDavSnapshotVm(
        id: 'snap_1',
        filename: 'velaria-20261224-full.vela.enc',
        sizeBytes: 24800000,
        createdAtLabel: '12 月 24 日 21:40',
        encrypted: true,
      ),
      WebDavSnapshotVm(
        id: 'snap_2',
        filename: 'velaria-20261218-stories.vela',
        sizeBytes: 16200000,
        createdAtLabel: '12 月 18 日 09:15',
        encrypted: false,
      ),
    ],
  );

  @override
  Stream<GatewayBackgroundEvent> get backgroundEvents => _bgController.stream;

  @override
  Stream<({String? pluginId, String? sessionId})> get pluginKvChanges =>
      _pluginKvController.stream;

  @override
  Future<void> dispose() async {
    if (!_bgController.isClosed) {
      await _bgController.close();
    }
    if (!_pluginKvController.isClosed) {
      await _pluginKvController.close();
    }
  }

  void _recordLog(
    DevLogCategoryVm category,
    DevLogLevelVm level,
    String summary, {
    String? details,
    int? durationMs,
    String? traceId,
  }) {
    final id = _logSeq++;
    _devLogs.insert(
      0,
      DevLogEntryVm(
        id: id,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        category: category,
        level: level,
        traceId: traceId ?? 'demo-trace-$id',
        summary: summary,
        details: details,
        durationMs: durationMs,
      ),
    );
    if (_devLogs.length > 500) {
      _devLogs.removeRange(500, _devLogs.length);
    }
  }

  String _activeBranchIdOf(StageStateVm state) {
    final active = state.branches.where((b) => b.isActive).firstOrNull;
    if (active != null) return active.id;
    return state.branches.isEmpty ? 'main' : state.branches.first.id;
  }

  void _recordFloorState(
    String sessionId,
    String branchId,
    int floor, {
    required List<TrackerValueVm> trackers,
    required Map<String, Object?> microFrontendState,
  }) {
    _floorHistory
        .putIfAbsent(sessionId, () => <String, Map<int, _DemoFloorState>>{})
        .putIfAbsent(
          branchId,
          () => <int, _DemoFloorState>{},
        )[floor] = _DemoFloorState(
      trackers: List<TrackerValueVm>.unmodifiable(trackers),
      microFrontendState: Map<String, Object?>.unmodifiable(
        Map<String, Object?>.from(microFrontendState),
      ),
    );
  }

  static StarMapProjectionVm _filterStarMapForFloor(
    StarMapProjectionVm map,
    int headFloor,
    String clockLabel,
  ) {
    final cutNodes = map.nodes
        .where((n) => n.floor <= headFloor)
        .toList(growable: false);
    final cutNodeIds = cutNodes.map((n) => n.id).toSet();
    final cutEdges = map.edges
        .where(
          (e) =>
              e.validFromFloor <= headFloor &&
              cutNodeIds.contains(e.sourceId) &&
              cutNodeIds.contains(e.targetId),
        )
        .toList(growable: false);
    return StarMapProjectionVm(
      nodes: cutNodes,
      edges: cutEdges,
      minFloor: map.minFloor,
      maxFloor: headFloor,
      clockLabel: clockLabel,
    );
  }

  RecallXRayVm _filterRecallForFloor(
    RecallXRayVm recall,
    StarMapProjectionVm cutStarMap,
    int headFloor,
  ) {
    final cutNodeIds = cutStarMap.nodes.map((n) => n.id).toSet();
    final cutEdgeIds = cutStarMap.edges.map((e) => e.id).toSet();
    final cutCandidates = recall.candidates
        .where((c) => c.floor <= headFloor && cutNodeIds.contains(c.nodeId))
        .toList(growable: false);
    final cutSeeds = recall.seedNodeIds.where(cutNodeIds.contains).toSet();
    final cutActiveNodes = recall.activeNodeIds
        .where(cutNodeIds.contains)
        .toSet();
    final cutActiveEdges = recall.activeEdgeIds
        .where(cutEdgeIds.contains)
        .toSet();
    final tokenUsed = cutCandidates.isEmpty
        ? (cutStarMap.nodes.length * 45).clamp(0, recall.tokenBudget)
        : (cutCandidates.where((c) => c.included).length * 160).clamp(
            0,
            recall.tokenBudget,
          );
    return RecallXRayVm(
      recallId: _nextId('rec'),
      tokenBudget: recall.tokenBudget,
      tokenUsed: tokenUsed,
      seedNodeIds: cutSeeds.isEmpty && cutNodeIds.isNotEmpty
          ? <String>{cutNodeIds.first}
          : cutSeeds,
      activeNodeIds: cutActiveNodes.isEmpty && cutNodeIds.isNotEmpty
          ? <String>{cutNodeIds.first}
          : cutActiveNodes,
      activeEdgeIds: cutActiveEdges,
      candidates: cutCandidates,
    );
  }

  static List<String> _suggestionsFromPassages(List<PassageVm> passages) {
    if (passages.isEmpty) return const <String>[];
    return passages.last.actionSuggestions
        .map((s) => (s.promptText ?? s.label).trim())
        .where((text) => text.isNotEmpty)
        .toList(growable: false);
  }

  static Map<String, Object?> _enrichMicroFrontendState({
    required Map<String, Object?> flat,
    required String clockLabel,
    required List<TrackerValueVm> trackers,
    required List<EntityVm> entities,
    required List<ThreadVm> threads,
    List<ClaimVm> claims = const <ClaimVm>[],
    bool epistemicStrict = true,
    String? sessionId,
    String? workId,
    String? headCommitId,
    Map<String, String>? dataAssets,
    List<String> suggestions = const <String>[],
    String presentation = 'inline',
    String? initialTab,
  }) {
    final visibleClaims = <Map<String, Object?>>[
      for (final c in claims)
        if (!epistemicStrict || c.visibleToActor)
          <String, Object?>{
            'id': c.id,
            'subjectEntityId': c.subject,
            'predicate': c.predicate,
            'value': c.value,
            'summary': formatClaimBriefSummary(c.subject, c.predicate, c.value),
            'confirmed': c.confirmed,
          },
    ];
    return <String, Object?>{
      ...flat,
      'sessionId': ?sessionId,
      'workId': ?workId,
      'headCommitId': ?headCommitId,
      if (!flat.containsKey('kvRevision')) 'kvRevision': 0,
      'dataAssets': ?dataAssets,
      'time': clockLabel,
      'suggestions': List<String>.unmodifiable(suggestions),
      'trackers': trackers
          .map(
            (t) => <String, Object?>{
              'key': t.defId,
              'label': t.label,
              'value': t.kind == TrackerKind.numeric
                  ? t.numericValue.round()
                  : t.textValue,
              'max': t.kind == TrackerKind.numeric ? t.max : null,
              'unit': t.unit,
              'kind': t.kind.name,
            },
          )
          .toList(growable: false),
      'entities': entities
          .map(
            (e) => <String, Object?>{
              'id': e.id,
              'name': e.name,
              'kind': e.kind,
              'description': e.summary,
              'present': e.presentInScene,
              'characterId': e.characterId,
            },
          )
          .toList(growable: false),
      'claims': visibleClaims,
      'threads': threads
          .map(
            (th) => <String, Object?>{
              'id': th.id,
              'title': th.title,
              'status': th.status == '已结算' || th.status == '已推进'
                  ? 'resolved'
                  : (th.status == '静默'
                        ? 'dormant'
                        : (th.status == '已搁置' ? 'abandoned' : 'open')),
              'summary': th.summary,
              'deadline': th.dueClockLabel,
            },
          )
          .toList(growable: false),
      'presentation': presentation,
      'initialTab': initialTab,
    };
  }

  String _scenarioNamespaceFor(StageStateVm stage) {
    final scenario = stage.session.snapshot?.scenarioSnapshot;
    if (scenario != null && scenario.workId.trim().isNotEmpty) {
      return 'scenario:${scenario.workId.trim()}';
    }
    if (scenario != null && scenario.id.trim().isNotEmpty) {
      return 'scenario:${scenario.id.trim()}';
    }
    final sid = stage.session.snapshot?.scenarioId;
    if (sid != null && sid.trim().isNotEmpty) {
      return 'scenario:${sid.trim()}';
    }
    return 'scenario:${stage.session.id}';
  }

  void _applyDemoScenarioKvPatch(
    String sessionId,
    StageStateVm stage,
    List<KvPatchItem> kvPatch,
  ) {
    if (kvPatch.isEmpty) return;
    final store = _demoScenarioKv.putIfAbsent(
      sessionId,
      () => <String, Object?>{},
    );
    for (final item in kvPatch) {
      if (item.value == null) {
        store.remove(item.key);
      } else {
        store[item.key] = item.value;
      }
    }
    if (!_pluginKvController.isClosed) {
      _pluginKvController.add((
        pluginId: _scenarioNamespaceFor(stage),
        sessionId: sessionId,
      ));
    }
  }

  StageStateVm _applyDemoCognitivePatch(
    StageStateVm current,
    sdk.CognitivePatch? patch,
  ) {
    if (patch == null) return current;
    var trackers = current.trackers;
    final nextClaims = List<ClaimVm>.from(current.claims);
    final nextEntities = List<EntityVm>.from(current.entities);
    for (final e in patch.entities) {
      final idx = nextEntities.indexWhere((x) => x.id == e.id);
      final mapped = EntityVm(
        id: e.id.isNotEmpty ? e.id : _nextId('ent'),
        name: e.name,
        kind: e.kind.isEmpty ? '实体' : e.kind,
        summary: e.description,
        presentInScene: e.visibility == sdk.Visibility.public,
        characterId: e.characterId,
      );
      if (idx >= 0) {
        nextEntities[idx] = mapped;
      } else {
        nextEntities.add(mapped);
      }
    }
    for (final c in patch.claims) {
      if (c.predicate.startsWith('tracker:')) {
        final key = c.predicate.substring('tracker:'.length);
        trackers = trackers
            .map((t) {
              if (t.defId != key) return t;
              if (t.kind == TrackerKind.numeric) {
                final parsed = double.tryParse(c.value);
                if (parsed == null) return t;
                final clamped = parsed.clamp(t.min, t.max);
                return t.copyWith(
                  numericValue: clamped,
                  delta: clamped - t.numericValue,
                );
              }
              return t.copyWith(textValue: c.value);
            })
            .toList(growable: false);
      } else {
        nextClaims.add(
          ClaimVm(
            id: c.id.isNotEmpty ? c.id : _nextId('cl'),
            subject: c.subjectEntityId,
            predicate: c.predicate,
            value: c.value,
            floor: current.passages.length,
            confirmed: c.confirmed,
            visibleToActor: c.visibility == sdk.Visibility.public,
          ),
        );
      }
    }
    final headId = _nextId('commit');
    final scenario = current.session.snapshot?.scenarioSnapshot;
    return current.copyWith(
      trackers: trackers,
      entities: nextEntities,
      claims: nextClaims,
      headCommitId: headId,
      microFrontendState: _enrichMicroFrontendState(
        flat: current.microFrontendState,
        clockLabel: current.session.clockLabel,
        trackers: trackers,
        entities: nextEntities,
        threads: current.threads,
        claims: nextClaims,
        epistemicStrict: current.epistemicStrict,
        sessionId: current.session.id,
        workId: scenario?.workId ?? '',
        headCommitId: headId,
        dataAssets: scenario?.namedDataAssets ?? const <String, String>{},
        suggestions: _suggestionsFromPassages(current.passages),
      ),
    );
  }

  sdk.WorldState _buildDemoWorldState(StageStateVm stage) {
    final scenario = stage.session.snapshot?.scenarioSnapshot;
    final defsByKey = <String, sdk.TrackerDef>{
      for (final d in scenario?.trackers ?? const <sdk.TrackerDef>[]) d.key: d,
    };
    return sdk.WorldState(
      headCommitId: stage.resolvedHeadCommitId,
      time: stage.session.clockLabel,
      depth: stage.passages.length,
      uiBundleAssetId: scenario?.uiBundleAssetId,
      trackers: stage.trackers
          .map((t) {
            final def =
                defsByKey[t.defId] ??
                sdk.TrackerDef(
                  key: t.defId,
                  label: t.label,
                  kind: t.kind == TrackerKind.numeric
                      ? sdk.TrackerKind.bar
                      : sdk.TrackerKind.text,
                  min: t.kind == TrackerKind.numeric ? t.min.round() : null,
                  max: t.kind == TrackerKind.numeric ? t.max.round() : null,
                  unit: t.unit ?? '',
                );
            return sdk.TrackerState(
              definition: def,
              value: t.kind == TrackerKind.numeric
                  ? t.numericValue
                  : t.textValue,
            );
          })
          .toList(growable: false),
      entities: stage.entities
          .map(
            (e) => sdk.Entity(
              id: e.id,
              name: e.name,
              kind: e.kind,
              description: e.summary,
              visibility: e.presentInScene
                  ? sdk.Visibility.public
                  : sdk.Visibility.secret,
              characterId: e.characterId,
            ),
          )
          .toList(growable: false),
      claims: stage.claims
          .map(
            (c) => sdk.Claim(
              id: c.id,
              subjectEntityId: c.subject,
              predicate: c.predicate,
              value: c.value,
              depth: c.floor,
              confirmed: c.confirmed,
              visibility: c.visibleToActor
                  ? sdk.Visibility.public
                  : sdk.Visibility.secret,
            ),
          )
          .toList(growable: false),
      threads: stage.threads
          .map(
            (th) => sdk.Thread(
              id: th.id,
              title: th.title,
              kind: th.kind,
              summary: th.summary,
              deadline: th.dueClockLabel,
              status: switch (th.status) {
                '已推进' || '已结算' => sdk.ThreadStatus.resolved,
                '静默' => sdk.ThreadStatus.dormant,
                '已搁置' => sdk.ThreadStatus.abandoned,
                _ => sdk.ThreadStatus.open,
              },
              evidenceClaimIds: th.evidenceClaimIds,
              clockKind: th.clockKind,
              pressure: th.pressure,
              pressureMax: th.pressureMax,
              triggerCondition: th.triggerCondition,
            ),
          )
          .toList(growable: false),
    );
  }

  void _commitActiveBranchState(String sessionId, StageStateVm next) {
    final activeRef = next.branches.where((b) => b.isActive).firstOrNull;
    var updated = next;
    if (activeRef != null && !activeRef.isBookmark) {
      final headFloor = next.passages.isEmpty ? 1 : next.passages.last.floor;
      final nextBranches = next.branches
          .map(
            (b) => b.id == activeRef.id
                ? BranchRefVm(
                    id: b.id,
                    name: b.name,
                    isBookmark: false,
                    headFloor: headFloor,
                    clockLabel: next.session.clockLabel,
                    updatedAtLabel: '刚刚',
                    excerpt: next.passages.isEmpty
                        ? b.excerpt
                        : next.passages.last.content,
                    isActive: true,
                    parentName: b.parentName,
                  )
                : b,
          )
          .toList(growable: false);
      updated = next.copyWith(branches: nextBranches);
      _branchSnapshots.putIfAbsent(
        sessionId,
        () => <String, _DemoBranchSnapshot>{},
      )[activeRef.id] = _DemoBranchSnapshot.fromStage(
        updated,
        scenarioKv: _demoScenarioKv[sessionId] ?? const <String, Object?>{},
      );
      _recordFloorState(
        sessionId,
        activeRef.id,
        headFloor,
        trackers: updated.trackers,
        microFrontendState: updated.microFrontendState,
      );
    }
    _sessions[sessionId] = updated;
  }

  void _seedData() {
    const shopLedgerHtml = '''
<!DOCTYPE html>
<html>
<head><title>雾港旧书店账簿</title></head>
<body>
  <div class="ledger">
    <h3>潮雾夜值班牌</h3>
    <p>根据当前潮汐与炉火状态，快速触发店内交互。</p>
  </div>
</body>
</html>''';

    _characters.addAll(<CharacterVm>[
      const CharacterVm(
        id: 'char_shen',
        name: '沈清梧',
        subtitle: '雾港旧书店掌柜',
        group: '雾港',
        aliases: <String>['沈掌柜', '清梧'],
        avatarAssetId: 'shen_amber_portrait',
        referenceAssetIds: <String>[
          'shen_amber_portrait',
          'shen_lantern_study',
        ],
        defaultWorldId: 'world_wugang',
        profileMarkdown: '''## 人物小传
在雾港旧码头拐角经营「潮声旧书店」已有七年。门前常年挂一盏黄铜防风马灯，灯油混着松脂与陈年纸页气味。

## 性格与行事
- 语速温缓，总在翻页或沏茶的停顿间看穿来客的迟疑；
- 表面只收古籍与航海图，暗地替失踪船员保管不能见光的火漆信；
- 极厌恶无礼打探，却对真正守诺的人留一盏不熄的夜灯。''',
        openings: <String>[
          '铜铃在湿冷的海雾里轻响了一声。沈清梧没有立刻抬头，只用竹镇纸压住半卷发潮的《潮汐志》，将柜台上的青瓷茶盏往前推了半寸：「外头起大雾了。你要找旧书，还是找昨夜没靠岸的那条船？」',
          '雨点拍打着百叶木窗。书店里只剩煤油灯发出细微的噼啪声，沈清梧把一封边缘泛盐霜的火漆信按在账簿下，抬眼打量浑身湿透的你：「比我想的来得晚了半刻钟。」',
        ],
        appearance: '身形清瘦修长，乌发松挽以一支磨损的黄铜发簪，眼尾略带倦意却极清明，指尖常沾微淡墨痕。',
        outfits: <String, String>{
          '晨间': '靛青苎麻长衫，外罩浅驼色羊毛针织开衫，袖口挽至小臂。',
          '雨夜': '深墨绿防水蜡布长风衣，立领微竖，腰间系一枚黄铜怀表链。',
          '正装': '鸦青立领盘扣长袍，素色丝巾压襟，衣角缀暗纹海浪绣线。',
        },
        voiceName: '江南微倦 · 女中音',
        voiceEmotionHint: '轻声、从容，偶带微不可察的试探与叹息',
        trackers: <TrackerDefVm>[
          TrackerDefVm(
            id: 'tr_trust',
            label: '掌柜信任',
            kind: TrackerKind.numeric,
            min: 0,
            max: 100,
            initialNumeric: 68,
            tone: VelaBadgeTone.gold,
          ),
          TrackerDefVm(
            id: 'tr_alert',
            label: '雾港警觉',
            kind: TrackerKind.numeric,
            min: 0,
            max: 100,
            initialNumeric: 24,
            tone: VelaBadgeTone.terracotta,
          ),
          TrackerDefVm(
            id: 'tr_fog',
            label: '潮雾浓度',
            kind: TrackerKind.text,
            initialText: '重雾 · 能见度十步',
            tone: VelaBadgeTone.entity,
          ),
          TrackerDefVm(
            id: 'tr_coins',
            label: '旧港银币',
            kind: TrackerKind.numeric,
            min: 0,
            max: 100,
            initialNumeric: 34,
            unit: '枚',
            tone: VelaBadgeTone.loop,
          ),
        ],
        uiBundleHtml: shopLedgerHtml,
        uiBundleTitle: '潮声书店 · 夜班账牌',
        updatedAtLabel: '10 分钟前',
      ),
      const CharacterVm(
        id: 'char_lu',
        name: '陆闻舟',
        subtitle: '潮汐司检疫官',
        group: '雾港',
        aliases: <String>['陆检疫官'],
        avatarAssetId: 'lu_rain_pier',
        referenceAssetIds: <String>['lu_rain_pier'],
        defaultWorldId: 'world_wugang',
        profileMarkdown: '''## 人物小传
潮汐司最年轻的夜巡检疫官，负责核验所有越雾进港船只的舱单与人员名单。

## 性格与行事
- 冷静克制，极擅长从细枝末节里核对时间线漏洞；
- 口袋里永远备着一枚走时极准的银壳秒表与半包受潮火柴。''',
        openings: <String>[
          '码头探照灯的冷白光扫过湿滑石阶。陆闻舟合上手里的检疫簿，皮手套扣紧风衣纽扣：「三号泊位今夜封港，先生怎么偏偏从书店后巷走过来？」',
        ],
        appearance: '眉骨锋利，常穿深灰呢料检疫制服，短发被海风吹得微乱，眼神沉静锐利。',
        outfits: <String, String>{
          '晨间': '深灰双排扣检疫常服，左胸别潮汐司铜徽。',
          '雨夜': '黑色油布雨斗篷，手提防风煤气灯与牛皮卷宗夹。',
          '正装': '藏蓝礼服大衣，白手套，肩章嵌银线浪纹。',
        },
        voiceName: '冷峻低沉 · 男中音',
        voiceEmotionHint: '平稳短促，审问时放慢尾音',
        trackers: <TrackerDefVm>[
          TrackerDefVm(
            id: 'tr_lu_trust',
            label: '官方信任',
            kind: TrackerKind.numeric,
            min: 0,
            max: 100,
            initialNumeric: 40,
            tone: VelaBadgeTone.entity,
          ),
          TrackerDefVm(
            id: 'tr_lu_suspicion',
            label: '嫌疑指数',
            kind: TrackerKind.numeric,
            min: 0,
            max: 100,
            initialNumeric: 55,
            tone: VelaBadgeTone.danger,
          ),
        ],
        updatedAtLabel: '昨天',
      ),
      const CharacterVm(
        id: 'char_bailu',
        name: '白露',
        subtitle: '老街纸灯修复师',
        group: '纯文学',
        aliases: <String>['白师傅'],
        avatarAssetId: 'bailu_paper_lamp',
        defaultWorldId: 'world_qinglan',
        profileMarkdown: '''## 人物小传
独居在青岚旧邸偏院的纸灯修复师，专为百年老宅修补褪色的宣纸宫灯与竹骨。

## 性格与行事
- 话少而笃定，认为每盏旧灯里都留着上一任主人的影子；
- 这是一张纯净文学剧本卡：无数值轨道与微前端面板，舞台呈 100% 舒朗书页。''',
        openings: <String>[
          '院中桂花刚落过一阵细雨。白露伏在长案前用浆糊匀开薄如蝉翼的竹纸，听见木门轻响，只温声道：「灯骨还没干透，进来先烤烤手吧。」',
        ],
        appearance: '素净柔和，眉目如水墨勾勒，手腕系一条淡赭色麻绳，衣袖常带淡淡松烟与桂香。',
        outfits: <String, String>{
          '晨间': '月白棉布短衫配青灰围裙，腰间别细竹刀。',
          '雨夜': '茶褐夹棉披肩，提一盏自制的双层素纱灯。',
          '正装': '浅青色暗花长裙，素银耳坠。',
        },
        voiceName: '温润清浅 · 叙事女声',
        voiceEmotionHint: '轻柔如夜雨读信',
        updatedAtLabel: '3 天前',
      ),
    ]);

    _worlds.addAll(<WorldVm>[
      const WorldVm(
        sdk.World(
          id: 'world_wugang',
          name: '雾港 · 盐与旧书之城',
          group: '雾港',
          premise: '一座建在陡峭海蚀崖上的旧港城。每逢朔望大潮，咸湿浓雾便从灯塔外海涌入石板巷陌；港口由潮汐司管控航道，旧城区则隐匿着靠古籍、密信与走私情报维生的地下脉络。',
          calendar: sdk.CalendarConfig(eraName: '雾历 · 潮汐双刻（晨潮 / 暮雾 / 深夜）'),
          seedEntities: [
            sdk.WorldSeedEntity(name: '潮声旧书店（地点 · 旧码头拐角）'),
            sdk.WorldSeedEntity(name: '潮汐司（势力 · 港口检疫与封航机构）'),
            sdk.WorldSeedEntity(name: '失踪的「白鹭号」邮船（线索核心）'),
            sdk.WorldSeedEntity(name: '三号旧泊位灯塔（地点 · 雾夜禁区）'),
          ],
          seedFacts: [
            sdk.WorldSeedFact(value: '「白鹭号」邮船已在浓雾中失联四十八小时，潮汐司对外宣称仅是延迟靠岸。'),
            sdk.WorldSeedFact(value: '沈清梧私下保管着一封盖有双锚火漆印的信件。'),
            sdk.WorldSeedFact(value: '入夜后三号泊位戒严，没有通行铜牌不得靠近灯塔。'),
          ],

          seedThreads: [
            sdk.Thread(title: '离场局势：潮汐司巡逻队将在第 4 日子时清查旧码头商铺'),
            sdk.Thread(title: '伏笔：双锚火漆信真正的收件人尚未现身'),
          ],
        ),
        updatedAtLabel: '2 小时前',
      ),
      const WorldVm(
        sdk.World(
          id: 'world_qinglan',
          name: '青岚旧邸',
          group: '悬疑',
          premise: '依山而建的晚清大宅，因修缮老宅家谱而聚拢了几位旧识。连绵秋雨冲断了出山木桥，宅中尘封二十年的账簿与旧灯谜逐一浮现。',
          calendar: sdk.CalendarConfig(eraName: '秋分 · 阴历时辰'),
          seedEntities: [
            sdk.WorldSeedEntity(name: '青岚正堂'),
            sdk.WorldSeedEntity(name: '偏院纸灯工坊'),
            sdk.WorldSeedEntity(name: '断桥山道'),
          ],
          seedFacts: [sdk.WorldSeedFact(value: '出山木桥昨夜被山洪冲毁，至少三日后才能通车。')],
          seedThreads: [sdk.Thread(title: '伏笔：藏在旧宫灯夹层里的地契残页')],
        ),
        updatedAtLabel: '4 天前',
      ),
    ]);

    _styles.addAll(<StyleVm>[
      StyleVm(
        id: 'style_immersive',
        isDefault: true,
        name: '克制叙事',
        group: '默认',
        summary: '用简体中文，以角色能感知的细节推进故事。',
        instructions: '用简体中文，以角色能感知的细节推进故事。',
        axes: demoStyleCatalog.axes,
        blocks: const <StyleBlockVm>[
          StyleBlockVm(
            id: 'blk_sensory',
            title: '感官与动作细节',
            enabled: true,
            content: '多写人物可感知的细微动作、眼神、停顿、光线与声音，用具体细节替代直白形容词。',
          ),
          StyleBlockVm(
            id: 'blk_dialogue',
            title: '对白自然与留白',
            enabled: true,
            content: '对白贴合人物性格与当下情绪，段落结尾留出自然互动空间，不替玩家做决定或代写玩家反应。',
          ),
          StyleBlockVm(
            id: 'blk_pov',
            title: '第三人称近距视角',
            enabled: false,
            content: '使用第三人称限知视角叙述，紧贴主角当下所见所闻，不提前透露角色不知情的信息。',
          ),
          StyleBlockVm(
            id: 'blk_pacing',
            title: '慢节奏心理刻画',
            enabled: false,
            content: '放缓叙事节奏，重点铺陈人物内心拉扯、潜台词与情绪余韵。',
          ),
        ],
      ),
      const StyleVm(
        id: 'style_rain_ink',
        name: '晚唐烟雨工笔',
        group: '雾港',
        summary: '细腻感官、克制留白、冷暖光线对比',
        instructions:
            '以克制而具象的感官描写推进叙事：关注潮气、木香、灯影与细微停顿；对话简练有潜台词，绝不过度抒情或替玩家越权行动。',
      ),
      const StyleVm(
        id: 'style_harbor_noir',
        name: '冷峻海港侦探',
        group: '悬疑',
        summary: '短句节奏、物证细节、时间线严密',
        instructions: '采用干净利落的短句与冷硬视角，强调动作细节、时间线索与神态破绽，保留悬念张力。',
      ),
      const StyleVm(
        id: 'style_modern_stage',
        name: '克制现代剧场',
        group: '纯文学',
        summary: '生活流对白、轻盈呼吸感、零雕琢',
        instructions: '去除华丽辞藻，以自然松弛的当代汉语书写日常交流与微妙心绪流转。',
      ),
    ]);

    _skills.addAll(<SkillVm>[
      const SkillVm(
        id: 'skill_tide',
        name: '雾港潮汐推演',
        group: '雾港',
        triggerHint: '涉及港口航道、涨落潮时间、渡船通行或雾锁戒严时读取',
        instructions: '''# 雾港潮汐规则
- 每日两潮：卯时涨潮、酉时退潮，朔望日潮差放大三成；
- 重雾时段（能见度不足十步）渡船停航，仅持潮汐司黄铜灯牌可走小艇。''',
      ),
      const SkillVm(
        id: 'skill_book_auth',
        name: '旧书古籍鉴真',
        group: '雾港',
        triggerHint: '检视火漆信、古籍水印、纸张盐霜或伪造印章时读取',
        instructions: '''# 鉴真要点
- 真海运火漆掺入松烟，遇热微有松香而不刺鼻；
- 潮汐司公文纸背光可见双浪暗纹，民间仿纸纹路发虚。''',
      ),
      const SkillVm(
        id: 'skill_subtext',
        name: '潜台词微调',
        group: '纯文学',
        triggerHint: '角色彼此试探、回避核心问题或需要含蓄表达情绪时读取',
        instructions: '''# 潜台词书写约束
- 优先通过手部动作、视线停顿与器物触碰传达未说出口的态度；
- 每次回答保留一个自然可承接的细节钩子。''',
      ),
    ]);

    final passage1Text =
        '暮色沉进雾港的石板巷。潮声旧书店门前的黄铜马灯在湿冷海雾里晕开一圈暖金光斑，玻璃橱窗上凝满细密水珠。推门而入，铜铃轻响，陈年竹纸与松脂茶香扑面而来。';
    final quote1 = '黄铜马灯在湿冷海雾里晕开一圈暖金光斑';
    final quoteStart = passage1Text.indexOf(quote1);
    final quoteEnd = quoteStart + quote1.length;

    const cand1 = IllustrationCandidateVm(
      id: 'med_illus_1a',
      assetId: 'shen_lantern_study',
      quote: '黄铜马灯在湿冷海雾里晕开一圈暖金光斑',
      positivePrompt: 'warm brass storm lantern glowing in misty harbor bookshop window, wet cobblestones, amber rim light, painterly editorial illustration',
      negativePrompt: 'harsh neon, plastic texture, cluttered text',
      modelName: 'NovelAI Diffusion V4.5',
      styleName: '暖灯水粉手绘',
      seed: 40928174,
      width: 1280,
      height: 800,
      generationDuration: Duration(milliseconds: 3400),
      isStarred: true,
      lineageOperation: 'generate',
    );
    const cand2 = IllustrationCandidateVm(
      id: 'med_illus_1b',
      assetId: 'lu_rain_pier',
      quote: '黄铜马灯在湿冷海雾里晕开一圈暖金光斑',
      positivePrompt: 'misty harbor alley dusk, warm brass lantern reflection on rain-soaked slate, quiet bookstore entrance, cinematic oil wash',
      negativePrompt: 'oversaturated, modern signage',
      modelName: 'NovelAI Diffusion V4.5',
      styleName: '冷雾电影油画',
      seed: 40928991,
      width: 1280,
      height: 800,
      generationDuration: Duration(milliseconds: 3900),
      lineageOperation: 'img2img',
      parentMediaId: 'med_illus_1a',
      parentLabel: '初稿 · 暖灯书窗',
    );

    final mainPassages = <PassageVm>[
      PassageVm(
        id: 'p_1',
        floor: 1,
        kind: StoryPassageKind.narration,
        isOpening: true,
        content: passage1Text,
        savedAnchors: <StoryAnnotationAnchor>[
          StoryAnnotationAnchor(
            id: 'anc_lantern',
            start: quoteStart,
            end: quoteEnd,
            isSaved: true,
            preview: quote1,
          ),
        ],
        illustrations: const <IllustrationVm>[
          IllustrationVm(
            id: 'illus_1',
            passageId: 'p_1',
            anchorId: 'anc_lantern',
            quote: '黄铜马灯在湿冷海雾里晕开一圈暖金光斑',
            candidates: <IllustrationCandidateVm>[cand1, cand2],
            activeIndex: 0,
          ),
        ],
        audioLine: const AudioLineVm(
          id: 'aud_1',
          passageId: 'p_1',
          speakerName: '旁白',
          voiceName: '温润书卷 · 旁白',
          duration: Duration(seconds: 7),
        ),
      ),
      const PassageVm(
        id: 'p_2',
        floor: 2,
        kind: StoryPassageKind.dialogue,
        speakerName: '沈清梧',
        speakerSubtitle: '雾港旧书店掌柜',
        speakerAvatarAssetId: 'shen_amber_portrait',
        thinking: '来客踩着退潮前最后半刻钟进门，衣摆溅了三号泊位特有的灰泥。先递一盏热茶试探对方来意，不直接暴露火漆信的来历。',
        content: '沈清梧没有立刻抬头，只用竹镇纸压住半卷发潮的《潮汐志》，将柜台上的青瓷茶盏往前推了半寸：「外头起大雾了。你要找旧书，还是找昨夜没靠岸的那条船？」',
        audioLine: AudioLineVm(
          id: 'aud_2',
          passageId: 'p_2',
          speakerName: '沈清梧',
          voiceName: '江南微倦 · 女中音',
          duration: Duration(seconds: 8),
        ),
        evolution: EvolutionSummaryVm(
          worldChangesCount: 2,
          toolCallCount: 1,
          changeHighlights: <String>[
            '确认实体在场：沈清梧（潮声旧书店柜台后）',
            '记录事实：外海起大雾，昨夜邮船尚未靠岸',
          ],
          toolTraces: <String>['世界状态核验 → 第 3 日 · 暮色 · 重雾'],
        ),
      ),
      const PassageVm(
        id: 'p_3',
        floor: 3,
        kind: StoryPassageKind.player,
        speakerName: '我',
        content: '我掸落袖口的水汽，从大衣内袋取出那枚被海水浸得发软的火漆信封，轻轻放到茶盏旁：「有人托我把它交给潮声书店的掌柜。」',
      ),
      PassageVm(
        id: 'p_4',
        floor: 4,
        kind: StoryPassageKind.dialogue,
        speakerName: '沈清梧',
        speakerSubtitle: '雾港旧书店掌柜',
        speakerAvatarAssetId: 'shen_amber_portrait',
        content: '她的指尖在火漆边缘停了半息，眼底那层漫不经心的倦意顷刻褪去。沈清梧反手落了门闩，低声道：「这封火漆信上的双锚印，可不是邮船寻常的章子。陆检疫官的人若顺着脚印摸过来，你我今晚都得留在港里喝西北风——进里屋说。」',
        audioLine: AudioLineVm(
          id: 'aud_4',
          passageId: 'p_4',
          annotationId: 'ann_aud_4',
          speakerName: '沈清梧',
          voiceName: '江南微倦 · 女中音',
          duration: Duration(seconds: 10),
          spokenText:
              '这封火漆信上的双锚印，可不是邮船寻常的章子。陆检疫官的人若顺着脚印摸过来，你我今晚都得留在港里喝西北风——进里屋说。',
          expressiveText: '[soft tone] 这封火漆信上的双锚印，可不是邮船寻常的章子。[pause] 陆检疫官的人若顺着脚印摸过来，你我今晚都得留在港里喝西北风——<whisper>进里屋说。</whisper>',
          expressiveDialect: ExpressiveDialectVm.fishAudio,
          emotion: 'whisper',
          direction: '压低声音、警惕停顿',
        ),
        evolution: EvolutionSummaryVm(
          worldChangesCount: 3,
          toolCallCount: 3,
          diceRolls: <DiceRollRecord>[
            DiceRollRecord(
              expression: '1d100',
              total: 28,
              rolls: <int>[28],
              label: '鉴真检定',
              outcome: DiceRollOutcome.success,
            ),
          ],
          changeHighlights: <String>[
            '玩法轨道：掌柜信任 +6（62 → 68）',
            '玩法轨道：雾港警觉 -4（28 → 24）',
            '新增认知：沈清梧已目睹双锚火漆信，确信其非寻常邮船信件',
          ],
          toolTraces: <String>[
            '读取技艺：旧书古籍鉴真',
            '鉴真检定掷骰：28（成功）',
            '更新轨道：掌柜信任 +6、雾港警觉 -4',
          ],
        ),
        directorBrief: sdk.DirectorBrief(
          beat: sdk.StageBeat.liveScene,
          sceneAnchor: '第 3 日暮色 · 雾港旧书店柜台前，沈清梧与玩家隔案相对。',
          dramaticFocus: '顺势落到双锚火漆信的来历与进里屋避风头的张力，不抢先替玩家做决定。',
          adjudication: '古籍鉴真检定 1d100=28（成功），辨认出并非邮船寻常印章。',
          riskGuards: <String>['保持沈清梧谨慎克制，避免无依据讨好或直接泄密'],
          preloadedSkills: <String>['旧书古籍鉴真'],
          trackerSummary: <String>['掌柜信任 +6', '雾港警觉 -4'],
          usedModel: 'deepseek-chat',
          elapsedMs: 420,
          degraded: false,
        ),
        actionSuggestions: !withPluginSuggestions
            ? const []
            : <ActionSuggestionItem>[
                ActionSuggestionItem(
                  id: 'sug_1',
                  label: '随她进里屋拆信',
                  promptText: '我点头收起怀表，随沈清梧挑开布帘走进里屋，顺手将湿透的外套搭在木椅背上。',
                ),
                ActionSuggestionItem(
                  id: 'sug_2',
                  label: '追问双锚印的来历',
                  promptText: '我没有立刻挪步，指腹点着信封上的双锚火漆：「在进里屋前，你先告诉我这印记归谁管。」',
                ),
                ActionSuggestionItem(
                  id: 'sug_3',
                  label: '留意窗外巷口动静',
                  promptText: '我走到百叶窗缝前向外望去，确认雾气里是否真的有潮汐司提灯巡查的身影。',
                ),
              ],
      ),
    ];

    final mainSession = StageStateVm(
      session: SessionSummaryVm(
        snapshot: sdk.Session(
          id: 'sess_wugang_1',
          scenarioSnapshot: _withDefaultStyle(const Scenario()),
          styleId: _styles.first.id,
          styleOverride: _styles.first.toSdk(),
        ),
        id: 'sess_wugang_1',
        title: '雾港书店 · 潮雾来信',
        characterId: 'char_shen',
        characterName: '沈清梧',
        characterSubtitle: '雾港旧书店掌柜',
        worldId: 'world_wugang',
        worldName: '雾港 · 盐与旧书之城',
        clockLabel: '第 3 日 · 暮色',
        lastExcerpt: '「这封火漆信上的双锚印，可不是邮船寻常的章子。」',
        floorCount: 4,
        updatedAtLabel: '刚刚',
        activeBranchName: 'main',
        avatarAssetId: 'shen_amber_portrait',
        hasTrackers: true,
        hasMicroFrontend: true,
      ),
      activeModelId: 'llm_deepseek',
      epistemicStrict: true,
      enableAgentTools: false,
      enableDirector: false,
      passages: mainPassages,
      trackers: const <TrackerValueVm>[
        TrackerValueVm(
          defId: 'tr_trust',
          label: '掌柜信任',
          kind: TrackerKind.numeric,
          numericValue: 68,
          min: 0,
          max: 100,
          delta: 6,
          tone: VelaBadgeTone.gold,
        ),
        TrackerValueVm(
          defId: 'tr_alert',
          label: '雾港警觉',
          kind: TrackerKind.numeric,
          numericValue: 24,
          min: 0,
          max: 100,
          delta: -4,
          tone: VelaBadgeTone.terracotta,
        ),
        TrackerValueVm(
          defId: 'tr_fog',
          label: '潮雾浓度',
          kind: TrackerKind.text,
          textValue: '重雾 · 十步之外难辨人影',
          deltaLabel: '加深',
          tone: VelaBadgeTone.entity,
        ),
        TrackerValueVm(
          defId: 'tr_coins',
          label: '旧港银币',
          kind: TrackerKind.numeric,
          numericValue: 34,
          min: 0,
          max: 100,
          unit: '枚',
          tone: VelaBadgeTone.loop,
        ),
      ],
      inventory: const <InventoryEntryVm>[
        InventoryEntryVm(
          id: 'inv_letter',
          name: '双锚火漆信',
          quantity: 1,
          category: '关键证物',
          description: '信封边缘泛着咸白盐霜，火漆掺有松烟，盖着罕见的双锚暗印。',
          tone: VelaBadgeTone.gold,
          tags: <String>['未拆封', '潮汐密信'],
        ),
        InventoryEntryVm(
          id: 'inv_watch',
          name: '黄铜怀表',
          quantity: 1,
          category: '随身器物',
          description: '表盖内侧刻着潮汐刻度，比港口钟楼慢了整整三分钟。',
          tone: VelaBadgeTone.entity,
          tags: <String>['计时', '线索'],
        ),
        InventoryEntryVm(
          id: 'inv_ticket',
          name: '半张渡船票',
          quantity: 1,
          category: '凭证',
          description: '撕口参差的三号泊位夜航船票，背面有模糊铅笔编号。',
          tone: VelaBadgeTone.loop,
          tags: <String>['三号泊位'],
        ),
      ],
      entities: const <EntityVm>[
        EntityVm(
          id: 'ent_shen',
          name: '沈清梧',
          kind: '人物',
          summary: '潮声旧书店掌柜，已落闩准备在里屋密谈。',
          presentInScene: true,
          characterId: 'char_shen',
        ),
        EntityVm(
          id: 'ent_shop',
          name: '潮声旧书店',
          kind: '地点',
          summary: '旧码头拐角的两层木结构书铺，门前挂黄铜防风马灯。',
          presentInScene: true,
        ),
        EntityVm(
          id: 'ent_lu',
          name: '陆闻舟',
          kind: '人物',
          summary: '潮汐司检疫官，正带队封锁三号泊位。',
          presentInScene: false,
          characterId: 'char_lu',
        ),
        EntityVm(
          id: 'ent_ship',
          name: '白鹭号邮船',
          kind: '物品',
          summary: '失联四十八小时的近海邮船，疑载有未登记货箱。',
          presentInScene: false,
        ),
      ],
      claims: const <ClaimVm>[
        ClaimVm(
          id: 'cl_1',
          subject: '潮声旧书店',
          predicate: '门禁状态',
          value: '沈清梧已反手落了门闩，暂停接客',
          floor: 4,
          confirmed: true,
          visibleToActor: true,
        ),
        ClaimVm(
          id: 'cl_2',
          subject: '双锚火漆信',
          predicate: '印章鉴真',
          value: '松烟火漆属真品，非普通商业航线印章',
          floor: 4,
          confirmed: true,
          visibleToActor: true,
        ),
        ClaimVm(
          id: 'cl_3',
          subject: '三号泊位',
          predicate: '离场戒严',
          value: '陆闻舟暗中下令子时搜查旧码头所有带暗阁的商铺',
          floor: 3,
          confirmed: false,
          visibleToActor: false,
        ),
      ],
      threads: const <ThreadVm>[
        ThreadVm(
          id: 'th_1',
          title: '双锚火漆信的真实寄件人',
          kind: '伏笔',
          status: '进行中',
          dueClockLabel: '第 4 日 · 黎明前',
          summary: '信封沾有白鹭号特有的海盐与松烟，拆信后将揭示失踪船员的下落。',
          evidenceClaimIds: <String>['cl_2'],
        ),
        ThreadVm(
          id: 'th_2',
          title: '潮汐司夜巡清查旧码头',
          kind: '离场局势',
          status: '临近到期',
          dueClockLabel: '第 3 日 · 子时',
          summary: '陆闻舟的巡逻小队正沿码头推进，若未妥善遮掩行踪将提前触发盘查。',
          evidenceClaimIds: <String>['cl_3'],
          clockKind: sdk.ClockKind.eventPressure,
          pressure: 3,
          pressureMax: 4,
          triggerCondition: '压力满格后巡哨小队将扣响书店后门',
        ),
      ],
      starMap: const StarMapProjectionVm(
        minFloor: 1,
        maxFloor: 4,
        clockLabel: '第 3 日 · 暮色',
        nodes: <StarMapNode>[
          StarMapNode(
            id: 'n_shen',
            label: '沈清梧',
            kindLabel: '人物',
            sublabel: '旧书店掌柜',
            detailSummary: '潮声旧书店掌柜，常年替失踪船员保管隐秘信件，熟悉海运火漆暗记。',
            kind: StarMapNodeKind.entity,
            floor: 1,
            importance: 1.5,
          ),
          StarMapNode(
            id: 'n_shop',
            label: '潮声旧书店',
            kindLabel: '地点',
            sublabel: '旧码头拐角',
            detailSummary: '位于雾港旧码头拐角的木楼书店，后窗正对三号泊位。',
            kind: StarMapNodeKind.entity,
            floor: 1,
            importance: 1.2,
          ),
          StarMapNode(
            id: 'n_lu',
            label: '陆闻舟',
            kindLabel: '人物',
            sublabel: '潮汐司检疫官',
            detailSummary: '潮汐司年轻检疫官，今夜正带队沿码头巡查。',
            kind: StarMapNodeKind.entity,
            floor: 2,
            isKnownToActor: true,
          ),
          StarMapNode(
            id: 'n_ev_arrive',
            label: '雾夜入店递信',
            kindLabel: '事实与状态',
            sublabel: '第 3 层',
            detailSummary: '我 · 递交信件 · 海水浸软的双锚火漆信已交到沈清梧手中',
            detailQuote: '我将海水浸软的火漆信按在旧柜台上，松烟味随即散开。',
            kind: StarMapNodeKind.event,
            floor: 3,
            exactFloor: 3,
          ),
          StarMapNode(
            id: 'n_loop_seal',
            label: '双锚火漆印',
            kindLabel: '线索',
            sublabel: '未解伏笔',
            detailSummary: '进行中 · 查明信封双锚火漆印与旧港失踪航线的关联。',
            detailMeta: '到期：第 3 日 · 子时',
            kind: StarMapNodeKind.loop,
            floor: 4,
            hasOpenLoop: true,
          ),
          StarMapNode(
            id: 'n_rift_raid',
            label: '子时暗阁清查令',
            semanticKind: 'fact',
            kindLabel: '事实与状态',
            sublabel: '角色未知',
            detailSummary: '陆闻舟 · 密令 · 暗中签署旧码头商铺夜查令',
            kind: StarMapNodeKind.event,
            floor: 3,
            exactFloor: 3,
            isSecret: true,
            isKnownToActor: false,
          ),
        ],
        edges: <StarMapEdge>[
          StarMapEdge(
            id: 'e_1',
            sourceId: 'n_shen',
            targetId: 'n_shop',
            label: '经营',
            isParticipation: true,
            validFromFloor: 1,
          ),
          StarMapEdge(
            id: 'e_2',
            sourceId: 'n_shen',
            targetId: 'n_ev_arrive',
            label: '接过信件',
            validFromFloor: 3,
          ),
          StarMapEdge(
            id: 'e_3',
            sourceId: 'n_ev_arrive',
            targetId: 'n_loop_seal',
            label: '指向',
            validFromFloor: 4,
          ),
          StarMapEdge(
            id: 'e_4',
            sourceId: 'n_lu',
            targetId: 'n_rift_raid',
            label: '密令',
            isCognitiveRift: true,
            validFromFloor: 3,
          ),
          StarMapEdge(
            id: 'e_5',
            sourceId: 'n_shop',
            targetId: 'n_rift_raid',
            label: '波及',
            isCognitiveRift: true,
            validFromFloor: 3,
          ),
        ],
      ),
      recallXRay: const RecallXRayVm(
        recallId: 'rec_turn_4',
        tokenBudget: 1200,
        tokenUsed: 640,
        seedNodeIds: <String>{'n_loop_seal'},
        activeNodeIds: <String>{
          'n_loop_seal',
          'n_ev_arrive',
          'n_shen',
          'n_shop',
        },
        activeEdgeIds: <String>{'e_1', 'e_2', 'e_3'},
        candidates: <RecallCandidateVm>[
          RecallCandidateVm(
            id: 'rc_1',
            label: '双锚火漆印 · 鉴真伏笔',
            kind: StarMapNodeKind.loop,
            score: 0.94,
            included: true,
            reason: '命中当前核心线索与道具',
            nodeId: 'n_loop_seal',
            floor: 4,
            excerpt: '信封火漆掺有松烟并压双锚暗纹，沈清梧立刻警觉落闩。',
          ),
          RecallCandidateVm(
            id: 'rc_2',
            label: '雾夜入店递信',
            kind: StarMapNodeKind.event,
            score: 0.87,
            included: true,
            reason: '直接因果前序事件（活跃窗）',
            nodeId: 'n_ev_arrive',
            floor: 3,
            excerpt: '玩家取出被海水浸软的火漆信，交到潮声旧书店柜台。',
          ),
          RecallCandidateVm(
            id: 'rc_3',
            label: '沈清梧 · 经营潮声旧书店',
            kind: StarMapNodeKind.entity,
            score: 0.79,
            included: true,
            reason: '在场核心实体与关系锚点',
            nodeId: 'n_shen',
            floor: 1,
            excerpt: '常年替失踪船员保管隐秘信件，熟悉海运火漆暗记。',
          ),
          RecallCandidateVm(
            id: 'rc_4',
            label: '子时暗阁清查令',
            kind: StarMapNodeKind.rift,
            score: 0.73,
            included: false,
            reason: '角色视角迷雾拦截（当前在场角色尚未获知）',
            nodeId: 'n_rift_raid',
            floor: 3,
            excerpt: '陆闻舟暗中签署了旧码头商铺夜查令。',
            knownToActor: false,
          ),
        ],
      ),
      branches: const <BranchRefVm>[
        BranchRefVm(
          id: 'br_main',
          name: 'main',
          isBookmark: false,
          headFloor: 4,
          clockLabel: '第 3 日 · 暮色',
          updatedAtLabel: '刚刚',
          excerpt: '沈清梧落了门闩，邀你进里屋拆信。',
          isActive: true,
        ),
        BranchRefVm(
          id: 'br_confront',
          name: '雨夜摊牌线',
          isBookmark: false,
          headFloor: 3,
          clockLabel: '第 3 日 · 暮色',
          updatedAtLabel: '18 分钟前',
          excerpt: '在柜台前直接亮出潮汐司通行铜牌试探沈清梧。',
          parentName: 'main',
        ),
        BranchRefVm(
          id: 'bm_before_letter',
          name: '书签 · 递信之前',
          isBookmark: true,
          headFloor: 2,
          clockLabel: '第 3 日 · 暮色',
          updatedAtLabel: '25 分钟前',
          excerpt: '刚推开潮声旧书店木门，尚未拿出火漆信。',
          parentName: 'main',
        ),
      ],
      microFrontendHtml: shopLedgerHtml,
      microFrontendTitle: '潮声书店 · 夜班账牌',
      microFrontendState: const <String, Object?>{
        '地点': '潮声旧书店',
        '门闩': '已落锁',
        '潮雾': '重雾',
        '信任': 68,
        '银币': 34,
      },
    );
    final enrichedMainSession = mainSession.copyWith(
      microFrontendState: _enrichMicroFrontendState(
        flat: mainSession.microFrontendState,
        clockLabel: mainSession.session.clockLabel,
        trackers: mainSession.trackers,
        entities: mainSession.entities,
        threads: mainSession.threads,
        suggestions: _suggestionsFromPassages(mainSession.passages),
      ),
    );

    final literary = StageStateVm(
      session: const SessionSummaryVm(
        id: 'sess_bailu_1',
        title: '青岚旧邸 · 雨夜修灯',
        characterId: 'char_bailu',
        characterName: '白露',
        characterSubtitle: '老街纸灯修复师',
        worldId: 'world_qinglan',
        worldName: '青岚旧邸',
        clockLabel: '秋分 · 戌时',
        lastExcerpt: '「灯骨还没干透，进来先烤烤手吧。」',
        floorCount: 1,
        updatedAtLabel: '昨天',
        activeBranchName: 'main',
        avatarAssetId: 'bailu_paper_lamp',
        hasTrackers: false,
        hasMicroFrontend: false,
      ),
      activeModelId: 'llm_deepseek',
      epistemicStrict: true,
      enableAgentTools: false,
      enableDirector: false,
      passages: const <PassageVm>[
        PassageVm(
          id: 'pb_1',
          floor: 1,
          kind: StoryPassageKind.dialogue,
          isOpening: true,
          speakerName: '白露',
          speakerSubtitle: '老街纸灯修复师',
          speakerAvatarAssetId: 'bailu_paper_lamp',
          content:
              '院中桂花刚落过一阵细雨。白露伏在长案前用浆糊匀开薄如蝉翼的竹纸，听见木门轻响，只温声道：「灯骨还没干透，进来先烤烤手吧。」',
        ),
      ],
      trackers: const <TrackerValueVm>[],
      inventory: const <InventoryEntryVm>[],
      entities: const <EntityVm>[
        EntityVm(
          id: 'ent_bailu',
          name: '白露',
          kind: '人物',
          summary: '正在偏院修复宣纸宫灯。',
          characterId: 'char_bailu',
        ),
      ],
      claims: const <ClaimVm>[],
      threads: const <ThreadVm>[],
      starMap: const StarMapProjectionVm(
        nodes: <StarMapNode>[
          StarMapNode(
            id: 'nb_1',
            label: '白露',
            kindLabel: '人物',
            detailSummary: '正在偏院修复宣纸宫灯。',
            kind: StarMapNodeKind.entity,
            floor: 1,
          ),
        ],
        edges: <StarMapEdge>[],
        minFloor: 1,
        maxFloor: 1,
        clockLabel: '秋分 · 戌时',
      ),
      recallXRay: const RecallXRayVm(
        recallId: 'rec_b1',
        tokenBudget: 1200,
        tokenUsed: 120,
        seedNodeIds: <String>{'nb_1'},
        activeNodeIds: <String>{'nb_1'},
        activeEdgeIds: <String>{},
        candidates: <RecallCandidateVm>[],
      ),
      branches: const <BranchRefVm>[
        BranchRefVm(
          id: 'br_b_main',
          name: 'main',
          isBookmark: false,
          headFloor: 1,
          clockLabel: '秋分 · 戌时',
          updatedAtLabel: '昨天',
          excerpt: '雨夜推开偏院纸灯工坊木门。',
          isActive: true,
        ),
      ],
    );

    final literarySession = literary.copyWith(
      microFrontendState: _enrichMicroFrontendState(
        flat: literary.microFrontendState,
        clockLabel: literary.session.clockLabel,
        trackers: literary.trackers,
        entities: literary.entities,
        threads: literary.threads,
        suggestions: _suggestionsFromPassages(literary.passages),
      ),
    );
    _sessions[enrichedMainSession.session.id] = enrichedMainSession;
    _sessions[literarySession.session.id] = literarySession;

    // 初始化独立分支与书签快照
    final mainSnap = _DemoBranchSnapshot.fromStage(enrichedMainSession);
    final confrontPassages = <PassageVm>[
      mainPassages[0],
      mainPassages[1],
      const PassageVm(
        id: 'p_confront_3',
        floor: 3,
        kind: StoryPassageKind.player,
        speakerName: '我',
        content: '我将潮汐司通行铜牌按在柜台上，直视沈清梧：「不用绕弯子，今夜三号泊位的暗账是不是在你手里？」',
      ),
    ];
    final confrontStarMap = _filterStarMapForFloor(
      enrichedMainSession.starMap,
      3,
      '第 3 日 · 暮色',
    );
    final confrontRecall = _filterRecallForFloor(
      enrichedMainSession.recallXRay,
      confrontStarMap,
      3,
    );
    final confrontTrackers = enrichedMainSession.trackers
        .map(
          (t) => t.defId == 'tr_trust'
              ? t.copyWith(numericValue: 48, delta: -14)
              : (t.defId == 'tr_alert'
                    ? t.copyWith(numericValue: 46, delta: 18)
                    : t),
        )
        .toList(growable: false);
    final confrontSnap = _DemoBranchSnapshot(
      clockLabel: '第 3 日 · 暮色',
      lastExcerpt: confrontPassages.last.content,
      floorCount: 3,
      passages: confrontPassages,
      trackers: confrontTrackers,
      inventory: enrichedMainSession.inventory,
      entities: enrichedMainSession.entities,
      claims: enrichedMainSession.claims
          .where((c) => c.floor <= 3)
          .toList(growable: false),
      threads: enrichedMainSession.threads,
      starMap: confrontStarMap,
      recallXRay: confrontRecall,
      microFrontendState: _enrichMicroFrontendState(
        flat: const <String, Object?>{
          '地点': '潮声旧书店',
          '门闩': '未落锁',
          '潮雾': '重雾',
          '信任': 48,
          '银币': 34,
        },
        clockLabel: '第 3 日 · 暮色',
        trackers: confrontTrackers,
        entities: enrichedMainSession.entities,
        threads: enrichedMainSession.threads,
      ),
    );
    final beforeLetterPassages = mainPassages.sublist(0, 2);
    final beforeLetterStarMap = _filterStarMapForFloor(
      enrichedMainSession.starMap,
      2,
      '第 3 日 · 暮色',
    );
    final beforeLetterRecall = _filterRecallForFloor(
      enrichedMainSession.recallXRay,
      beforeLetterStarMap,
      2,
    );
    final floor1Trackers = enrichedMainSession.trackers
        .map(
          (t) => t.defId == 'tr_trust'
              ? t.copyWith(numericValue: 60, delta: 0)
              : t,
        )
        .toList(growable: false);
    final floor2Trackers = enrichedMainSession.trackers
        .map(
          (t) => t.defId == 'tr_trust'
              ? t.copyWith(numericValue: 62, delta: 0)
              : t,
        )
        .toList(growable: false);
    final floor1Micro = _enrichMicroFrontendState(
      flat: const <String, Object?>{
        '地点': '潮声旧书店',
        '门闩': '未落锁',
        '潮雾': '重雾',
        '信任': 60,
        '银币': 34,
      },
      clockLabel: '第 3 日 · 暮色',
      trackers: floor1Trackers,
      entities: enrichedMainSession.entities,
      threads: enrichedMainSession.threads,
    );
    final floor2Micro = _enrichMicroFrontendState(
      flat: const <String, Object?>{
        '地点': '潮声旧书店',
        '门闩': '未落锁',
        '潮雾': '重雾',
        '信任': 62,
        '银币': 34,
      },
      clockLabel: '第 3 日 · 暮色',
      trackers: floor2Trackers,
      entities: enrichedMainSession.entities,
      threads: enrichedMainSession.threads,
    );
    final beforeLetterSnap = _DemoBranchSnapshot(
      clockLabel: '第 3 日 · 暮色',
      lastExcerpt: beforeLetterPassages.last.content,
      floorCount: 2,
      passages: beforeLetterPassages,
      trackers: floor2Trackers,
      inventory: enrichedMainSession.inventory,
      entities: enrichedMainSession.entities,
      claims: const <ClaimVm>[],
      threads: enrichedMainSession.threads,
      starMap: beforeLetterStarMap,
      recallXRay: beforeLetterRecall,
      microFrontendState: floor2Micro,
      floorHistory: <int, _DemoFloorState>{
        1: _DemoFloorState(
          trackers: floor1Trackers,
          microFrontendState: floor1Micro,
        ),
        2: _DemoFloorState(
          trackers: floor2Trackers,
          microFrontendState: floor2Micro,
        ),
      },
    );

    _branchSnapshots[enrichedMainSession.session.id] =
        <String, _DemoBranchSnapshot>{
          'br_main': mainSnap,
          'br_confront': confrontSnap,
        };
    _bookmarkSnapshots[enrichedMainSession.session.id] =
        <String, _DemoBranchSnapshot>{'bm_before_letter': beforeLetterSnap};
    _branchSnapshots[literarySession.session.id] =
        <String, _DemoBranchSnapshot>{
          'br_b_main': _DemoBranchSnapshot.fromStage(literarySession),
        };

    // 记录演示会话的逐层轨道与微前端快照，确保从任意楼层分叉都能精准回退
    final floor3Trackers = enrichedMainSession.trackers
        .map(
          (t) => t.defId == 'tr_trust'
              ? t.copyWith(numericValue: 64, delta: 2)
              : t,
        )
        .toList(growable: false);
    _recordFloorState(
      enrichedMainSession.session.id,
      'br_main',
      1,
      trackers: floor1Trackers,
      microFrontendState: floor1Micro,
    );
    _recordFloorState(
      enrichedMainSession.session.id,
      'br_main',
      2,
      trackers: floor2Trackers,
      microFrontendState: floor2Micro,
    );
    _recordFloorState(
      enrichedMainSession.session.id,
      'br_main',
      3,
      trackers: floor3Trackers,
      microFrontendState: _enrichMicroFrontendState(
        flat: const <String, Object?>{
          '地点': '潮声旧书店',
          '门闩': '未落锁',
          '潮雾': '重雾',
          '信任': 64,
          '银币': 34,
        },
        clockLabel: '第 3 日 · 暮色',
        trackers: floor3Trackers,
        entities: enrichedMainSession.entities,
        threads: enrichedMainSession.threads,
      ),
    );
    _recordFloorState(
      enrichedMainSession.session.id,
      'br_main',
      4,
      trackers: enrichedMainSession.trackers,
      microFrontendState: enrichedMainSession.microFrontendState,
    );
    _recordFloorState(
      enrichedMainSession.session.id,
      'br_confront',
      1,
      trackers: floor1Trackers,
      microFrontendState: floor1Micro,
    );
    _recordFloorState(
      enrichedMainSession.session.id,
      'br_confront',
      2,
      trackers: floor2Trackers,
      microFrontendState: floor2Micro,
    );
    _recordFloorState(
      enrichedMainSession.session.id,
      'br_confront',
      3,
      trackers: confrontSnap.trackers,
      microFrontendState: confrontSnap.microFrontendState,
    );

    _media.addAll(<MediaItemVm>[
      const MediaItemVm(
        id: 'med_illus_1a',
        assetId: 'shen_lantern_study',
        kind: MediaItemKind.image,
        title: '黄铜马灯 · 暖灯书窗',
        subtitle: 'NovelAI V4.5 · 1280×800',
        group: '雾港',
        quote: '黄铜马灯在湿冷海雾里晕开一圈暖金光斑',
        modelName: 'NovelAI Diffusion V4.5',
        styleName: '暖灯水粉手绘',
        positivePrompt: 'warm brass storm lantern glowing in misty harbor bookshop window, wet cobblestones, amber rim light',
        negativePrompt: 'harsh neon, cluttered text',
        seed: 40928174,
        fileSizeBytes: 2840000,
        isStarred: true,
        lineageOperation: 'generate',
        references: <MediaReferenceVm>[
          MediaReferenceVm(
            targetKind: 'session_passage',
            targetId: 'sess_wugang_1',
            label: '剧目插画 · 雾港书店',
          ),
          MediaReferenceVm(
            targetKind: 'character_ref',
            targetId: 'char_shen',
            label: '参考图 · 沈清梧',
          ),
        ],
        createdAtLabel: '12 分钟前',
      ),
      const MediaItemVm(
        id: 'med_illus_1b',
        assetId: 'lu_rain_pier',
        kind: MediaItemKind.image,
        title: '雾巷石板 · 油画改版',
        subtitle: 'NovelAI V4.5 · 以图生图',
        group: '雾港',
        quote: '黄铜马灯在湿冷海雾里晕开一圈暖金光斑',
        modelName: 'NovelAI Diffusion V4.5',
        styleName: '冷雾电影油画',
        positivePrompt: 'misty harbor alley dusk, warm brass lantern reflection on rain-soaked slate',
        seed: 40928991,
        fileSizeBytes: 3120000,
        lineageOperation: 'img2img',
        parentMediaId: 'med_illus_1a',
        parentLabel: '黄铜马灯 · 暖灯书窗',
        references: <MediaReferenceVm>[
          MediaReferenceVm(
            targetKind: 'character_avatar',
            targetId: 'char_lu',
            label: '角色头像 · 陆闻舟',
          ),
        ],
        createdAtLabel: '8 分钟前',
      ),
      const MediaItemVm(
        id: 'med_avatar_shen',
        assetId: 'shen_amber_portrait',
        kind: MediaItemKind.image,
        title: '沈清梧 · 暖灯肖像',
        subtitle: '角色主肖像 · 1024×1280',
        group: '雾港',
        modelName: 'ComfyUI Flux',
        styleName: '暖绒精装插画',
        seed: 8821034,
        width: 1024,
        height: 1280,
        fileSizeBytes: 1960000,
        isStarred: true,
        lineageOperation: 'generate',
        references: <MediaReferenceVm>[
          MediaReferenceVm(
            targetKind: 'character_avatar',
            targetId: 'char_shen',
            label: '角色头像 · 沈清梧',
          ),
        ],
        createdAtLabel: '昨天',
      ),
      const MediaItemVm(
        id: 'med_nsfw_tea',
        assetId: 'crimson_tea_nsfw',
        kind: MediaItemKind.image,
        title: '绯色茶室 · 深夜屏风',
        subtitle: '已标记敏感 · 零解码护栏',
        group: '悬疑',
        modelName: 'NovelAI Diffusion V4.5',
        styleName: '工笔重彩',
        seed: 551092,
        fileSizeBytes: 2410000,
        isNsfw: true,
        lineageOperation: 'generate',
        references: <MediaReferenceVm>[],
        createdAtLabel: '2 天前',
      ),
      const MediaItemVm(
        id: 'med_audio_shen_1',
        assetId: 'aud_shen_line4',
        kind: MediaItemKind.audio,
        title: '沈清梧 · 「这封火漆信上的双锚印…」',
        subtitle: 'MiniMax Speech · 江南微倦女中音 · 0:10',
        group: '雾港',
        durationSeconds: 10,
        fileSizeBytes: 320000,
        isStarred: true,
        references: <MediaReferenceVm>[
          MediaReferenceVm(
            targetKind: 'session_passage',
            targetId: 'sess_wugang_1',
            label: '原位朗读 · 第 4 层',
          ),
        ],
        createdAtLabel: '刚刚',
      ),
      const MediaItemVm(
        id: 'med_audio_narration',
        assetId: 'aud_narration_1',
        kind: MediaItemKind.audio,
        title: '旁白 · 雾港暮色开场',
        subtitle: 'Fish Audio · 温润书卷旁白 · 0:07',
        group: '雾港',
        durationSeconds: 7,
        fileSizeBytes: 215000,
        references: <MediaReferenceVm>[
          MediaReferenceVm(
            targetKind: 'session_passage',
            targetId: 'sess_wugang_1',
            label: '原位朗读 · 第 1 层',
          ),
        ],
        createdAtLabel: '14 分钟前',
      ),
    ]);

    _providers.addAll(<ProviderVm>[
      const ProviderVm(
        id: 'llm_deepseek',
        kind: ProviderKind.llm,
        contextWindow: defaultLlmContextWindow,
        name: 'DeepSeek V3',
        presetKey: 'deepseek',
        endpoint: 'https://api.deepseek.com/v1',
        modelId: 'deepseek-chat',
        hasApiKey: true,
        apiKeyMask: 'sk-••••8f2a',
        isDefault: true,
      ),
      const ProviderVm(
        id: 'llm_claude',
        kind: ProviderKind.llm,
        contextWindow: defaultLlmContextWindow,
        name: 'Anthropic Claude',
        presetKey: 'anthropic',
        endpoint: 'https://api.anthropic.com/v1',
        modelId: 'claude-sonnet-4-5',
        hasApiKey: true,
        apiKeyMask: 'sk-ant-••••9c1d',
      ),
      const ProviderVm(
        id: 'llm_ollama',
        kind: ProviderKind.llm,
        contextWindow: defaultLlmContextWindow,
        name: 'Ollama 本地模型',
        presetKey: 'ollama',
        endpoint: 'http://127.0.0.1:11434',
        modelId: 'qwen2.5:14b',
        hasApiKey: false,
        transportNote: '本机零外传',
      ),
      const ProviderVm(
        id: 'img_nai',
        kind: ProviderKind.image,
        name: 'NovelAI Diffusion V4.5',
        presetKey: 'nai',
        endpoint: 'https://image.novelai.net',
        modelId: 'nai-diffusion-4-5-full',
        hasApiKey: true,
        apiKeyMask: 'pst-••••3e9b',
        isDefault: true,
      ),
      const ProviderVm(
        id: 'img_comfy',
        kind: ProviderKind.image,
        name: 'ComfyUI 本地工坊',
        presetKey: 'comfyui',
        endpoint: 'http://127.0.0.1:8188',
        modelId: 'flux-dev-fp8.safetensors',
        transportNote: '支持局部重绘',
      ),
      const ProviderVm(
        id: 'tts_minimax',
        kind: ProviderKind.tts,
        name: 'MiniMax Speech',
        presetKey: 'minimax',
        endpoint: 'https://api.minimax.chat/v1',
        modelId: 'speech-02-hd',
        hasApiKey: true,
        apiKeyMask: 'mm-••••71a4',
        isDefault: true,
      ),
      const ProviderVm(
        id: 'tts_fish',
        kind: ProviderKind.tts,
        name: 'Fish Audio',
        presetKey: 'fish',
        endpoint: 'https://api.fish.audio/v1',
        modelId: 'fish-speech-1.5',
      ),
      const ProviderVm(
        id: 'stt_whisper',
        kind: ProviderKind.stt,
        name: 'Whisper 语音转写',
        presetKey: 'openai_stt',
        endpoint: 'https://api.openai.com/v1/audio/transcriptions',
        modelId: 'whisper-1',
        enabled: true,
      ),
      const ProviderVm(
        id: 'search_tavily',
        kind: ProviderKind.search,
        name: 'Tavily 联网检索',
        presetKey: 'tavily',
        endpoint: 'https://api.tavily.com/search',
        modelId: 'basic',
        hasApiKey: true,
        apiKeyMask: 'tvly-••••2c0f',
      ),
      const ProviderVm(
        id: 'mcp_dice',
        kind: ProviderKind.mcp,
        name: 'TRPG 规则与掷骰库',
        presetKey: 'stdio',
        endpoint: 'npx @velaria/mcp-dice-oracle',
        modelId: 'stdio',
        transportNote: 'stdio · 仅暴露 2 个只读工具',
      ),
    ]);

    _imageConnections.addAll(<ImageConnectionVm>[
      const ImageConnectionVm(
        id: 'conn_carpool',
        name: '拼车',
        backendType: ImageBackendKind.nai,
        endpoint: 'https://api.nai-carpool.example/v1',
        hasSecret: true,
        secretMask: '已存系统凭据库',
      ),
      const ImageConnectionVm(
        id: 'nai-official',
        name: 'NovelAI 官方',
        backendType: ImageBackendKind.nai,
        endpoint: 'https://image.novelai.net',
        hasSecret: true,
        secretMask: '已存系统凭据库',
      ),
      const ImageConnectionVm(
        id: 'conn_comfy_local',
        name: 'ComfyUI 本地',
        backendType: ImageBackendKind.comfyUi,
        endpoint: 'http://127.0.0.1:8188',
      ),
      const ImageConnectionVm(
        id: 'conn_openai_img',
        name: 'OpenAI 兼容生图',
        backendType: ImageBackendKind.openAi,
        endpoint: 'https://api.openai.com/v1',
        hasSecret: true,
        secretMask: '已存系统凭据库',
      ),
    ]);

    _imagePromptPresets.addAll(<ImagePromptPresetVm>[
      const ImagePromptPresetVm(
        id: 'nai-v5-illustration',
        name: 'NAI V5 Full 单图预设',
        backendType: ImageBackendKind.nai,
        builtin: true,
        note: '适配 NovelAI V5 Full 单图：标签＋分层自然语言构图、四级 rating、多角色交互与完整 UC 分工',
        systemRules:
            '为 NovelAI Diffusion V5 Full 编写 Danbooru 标签 × 精确英文自然语言混合提示词（单格插画）。',
        contextTemplate: '阅读本楼正文与有限前文，围绕选定原句构建画面并延续着装、持物与空间关系。',
      ),
      const ImagePromptPresetVm(
        id: 'nai-v45-illustration',
        name: 'NAI V4.5 Full 单图预设',
        backendType: ImageBackendKind.nai,
        builtin: true,
        note: '适配 NovelAI V4.5 Full 单图：标签主导＋简短英文关系、512 token 精炼预算与四级 rating/UC 规范',
        systemRules: '为 NovelAI Diffusion V4.5 Full 编写英文 Danbooru 标签主导的提示词（512 token 预算）。',
        contextTemplate: '阅读本楼正文与有限前文，围绕选定原句构建单图画面。',
      ),
      const ImagePromptPresetVm(
        id: 'nai-v5-manga',
        name: 'NAI V5 一图多格预设',
        backendType: ImageBackendKind.nai,
        builtin: true,
        multiPanel: true,
        note: '适配 NovelAI V5 Full 单图多格：一张图直出 3~4 格分镜、同角色跨格分槽、180° 轴线与画内气泡',
        systemRules: '为 NovelAI Diffusion V5 Full 编写原生多格漫画页（Manga Page）提示词。',
        contextTemplate: '提炼单拍情绪与动作节拍拆成竖页 3 格分镜。',
      ),
      const ImagePromptPresetVm(
        id: 'nai-v5-comic-panel',
        name: 'NAI V5 多格漫画分镜预设',
        backendType: ImageBackendKind.nai,
        builtin: true,
        note: '专用于 NAI V5 Full 多格漫画模式：强化跨格持续事件继承、180° 正反打与局部特写 suppressStatic',
        systemRules: '为 NovelAI Diffusion V5 Full 编写多格漫画单格分镜（每格独立出图，零画内字）。',
        contextTemplate: '按剧情时间线编排连贯的多格漫画分镜，显式延续姿态与光影。',
      ),
      const ImagePromptPresetVm(
        id: 'comfy-anima-illustration',
        name: 'ComfyUI Anima 单图预设',
        backendType: ImageBackendKind.comfyUi,
        builtin: true,
        note: '适配 ComfyUI Anima 单图：Danbooru 标签 basePrompt ＋ 镜头事实英文自然语言 nlPrompt（全局负向）',
        systemRules: '为 ComfyUI Anima 生成英文标签 basePrompt、角色槽与镜头自然语言 nlPrompt。',
        contextTemplate: '围绕选定原句构建画面并输出全局负面词。',
      ),
      const ImagePromptPresetVm(
        id: 'comfy-moss-illustration',
        name: 'ComfyUI Moss 单图预设',
        backendType: ImageBackendKind.comfyUi,
        builtin: true,
        note: '适配 ComfyUI Moss 单图：连贯英文自然语言描述、四级直白表达与全局负向规范',
        systemRules: '为 ComfyUI Moss 编写清晰、具体、连贯的英文自然语言 basePrompt。',
        contextTemplate: '围绕选定原句写出镜头可见的场景与空间关系。',
      ),
      const ImagePromptPresetVm(
        id: 'openai-illustration',
        name: 'OpenAI 自然语言单图预设',
        backendType: ImageBackendKind.openAi,
        builtin: true,
        note: '适配 OpenAI 兼容生图单图：清晰英文自然语言镜头描述与多角色空间关系（无负面词字段）',
        systemRules: '为 OpenAI 兼容生图模型编写清晰、连贯的英文自然语言 basePrompt。',
        contextTemplate: '聚焦镜头中真实可见的主体、空间布局、动作交互与光线细节。',
      ),
      const ImagePromptPresetVm(
        id: 'openai-manga',
        name: 'OpenAI 一图多格预设',
        backendType: ImageBackendKind.openAi,
        builtin: true,
        multiPanel: true,
        note: '适配 OpenAI 兼容生图自然语言单图多格：清晰竖页分镜、中/英文短对白气泡与角色跨格连贯',
        systemRules: '为 OpenAI 兼容生图模型编写原生竖版多格漫画页（Manga Page）自然语言描述。',
        contextTemplate: '按 Panel 1/2/3 顺序逐格写明景别、表情、动作与留白气泡。',
      ),
    ]);

    _imageStyles.addAll(<ImageStylePresetVm>[
      const ImageStylePresetVm(
        id: 'nai-default-style',
        name: 'NAI 默认画风',
        backendType: ImageBackendKind.nai,
        builtin: true,
        isDefault: true,
        positivePrefix: 'very aesthetic, masterpiece',
        positiveSuffix: 'no text',
        negativePrompt: 'lowres, artistic error, film grain, worst quality, bad quality, jpeg artifacts, watermark',
      ),
      const ImageStylePresetVm(
        id: 'nai-manga-clean',
        name: 'NAI 一图多格轻量底线',
        backendType: ImageBackendKind.nai,
        builtin: true,
        positivePrefix: 'best quality, very aesthetic, masterpiece, absurdres, clean lineart',
        positiveSuffix: '',
        negativePrompt: 'lowres, worst quality, jpeg artifacts, chromatic aberration, logo, blank page',
      ),
      const ImageStylePresetVm(
        id: 'comfy-default-style',
        name: 'ComfyUI 通用画风',
        backendType: ImageBackendKind.comfyUi,
        builtin: true,
        positivePrefix: 'masterpiece, best quality, detailed illustration',
        positiveSuffix: '',
        negativePrompt: 'lowres, bad anatomy, bad hands, worst quality, jpeg artifacts, watermark',
      ),
      const ImageStylePresetVm(
        id: 'openai-default-style',
        name: 'OpenAI 通用画风',
        backendType: ImageBackendKind.openAi,
        builtin: true,
        positivePrefix: 'High-quality anime illustration style, crisp linework, refined lighting and shading.',
        positiveSuffix: '',
        negativePrompt: '',
      ),
    ]);

    _imageProfiles.addAll(<ImageProfileVm>[
      const ImageProfileVm(
        id: 'nai-5',
        name: 'NAI V5',
        backendType: ImageBackendKind.nai,
        connectionId: 'conn_carpool',
        promptMode: ImagePromptModeVm.tags,
        llmPresetId: 'nai-v5-illustration',
        defaultStylePresetId: 'nai-default-style',
        defaultSize: ImageSizePresetVm.portrait,
        width: 832,
        height: 1216,
        coverAssetId: 'shen_lantern_study',
        isDefault: true,
        naiParams: NaiSamplingParamsVm(
          model: NaiModelVm.naiDiffusion5Full,
          steps: 23,
          scale: 6.0,
          cfgRescale: 0.0,
          sampler: NaiSamplerVm.kEulerAncestral,
          noiseSchedule: NaiNoiseScheduleVm.karras,
          useCharCaptions: true,
        ),
      ),
      const ImageProfileVm(
        id: 'comfy-local',
        name: 'ComfyUI 本地工坊',
        backendType: ImageBackendKind.comfyUi,
        connectionId: 'conn_comfy_local',
        promptMode: ImagePromptModeVm.hybrid,
        llmPresetId: 'comfy-anima-illustration',
        defaultStylePresetId: 'comfy-default-style',
        defaultSize: ImageSizePresetVm.landscape,
        width: 1216,
        height: 832,
        comfyParams: ComfyProfileParamsVm(
          workflowJson: '{"nodes": {}, "prompt_placeholder": "{{positive}}"}',
        ),
      ),
      const ImageProfileVm(
        id: 'openai-image',
        name: 'OpenAI 兼容生图',
        backendType: ImageBackendKind.openAi,
        connectionId: 'conn_openai_img',
        promptMode: ImagePromptModeVm.natural,
        llmPresetId: 'openai-illustration',
        defaultStylePresetId: 'openai-default-style',
        defaultSize: ImageSizePresetVm.square,
        width: 1024,
        height: 1024,
        openaiParams: OpenAiImageParamsVm(
          model: 'gpt-image-1',
          apiMode: OpenAiImageApiModeVm.images,
          sizeParam: OpenAiImageSizeParamVm.size,
          responseFormat: OpenAiImageResponseFormatVm.auto,
          quality: 'high',
        ),
      ),
    ]);

    _ttsProfiles.addAll(<TtsProfileVm>[
      const TtsProfileVm(
        id: 'tts_fish',
        name: 'Fish Audio S3',
        providerKind: TtsProviderKindVm.fishAudio,
        baseUrl: 'https://api.fish.audio/v1',
        voiceId: 'fish-shen-ref',
        narratorVoiceId: 'fish-narrator-ref',
        hasSecret: true,
        secretMask: '已存系统凭据库',
        isDefault: true,
        fishAudioParams: FishAudioParamsVm(
          model: FishAudioModelVm.s3ProFree,
          latency: FishAudioLatencyVm.normal,
          normalize: true,
          emotionTags: true,
        ),
      ),
      const TtsProfileVm(
        id: 'tts_mimo',
        name: 'MiMo V2.5 TTS',
        providerKind: TtsProviderKindVm.miMo,
        baseUrl: 'https://api.xiaomimimo.com/v1',
        voiceId: '茉莉',
        narratorVoiceId: '白桦',
        hasSecret: true,
        secretMask: '已存系统凭据库',
        mimoParams: MimoParamsVm(
          model: MimoModelVm.mimoV25Tts,
          styleInstruction: '温润克制，带微弱呼吸感',
          emotionTags: true,
        ),
      ),
      const TtsProfileVm(
        id: 'tts_minimax',
        name: 'MiniMax Speech',
        providerKind: TtsProviderKindVm.miniMax,
        baseUrl: 'https://api.minimax.chat/v1',
        voiceId: 'female-shaonv',
        narratorVoiceId: 'male-qn-qingse',
        hasSecret: true,
        secretMask: '已存系统凭据库',
        minimaxParams: MiniMaxParamsVm(
          model: 'speech-2.8-hd',
          sampleRate: 32000,
          bitrate: 128000,
        ),
      ),
    ]);

    _recordLog(
      DevLogCategoryVm.system,
      DevLogLevelVm.info,
      '演示工作区已就绪',
      details: 'mode=demo, sessions=2, characters=3',
      durationMs: 12,
      traceId: 'demo-boot',
    );
    _recordLog(
      DevLogCategoryVm.cognition,
      DevLogLevelVm.info,
      '静默史官完成第 4 层增量归档',
      details: 'claims=+2, trackers=+2',
      durationMs: 245,
      traceId: 'demo-turn-4',
    );
  }

  StageStateVm _requireSession(String sessionId) {
    final hit = _sessions[sessionId];
    if (hit != null) return hit;
    throw StateError('未找到会话：$sessionId');
  }

  @override
  Future<List<SessionSummaryVm>> listSessions() async => _sessions.values
      .map((s) => s.session)
      .where((s) => s.snapshot?.sandbox != true)
      .toList(growable: false);

  final Map<String, String> _sessionModelOverrides = <String, String>{};

  String _resolveEffectiveModelId(String currentId) {
    final llms = _providers.where((p) => p.kind == ProviderKind.llm).toList();
    if (currentId.isNotEmpty && llms.any((p) => p.id == currentId)) {
      return currentId;
    }
    return llms
            .where((p) => p.enabled && p.isDefault)
            .firstOrNull
            ?.id ??
        llms.where((p) => p.enabled).firstOrNull?.id ??
        llms.firstOrNull?.id ??
        '';
  }

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    final current = _requireSession(sessionId);
    final overrideId = _sessionModelOverrides[sessionId];
    final llms = _providers.where((p) => p.kind == ProviderKind.llm).toList();
    final hasValidOverride =
        overrideId != null && llms.any((p) => p.id == overrideId);
    if (overrideId != null && !hasValidOverride) {
      _sessionModelOverrides.remove(sessionId);
    }
    final resolved = hasValidOverride
        ? overrideId
        : _resolveEffectiveModelId('');
    if (resolved != current.activeModelId ||
        hasValidOverride != current.hasModelOverride) {
      final next = current.copyWith(
        activeModelId: resolved,
        hasModelOverride: hasValidOverride,
      );
      _sessions[sessionId] = next;
      return next;
    }
    return current;
  }

  @override
  Future<SessionSummaryVm> renameSession(String sessionId, String title) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('剧目名称不能为空');
    }
    final current = _requireSession(sessionId);
    final updatedSummary = current.session.copyWith(
      title: trimmed,
      updatedAtLabel: '刚刚',
    );
    _sessions[sessionId] = current.copyWith(session: updatedSummary);
    return updatedSummary;
  }

  @override
  Future<void> deleteSession(
    String sessionId, {
    List<String> preserveAssetIds = const [],
  }) async {
    final removed = _sessions.remove(sessionId);
    if (removed != null && removed.session.snapshot?.sandbox != true) {
      _trashItem(
        TrashKind.session,
        sessionId,
        removed.session.title,
        () => _sessions[sessionId] = removed,
      );
    }
    _sessionModelOverrides.remove(sessionId);
    _branchSnapshots.remove(sessionId);
    _bookmarkSnapshots.remove(sessionId);
    _floorHistory.remove(sessionId);
    _bgController.add(
      GatewayBackgroundEvent(kind: 'session_deleted', sessionId: sessionId),
    );
  }

  @override
  Future<StageStateVm> startSession({
    required String characterId,
    String? worldId,
    int openingIndex = 0,
    String? playerName,
  }) async {
    final char = _characters.where((c) => c.id == characterId).firstOrNull;
    if (char == null) {
      throw StateError('未找到角色：$characterId');
    }

    // 严格遵守：显式传入 worldId: null 即「自由舞台（无世界）」，绝不静默回退角色默认世界
    final WorldVm? world = (worldId == null || worldId.trim().isEmpty)
        ? null
        : _worlds.where((w) => w.id == worldId).firstOrNull;

    return _startDemo(char, world, openingIndex, playerName);
  }

  Scenario _withDefaultStyle(Scenario scenario) {
    final fallback = _styles.where((s) => s.isDefault).firstOrNull;
    if (scenario.style != null || fallback == null) return scenario;
    return Scenario.fromJson({
      ...scenario.toJson(),
      'style': fallback.toSdk().toJson(),
    });
  }

  StageStateVm _startDemo(
    CharacterVm char,
    WorldVm? world,
    int openingIndex,
    String? playerName,
  ) {
    final opening = char.openings.isEmpty
        ? '${char.name}抬眼望向你，雾气在门外缓缓流动。'
        : char.openings[openingIndex.clamp(0, char.openings.length - 1)];

    final sid = _nextId('sess');
    final trackers = char.trackers
        .map(
          (t) => TrackerValueVm(
            defId: t.id,
            label: t.label,
            kind: t.kind,
            numericValue: t.initialNumeric,
            min: t.min,
            max: t.max,
            textValue: t.initialText,
            unit: t.unit,
            tone: t.tone,
          ),
        )
        .toList(growable: false);

    final activeModelId =
        _providers.where((p) => p.kind == ProviderKind.llm).firstOrNull?.id ??
        '';
    final worldDisplayName = world?.name ?? '自由舞台';
    final shortWorld = world == null
        ? '自由舞台'
        : world.name.split('·').first.trim();
    final mainBranchId = _nextId('br');

    final effectiveUiHtml = char.uiBundleHtml;
    final hasMicroFrontend =
        effectiveUiHtml != null && effectiveUiHtml.trim().isNotEmpty;
    final initialEntities = <EntityVm>[
      EntityVm(
        id: _nextId('ent'),
        name: char.name,
        kind: '人物',
        summary: char.subtitle,
        characterId: char.id,
      ),
      if (playerName != null && playerName.trim().isNotEmpty)
        EntityVm(
          id: _nextId('ent'),
          name: playerName.trim(),
          kind: '人物',
          summary: '扮演身份',
        ),
    ];

    final state = StageStateVm(
      session: SessionSummaryVm(
        id: sid,
        snapshot: sdk.Session(
          id: sid,
          enableAgentTools: _policy.enableAgentTools,
          enableDirector: _policy.enableDirector,
          autoExtractMemory: _policy.enableSilentHistorian,
          scenarioSnapshot: _withDefaultStyle(const Scenario()),
        ),
        title: '${char.name} · $shortWorld',
        characterId: char.id,
        characterName: char.name,
        characterSubtitle: char.subtitle,
        worldId: world?.id,
        worldName: worldDisplayName,
        clockLabel: '第 1 日 · 初遇',
        lastExcerpt: opening,
        floorCount: 1,
        updatedAtLabel: '刚刚',
        activeBranchName: 'main',
        avatarAssetId: char.avatarAssetId,
        hasTrackers: trackers.isNotEmpty,
        hasMicroFrontend: hasMicroFrontend,
      ),
      activeModelId: activeModelId,
      epistemicStrict: _policy.defaultEpistemicStrict,
      autoExtractMemory: _policy.enableSilentHistorian,
      enableAgentTools: _policy.enableAgentTools,
      enableDirector: _policy.enableDirector,
      passages: <PassageVm>[
        PassageVm(
          id: _nextId('p'),
          floor: 1,
          kind: StoryPassageKind.dialogue,
          isOpening: true,
          speakerName: char.name,
          speakerSubtitle: char.subtitle,
          speakerAvatarAssetId: char.avatarAssetId,
          content: opening,
          audioLine: AudioLineVm(
            id: _nextId('aud'),
            passageId: 'opening',
            speakerName: char.name,
            voiceName: char.voiceName,
            duration: const Duration(seconds: 8),
          ),
        ),
      ],
      trackers: trackers,
      inventory: trackers.isEmpty
          ? const <InventoryEntryVm>[]
          : const <InventoryEntryVm>[
              InventoryEntryVm(
                id: 'inv_notebook',
                name: '随身手记',
                quantity: 1,
                category: '随身器物',
                description: '牛皮封面已被海雾润得微软，夹着几张空白便笺。',
              ),
            ],
      entities: initialEntities,
      claims: const <ClaimVm>[],
      threads: const <ThreadVm>[],
      starMap: StarMapProjectionVm(
        nodes: <StarMapNode>[
          StarMapNode(
            id: 'n_${char.id}',
            label: char.name,
            kindLabel: '角色',
            sublabel: char.subtitle,
            kind: StarMapNodeKind.entity,
            floor: 1,
          ),
        ],
        edges: const <StarMapEdge>[],
        minFloor: 1,
        maxFloor: 1,
        clockLabel: '第 1 日 · 初遇',
      ),
      recallXRay: RecallXRayVm(
        recallId: _nextId('rec'),
        tokenBudget: 1200,
        tokenUsed: 180,
        seedNodeIds: <String>{'n_${char.id}'},
        activeNodeIds: <String>{'n_${char.id}'},
        activeEdgeIds: const <String>{},
        candidates: const <RecallCandidateVm>[],
      ),
      branches: <BranchRefVm>[
        BranchRefVm(
          id: mainBranchId,
          name: 'main',
          isBookmark: false,
          headFloor: 1,
          clockLabel: '第 1 日 · 初遇',
          updatedAtLabel: '刚刚',
          excerpt: opening,
          isActive: true,
        ),
      ],
      microFrontendHtml: effectiveUiHtml,
      microFrontendTitle:
          char.uiBundleTitle ??
          (hasMicroFrontend ? '${char.name} · 互动卡片' : null),
      microFrontendState: _enrichMicroFrontendState(
        flat: <String, Object?>{
          '时钟': '第 1 日 · 初遇',
          '层数': 1,
          '角色': char.name,
          '世界': worldDisplayName,
          '阶段': '初遇',
          for (final t in trackers)
            t.label: t.kind == TrackerKind.numeric
                ? t.numericValue.round()
                : t.textValue,
        },
        clockLabel: '第 1 日 · 初遇',
        trackers: trackers,
        entities: initialEntities,
        threads: const <ThreadVm>[],
      ),
    );
    _sessions[sid] = state;
    _branchSnapshots[sid] = <String, _DemoBranchSnapshot>{
      mainBranchId: _DemoBranchSnapshot.fromStage(state),
    };
    _bookmarkSnapshots[sid] = <String, _DemoBranchSnapshot>{};
    _recordFloorState(
      sid,
      mainBranchId,
      1,
      trackers: state.trackers,
      microFrontendState: state.microFrontendState,
    );
    return state;
  }

  void _emitDemoReply(
    StageStateVm stage,
    String id,
    String text,
    StageStreamCallback? onStream,
  ) {
    final pseudo = _providers.any(
      (p) => p.id == stage.activeModelId &&
          p.streamMode == LlmStreamModeVm.pseudoStream,
    );
    onStream?.call(
      delta: pseudo ? null : text,
      pseudoStreamNodeId: pseudo ? id : null,
      finishReason: FinishReasonKind.stop,
    );
  }

  sdk.DirectorBrief _buildDemoDirectorBrief(
    StageStateVm current, {
    String? content,
    String? guidance,
    bool regenerate = false,
    String? avoidSummary,
  }) {
    final boundId = _policy.bindingFor(VelariaModelSlots.director);
    final boundProvider = boundId == null
        ? null
        : _providers.where((p) => p.id == boundId).firstOrNull;
    final hasModel = boundProvider != null;
    final isStagehand = current.directorMode == sdk.DirectorMode.stagehand;
    final rerolled = avoidSummary != null && avoidSummary.trim().isNotEmpty;
    final beat = isStagehand
        ? sdk.StageBeat.liveScene
        : (rerolled
              ? sdk.StageBeat.turn
              : (regenerate
                    ? sdk.StageBeat.decelerate
                    : sdk.StageBeat.liveScene));
    final focus = isStagehand
        ? ''
        : (rerolled
              ? '换以侧面线索切入：由窗外潮汐司巡哨动向反推里屋交谈节奏，避免重复前稿方向。'
              : (guidance != null && guidance.trim().isNotEmpty
                    ? '承接导演指导「${guidance.trim()}」，保持现场人物真实博弈。'
                    : (content != null && content.trim().isNotEmpty
                          ? '顺势承接玩家行动，聚焦现场对话潜台词与环境细节，不替玩家做决定。'
                          : '承接当前氛围自然推进半拍，让角色按自身处境给出真实反应。')));
    final activeNotes = <String>[
      for (final n in _policy.directorNotes)
        if (n.enabled && n.text.trim().isNotEmpty) n.text.trim(),
      for (final n in current.directorNotes)
        if (n.enabled && n.text.trim().isNotEmpty) n.text.trim(),
    ];
    return sdk.DirectorBrief(
      beat: beat,
      sceneAnchor:
          '${current.session.clockLabel} · ${current.session.worldName}，${current.session.characterName}在场。',
      dramaticFocus: focus,
      adjudication: content != null && content.contains('检定')
          ? '已执行观察检定 1d100=34（成功），可自然显现关键细节。'
          : '',
      riskGuards: <String>[
        '严格按当前可见事实演出，避免越权知情或站位瞬移',
        if (activeNotes.isNotEmpty) activeNotes.first,
      ],
      preloadedSkills: current.hasTrackers ? const <String>['旧书古籍鉴真'] : const [],
      trackerSummary: current.trackers.isNotEmpty
          ? <String>['${current.trackers.first.label} 预演 +2']
          : const [],
      usedModel: boundProvider?.modelId,
      elapsedMs: hasModel ? 310 : 16,
      degraded: false,
    );
  }

  sdk.DirectorBrief? _consumeOrBuildDirectorBrief(
    StageStateVm current, {
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    String? content,
    String? guidance,
    bool regenerate = false,
  }) {
    if (directorPreviewId != null && directorPreviewId.trim().isNotEmpty) {
      final cached = _directorPreviews[current.session.id];
      if (cached == null || cached.previewId != directorPreviewId) {
        throw const sdk.ApiFailure(
          sdk.ApiError(
            code: 'director.preview_stale',
            message: '导演预审已过期或与当前会话状态不符。',
          ),
        );
      }
      _directorPreviews.remove(current.session.id);
      final b = cached.brief;
      if (directorBriefOverride == null) return b;
      return sdk.DirectorBrief(
        beat: directorBriefOverride.beat ?? b.beat,
        sceneAnchor: b.sceneAnchor,
        dramaticFocus: directorBriefOverride.dramaticFocus ?? b.dramaticFocus,
        adjudication: directorBriefOverride.adjudication ?? b.adjudication,
        riskGuards: directorBriefOverride.riskGuards ?? b.riskGuards,
        preloadedSkills: b.preloadedSkills,
        trackerSummary: b.trackerSummary,
        usedModel: b.usedModel,
        elapsedMs: b.elapsedMs,
        degraded: b.degraded,
      );
    }
    if (_policy.enableDirector && current.enableDirector) {
      final b = _buildDemoDirectorBrief(
        current,
        content: content,
        guidance: guidance,
        regenerate: regenerate,
      );
      if (directorBriefOverride == null) return b;
      return sdk.DirectorBrief(
        beat: directorBriefOverride.beat ?? b.beat,
        sceneAnchor: b.sceneAnchor,
        dramaticFocus: directorBriefOverride.dramaticFocus ?? b.dramaticFocus,
        adjudication: directorBriefOverride.adjudication ?? b.adjudication,
        riskGuards: directorBriefOverride.riskGuards ?? b.riskGuards,
        preloadedSkills: b.preloadedSkills,
        trackerSummary: b.trackerSummary,
        usedModel: b.usedModel,
        elapsedMs: b.elapsedMs,
        degraded: b.degraded,
      );
    }
    return null;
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
  }) async {
    final current = _requireSession(sessionId);
    final brief = _buildDemoDirectorBrief(
      current,
      content: content,
      guidance: guidance,
      regenerate: regenerate,
      avoidSummary: avoidSummary,
    );
    final result = sdk.DirectorPreviewResult(
      previewId: _nextId('dpv'),
      brief: brief,
      dice: content != null && content.contains('检定')
          ? const <sdk.DiceRoll>[
              sdk.DiceRoll(
                expression: '1d100',
                rolls: <int>[34],
                mode: 'normal',
                total: 34,
                dc: 60,
                outcome: '成功',
              ),
            ]
          : const <sdk.DiceRoll>[],
      tools: const <sdk.ToolTrace>[
        sdk.ToolTrace(name: 'scene_check', summary: '预检可见线索'),
      ],
      pendingTrackers: brief.trackerSummary,
      matchedSkills: brief.preloadedSkills,
    );
    _directorPreviews[sessionId] = result;
    return result;
  }

  @override
  Future<bool> discardDirectorPreview(
    String sessionId, {
    String? previewId,
  }) async {
    final cached = _directorPreviews[sessionId];
    if (cached == null) return false;
    if (previewId != null && cached.previewId != previewId) return false;
    _directorPreviews.remove(sessionId);
    return true;
  }

  sdk.DirectorBackstage _defaultDemoBackstage(String sessionId) {
    if (sessionId == 'sess_wugang_1') {
      return const sdk.DirectorBackstage(
        cueBox: <sdk.StoryCue>[
          sdk.StoryCue(
            id: 'cue_rain_letter',
            title: '雨檐下的旧账单',
            opening: '柜台暗格滑出一张泛黄的船货清单，日期恰是三年前失事当夜。',
            core: '对照清单上的私印，辨认谁在暗中替失踪船员善后。',
            development: '巷口传来熟人试探的脚步声，必须决定藏起还是当面质询。',
            closing: '确立同盟或埋下新的猜忌。',
            estimatedTurns: 3,
            isCrisis: false,
          ),
          sdk.StoryCue(
            id: 'cue_harbor_raid',
            title: '三号泊位突击封锁',
            opening: '码头的铁闸忽然落下，潮汐司提灯队开始逐户查验通行印。',
            core: '在搜查逼近前转移关键证物并稳住店中气氛。',
            development: '巡哨头目察觉后窗异动，步步紧逼试探口风。',
            closing: '涉险过关或被迫改道转移。',
            estimatedTurns: 4,
            isCrisis: true,
          ),
        ],
      );
    }
    return const sdk.DirectorBackstage();
  }

  sdk.DirectorBackstage _backstageFor(String sessionId) =>
      _directorBackstages.putIfAbsent(
        sessionId,
        () => _defaultDemoBackstage(sessionId),
      );

  List<sdk.Thread> _demoClockThreadsFor(StageStateVm state) {
    return state.threads
        .where(
          (t) =>
              t.status != '已推进' &&
              (t.clockKind == sdk.ClockKind.eventPressure ||
                  (t.dueClockLabel != null &&
                      t.dueClockLabel!.trim().isNotEmpty)),
        )
        .map(
          (t) => sdk.Thread(
            id: t.id,
            title: t.title,
            kind: t.kind,
            status: sdk.ThreadStatus.open,
            summary: t.summary,
            deadline: t.dueClockLabel,
            dueWorldTime:
                t.dueClockLabel != null && t.dueClockLabel!.trim().isNotEmpty
                ? 60
                : null,
            clockKind: t.clockKind,
            pressure: t.pressure,
            pressureMax: t.pressureMax,
            triggerCondition: t.triggerCondition,
            evidenceClaimIds: t.evidenceClaimIds,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<sdk.DirectorStateView> directorState(String sessionId) async {
    final current = _requireSession(sessionId);
    return sdk.DirectorStateView(
      backstage: _backstageFor(sessionId),
      backstageRunning: _directorBackstageRunning[sessionId] ?? false,
      backstageError: _directorBackstageErrors[_backstageErrorKey(sessionId)],
      clockThreads: _demoClockThreadsFor(current),
    );
  }

  @override
  Future<sdk.DirectorStateView> refreshDirectorCues(
    String sessionId, {
    String? profileId,
  }) async {
    final current = _requireSession(sessionId);
    if (!_policy.enableDirector || !current.enableDirector) {
      throw const sdk.ApiFailure(
        sdk.ApiError(code: 'director.disabled', message: '请先开启片场导演。'),
      );
    }
    if (current.directorMode == sdk.DirectorMode.stagehand) {
      throw const sdk.ApiFailure(
        sdk.ApiError(code: 'director.stagehand', message: '纯场记模式不生成待命切口。'),
      );
    }
    if (_directorBackstageRunning[sessionId] == true) {
      throw const sdk.ApiFailure(
        sdk.ApiError(
          code: 'director.backstage_busy',
          message: '幕后编剧正在准备切口，请稍候。',
        ),
      );
    }
    final prev = _backstageFor(sessionId);
    final freshId = _nextId('cue');
    final nextCues = <sdk.StoryCue>[
      sdk.StoryCue(
        id: freshId,
        title: '雾钟后的陌生敲门声',
        opening: '雨势骤歇时，后廊门环被极轻地扣响三下。',
        core: '来客带着与旧船单相互矛盾的新消息。',
        development: '对方不急于表态，只观察你如何回应细节。',
        closing: '将取舍交还给现场人物。',
        estimatedTurns: 2,
        isCrisis: false,
      ),
    ];
    _directorBackstages[sessionId] = sdk.DirectorBackstage(
      activeArc: prev.activeArc,
      cueBox: nextCues,
      directed: prev.directed,
      highTensionStreak: prev.highTensionStreak,
      omniscientArcTitles: prev.omniscientArcTitles,
      recentArcTitles: prev.recentArcTitles,
      recentSeedIds: prev.recentSeedIds,
      sourceCommitId: prev.sourceCommitId,
      turnsSincePlan: 0,
    );
    _directorBackstageErrors.remove(_backstageErrorKey(sessionId));
    return directorState(sessionId);
  }

  @override
  Future<sdk.DirectorConferResult> conferDirector(
    String sessionId, {
    required String message,
    List<sdk.DirectorChatTurn> history = const <sdk.DirectorChatTurn>[],
    String? profileId,
  }) async {
    _requireSession(sessionId);
    final trimmed = message.trim();
    if (trimmed.isEmpty) {
      throw const sdk.ApiFailure(
        sdk.ApiError(code: 'invalid_argument', message: '请输入想和导演讨论的内容。'),
      );
    }
    final singleStep =
        trimmed.contains('一拍') ||
        trimmed.contains('单拍') ||
        trimmed.contains('下场戏');
    final proposal = singleStep
        ? sdk.DirectedProposal(
            title: '下场戏切入',
            steps: <String>['围绕「$trimmed」抛出一个具体动作钩子，交由主角当场回应。'],
          )
        : sdk.DirectedProposal(
            title: '檐下暗流试探',
            steps: <String>[
              '借雨夜声响自然引入「$trimmed」相关线索',
              '让在场角色流露半真半假的试探态度',
              '在分岔点停住，把下一步决断交给玩家',
            ],
          );
    return sdk.DirectorConferResult(
      reply: singleStep
          ? '明白，我们可以只给下场戏递一个轻钩子，不锁多拍，让现场自然接住你的节奏。'
          : '收到，可以按三拍小节奏慢慢把气氛推起来，每拍都把决定权留给你。如果满意可以直接启用下面的轻轨道。',
      proposal: proposal,
    );
  }

  @override
  Future<sdk.DirectorStateView> applyDirectedTrack(
    String sessionId, {
    sdk.DirectedTrack? track,
  }) async {
    _requireSession(sessionId);
    final prev = _backstageFor(sessionId);
    if (track != null) {
      final cleanSteps = track.steps
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(growable: false);
      if (cleanSteps.isEmpty) {
        throw const sdk.ApiFailure(
          sdk.ApiError(code: 'invalid_argument', message: '请填写可见的导演走位。'),
        );
      }
      _directorBackstages[sessionId] = sdk.DirectorBackstage(
        activeArc: prev.activeArc,
        cueBox: prev.cueBox,
        directed: sdk.DirectedTrack(
          title: track.title.trim().isEmpty ? '定向戏条' : track.title.trim(),
          steps: cleanSteps,
          currentStep: 0,
          detourTurns: 0,
        ),
        highTensionStreak: prev.highTensionStreak,
        recentArcTitles: prev.recentArcTitles,
        recentSeedIds: prev.recentSeedIds,
        sourceCommitId: prev.sourceCommitId,
        turnsSincePlan: prev.turnsSincePlan,
      );
    } else {
      _directorBackstages[sessionId] = sdk.DirectorBackstage(
        activeArc: prev.activeArc,
        cueBox: prev.cueBox,
        directed: null,
        highTensionStreak: prev.highTensionStreak,
        recentArcTitles: prev.recentArcTitles,
        recentSeedIds: prev.recentSeedIds,
        sourceCommitId: prev.sourceCommitId,
        turnsSincePlan: prev.turnsSincePlan,
      );
    }
    _directorPreviews.remove(sessionId);
    return directorState(sessionId);
  }

  @override
  Future<sdk.StoryCue> rollInstantCue(
    String sessionId, {
    String? focusHint,
    String? profileId,
  }) async {
    final current = _requireSession(sessionId);
    final hint = focusHint?.trim() ?? '';
    final id = _nextId('cue');
    return sdk.StoryCue(
      id: id,
      title: hint.isEmpty ? '意外落下的铜铃声' : '贴脸变数 · $hint',
      opening: hint.isEmpty
          ? '门廊风铃无风自响，一名湿透蓑衣的熟客突然在门口停步。'
          : '顺着「$hint」的当下脉络，现场骤然多出一件不得不立刻回应的小异动。',
      core: hint.isEmpty
          ? '在众人察觉前分辨来者是求援还是试探。'
          : '围绕「$hint」展开短促张力，让双方亮出真实底牌。',
      development: '气氛微紧，细节指向此前留下的旧线索。',
      closing: '顺势落定局面，留出新的行动余地。',
      estimatedTurns: 2,
      isCrisis: current.directorMode == sdk.DirectorMode.director ||
          current.directorMode == sdk.DirectorMode.arc,
    );
  }

  @override
  Future<sdk.DirectorStateView> updateDirectorArc(
    String sessionId, {
    String? activateCueId,
    sdk.StoryCue? customCue,
    bool abandonActiveArc = false,
  }) async {
    _requireSession(sessionId);
    final prev = _backstageFor(sessionId);
    sdk.ActiveArc? nextArc;
    var nextCueBox = List<sdk.StoryCue>.of(prev.cueBox);
    if (abandonActiveArc) {
      nextArc = null;
    } else if (activateCueId != null && activateCueId.trim().isNotEmpty) {
      final idx = nextCueBox.indexWhere((c) => c.id == activateCueId);
      if (idx < 0) {
        throw const sdk.ApiFailure(
          sdk.ApiError(code: 'invalid_argument', message: '切口已更新，请重新选择。'),
        );
      }
      final picked = nextCueBox.removeAt(idx);
      nextArc = sdk.ActiveArc(
        cue: picked,
        stage: sdk.ArcStage.opening,
        turnsElapsed: 0,
        maxTurns: picked.estimatedTurns.clamp(2, 6),
        closeToken: _nextId('arc'),
      );
    } else if (customCue != null) {
      nextArc = sdk.ActiveArc(
        cue: customCue,
        stage: sdk.ArcStage.opening,
        turnsElapsed: 0,
        maxTurns: customCue.estimatedTurns.clamp(2, 6),
        closeToken: _nextId('arc'),
      );
    } else {
      throw const sdk.ApiFailure(
        sdk.ApiError(
          code: 'invalid_argument',
          message: '请选择一个当前视角可用的切口，或结束事件弧。',
        ),
      );
    }
    _directorBackstages[sessionId] = sdk.DirectorBackstage(
      activeArc: nextArc,
      cueBox: List<sdk.StoryCue>.unmodifiable(nextCueBox),
      directed: prev.directed,
      highTensionStreak: prev.highTensionStreak,
      recentArcTitles: prev.recentArcTitles,
      recentSeedIds: prev.recentSeedIds,
      sourceCommitId: prev.sourceCommitId,
      turnsSincePlan: prev.turnsSincePlan,
    );
    _directorPreviews.remove(sessionId);
    return directorState(sessionId);
  }

  @override
  Future<List<PluginKvEntry>> listScenarioKv(String sessionId) async {
    _requireSession(sessionId);
    final kv = _demoScenarioKv[sessionId] ?? const <String, Object?>{};
    return kv.entries
        .map((e) => PluginKvEntry(key: e.key, value: e.value))
        .toList(growable: false);
  }

  @override
  Future<WorldState> loadWorldState(String sessionId) async =>
      _buildDemoWorldState(_requireSession(sessionId));

  @override
  Future<WorldState> commitScenarioState(
    String sessionId, {
    sdk.CognitivePatch? patch,
    List<KvPatchItem> kvPatch = const <KvPatchItem>[],
  }) async {
    var current = _requireSession(sessionId);
    if (patch == null && kvPatch.isEmpty) {
      return _buildDemoWorldState(current);
    }
    current = _applyDemoCognitivePatch(current, patch);
    _applyDemoScenarioKvPatch(sessionId, current, kvPatch);
    _commitActiveBranchState(sessionId, current);
    return _buildDemoWorldState(_requireSession(sessionId));
  }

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
    var current = _requireSession(sessionId);
    if (prePatch != null) {
      current = _applyDemoCognitivePatch(current, prePatch);
    }
    if (scenarioKvPatch.isNotEmpty) {
      _applyDemoScenarioKvPatch(sessionId, current, scenarioKvPatch);
    }
    final directorBrief = skipReply
        ? null
        : _consumeOrBuildDirectorBrief(
            current,
            directorPreviewId: directorPreviewId,
            directorBriefOverride: directorBriefOverride,
            content: text,
            guidance: outcomeBrief,
          );
    final playerFloor = current.passages.length + 1;
    final replyFloor = playerFloor + 1;

    final playerPassage = PassageVm(
      id: _nextId('p'),
      floor: playerFloor,
      kind: StoryPassageKind.player,
      speakerName: '我',
      content: text,
    );

    if (skipReply) {
      _commitActiveBranchState(
        sessionId,
        current.copyWith(
          session: current.session.copyWith(
            lastExcerpt: text,
            floorCount: playerFloor,
            updatedAtLabel: '刚刚',
          ),
          passages: [...current.passages, playerPassage],
        ),
      );
      onStream?.call(accepted: true);
      return _requireSession(sessionId);
    }

    onStream?.call(accepted: true);
    final injectedFailure = nextSendFailure;
    if (injectedFailure != null) {
      nextSendFailure = null;
      final reverted = revertOnSendFailure && prePatch == null;
      if (!reverted) {
        _commitActiveBranchState(
          sessionId,
          current.copyWith(
            session: current.session.copyWith(
              lastExcerpt: text,
              floorCount: playerFloor,
              updatedAtLabel: '刚刚',
            ),
            passages: [...current.passages, playerPassage],
          ),
        );
      } else {
        onStream?.call(userReverted: true);
      }
      throw AcceptedMessageFailure(injectedFailure, userReverted: reverted);
    }

    if (nextSendCancelRevert) {
      nextSendCancelRevert = false;
      onStream?.call(
        finishReason: FinishReasonKind.cancelled,
        userReverted: true,
      );
      return _requireSession(sessionId);
    }

    final replyText = _composeDemoReply(current.session.characterName, text);

    final updatedTrackers = current.trackers
        .map((t) {
          if (t.kind == TrackerKind.numeric && t.defId == 'tr_trust') {
            final nextVal = (t.numericValue + 2).clamp(t.min, t.max);
            return t.copyWith(numericValue: nextVal, delta: 2);
          }
          return t;
        })
        .toList(growable: false);

    final replyPassageId = _nextId('p');
    _emitDemoReply(current, replyPassageId, replyText, onStream);
    final replyPassage = PassageVm(
      id: replyPassageId,
      floor: replyFloor,
      kind: StoryPassageKind.dialogue,
      speakerName: current.session.characterName,
      speakerSubtitle: current.session.characterSubtitle,
      speakerAvatarAssetId: current.session.avatarAssetId,
      content: replyText,
      finishReason: FinishReasonKind.stop,
      modelName: current.activeModelId,
      audioLine: AudioLineVm(
        id: _nextId('aud'),
        passageId: replyPassageId,
        speakerName: current.session.characterName,
        voiceName: '江南微倦 · 女中音',
        duration: const Duration(seconds: 7),
      ),
      evolution: _policy.enableAgentTools && current.enableAgentTools
          ? EvolutionSummaryVm(
              worldChangesCount: 1,
              toolCallCount: 1,
              changeHighlights: <String>[
                '回应行动：「${text.length > 18 ? '${text.substring(0, 18)}…' : text}」',
              ],
              toolTraces: const <String>['记忆检索（严格视角）→ 命中 3 条'],
            )
          : null,
      directorBrief: directorBrief,
      actionSuggestions: !withPluginSuggestions
          ? const []
          : const <ActionSuggestionItem>[
              ActionSuggestionItem(
                id: 'sug_follow_1',
                label: '借灯细看信纸水印',
                promptText: '我把信纸凑近黄铜马灯的暖光，仔细辨认夹层里的暗纹。',
              ),
              ActionSuggestionItem(
                id: 'sug_follow_2',
                label: '询问后巷脱身路线',
                promptText: '「如果巡逻队真摸到后巷，你打算从哪条路走？」',
              ),
            ],
    );

    final nextState = current.copyWith(
      session: current.session.copyWith(
        lastExcerpt: replyText,
        floorCount: replyFloor,
        updatedAtLabel: '刚刚',
      ),
      passages: <PassageVm>[...current.passages, playerPassage, replyPassage],
      trackers: updatedTrackers,
      microFrontendState: _enrichMicroFrontendState(
        flat: <String, Object?>{
          ...current.microFrontendState,
          '当前层': replyFloor,
          '最新动向': text.length > 12 ? '${text.substring(0, 12)}…' : text,
        },
        clockLabel: current.session.clockLabel,
        trackers: updatedTrackers,
        entities: current.entities,
        threads: current.threads,
        suggestions: _suggestionsFromPassages(<PassageVm>[replyPassage]),
      ),
    );
    final activeBranchId = _activeBranchIdOf(current);
    _recordFloorState(
      sessionId,
      activeBranchId,
      playerFloor,
      trackers: current.trackers,
      microFrontendState: current.microFrontendState,
    );
    _commitActiveBranchState(sessionId, nextState);
    _recordLog(
      DevLogCategoryVm.llm,
      DevLogLevelVm.info,
      '舞台回复生成完成（第 $replyFloor 层）',
      details: 'session=$sessionId, chars=${replyText.length}',
      durationMs: 180,
    );
    return _requireSession(sessionId);
  }

  String _composeDemoReply(String speaker, String input) {
    if (input.contains('拆信') || input.contains('里屋')) {
      return '$speaker掀开靛青布帘，反手拨亮里屋的煤油台灯。拆信刀划开松烟火漆时发出轻脆的裂响，泛黄纸页间滑落半枚带盐渍的黄铜钥匙：「看来写信的人，比我们更早料到今夜会封港。」';
    }
    if (input.contains('窗') || input.contains('巡')) {
      return '$speaker吹熄了靠窗的一盏蜡烛，只留桌案微光。百叶窗缝外，两束昏黄提灯光柱正从巷口缓缓扫过石阶：「别出声，那是潮汐司的夜巡队，过完这半盏茶便会转去二号泊位。」';
    }
    return '$speaker听完你的话，指腹沿着青瓷茶盏边缘轻轻转了半圈，目光沉静如夜海：「你挑的时机倒准。既然话说到这里，我便把压在账簿底下那半页航行日志也一并给你看。」';
  }

  @override
  Future<StageStateVm> nextTurn(
    String sessionId, {
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    bool retryPendingUser = false,
    StageStreamCallback? onStream,
  }) async {
    final current = _requireSession(sessionId);
    final directorBrief = _consumeOrBuildDirectorBrief(
      current,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
    );
    final nextFloor = current.passages.length + 1;
    const text =
        '窗外忽然传来远处灯塔低沉的雾号声，连绵三响在石板巷里久久回荡。炭炉上的铜壶恰在此时滚起细泡，白气袅袅升腾，将桌案上的旧海图浸得微微发软。';
    final id = _nextId('p');
    _emitDemoReply(current, id, text, onStream);
    final narration = PassageVm(
      id: id,
      floor: nextFloor,
      kind: StoryPassageKind.narration,
      content: text,
      finishReason: FinishReasonKind.stop,
      modelName: current.activeModelId,
      evolution: const EvolutionSummaryVm(
        worldChangesCount: 1,
        changeHighlights: <String>['世界时钟推进：海港响起三声雾号'],
      ),
      directorBrief: directorBrief,
    );
    final updated = current.copyWith(
      session: current.session.copyWith(
        floorCount: nextFloor,
        lastExcerpt: narration.content,
        updatedAtLabel: '刚刚',
      ),
      passages: <PassageVm>[...current.passages, narration],
    );
    _commitActiveBranchState(sessionId, updated);
    return _requireSession(sessionId);
  }

  @override
  Future<bool> stopGeneration(String sessionId) async => true;

  String? _replyVariantKey(StageStateVm stage) {
    if (stage.passages.length <= 1 || stage.passages.last.isUser) return null;
    final parentId = stage.passages[stage.passages.length - 2].id;
    return '${stage.session.id}|${_activeBranchIdOf(stage)}|$parentId';
  }

  static String _replyVariantPreview(String content) {
    final normalized = content.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.length <= 80) return normalized;
    return normalized.substring(0, 80);
  }

  @override
  Future<ReplyVariantsVm> listReplyVariants(String sessionId) async {
    final current = _requireSession(sessionId);
    final key = _replyVariantKey(current);
    if (key == null) return ReplyVariantsVm.empty;
    final last = current.passages.last;
    final parentId = current.passages[current.passages.length - 2].id;
    final stored = _replyVariants[key];
    final list = _editedPassageIds.contains(last.id)
        ? <PassageVm>[last]
        : (stored != null && stored.any((p) => p.id == last.id))
        ? stored
        : <PassageVm>[last];
    final activeIdx = list.indexWhere((p) => p.id == last.id);
    return ReplyVariantsVm(
      parentCommitId: 'c_$parentId',
      activeNodeId: last.id,
      activeIndex: activeIdx < 0 ? 0 : activeIdx,
      variants: list
          .asMap()
          .entries
          .map(
            (e) => ReplyVariantVm(
              nodeId: e.value.id,
              commitId: 'c_${e.value.id}',
              createdAt: e.key + 1,
              preview: _replyVariantPreview(e.value.content),
              finishReason: e.value.finishReason,
            ),
          )
          .toList(growable: false),
    );
  }

  @override
  Future<StageStateVm> selectReplyVariant(
    String sessionId,
    String nodeId,
  ) async {
    _directorPreviews.remove(sessionId);
    final current = _requireSession(sessionId);
    final key = _replyVariantKey(current);
    if (key == null) {
      throw const sdk.ApiFailure(
        sdk.ApiError(code: 'input.invalid', message: '末楼不是模型回复。'),
      );
    }
    final last = current.passages.last;
    if (_editedPassageIds.contains(last.id)) {
      if (nodeId == last.id) return current;
      throw const sdk.ApiFailure(
        sdk.ApiError(code: 'input.invalid', message: '请选择当前末楼的有效回复候选。'),
      );
    }
    final stored = _replyVariants[key];
    final target =
        stored
            ?.where((p) => p.id == nodeId && !_editedPassageIds.contains(p.id))
            .firstOrNull ??
        (last.id == nodeId ? last : null);
    if (target == null) {
      throw const sdk.ApiFailure(
        sdk.ApiError(code: 'input.invalid', message: '请选择当前末楼的有效回复候选。'),
      );
    }
    if (target.id == last.id) {
      return current;
    }
    final updatedPassages = <PassageVm>[
      ...current.passages.sublist(0, current.passages.length - 1),
      target,
    ];
    final updated = current.copyWith(
      headCommitId: 'c_${target.id}',
      session: current.session.copyWith(
        lastExcerpt: target.content,
        updatedAtLabel: '刚刚',
      ),
      passages: updatedPassages,
    );
    _commitActiveBranchState(sessionId, updated);
    return _requireSession(sessionId);
  }

  @override
  Future<StageStateVm> regenerateLast(
    String sessionId, {
    String? guidance,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    final current = _requireSession(sessionId);
    if (current.passages.isEmpty) return current;
    final directorBrief = _consumeOrBuildDirectorBrief(
      current,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      guidance: guidance,
      regenerate: true,
    );
    final last = current.passages.last;
    final variantKey = _replyVariantKey(current);
    final existing = variantKey == null
        ? null
        : _replyVariants.putIfAbsent(
            variantKey,
            () => _editedPassageIds.contains(last.id)
                ? <PassageVm>[]
                : <PassageVm>[last],
          );
    if (existing != null &&
        !_editedPassageIds.contains(last.id) &&
        !existing.any((p) => p.id == last.id)) {
      existing.add(last);
    }
    final versionNum = (existing?.length ?? 0) + 1;
    final trimmedGuidance = guidance?.trim();
    final guidanceSuffix =
        (trimmedGuidance != null && trimmedGuidance.isNotEmpty)
        ? '（按指导：$trimmedGuidance）'
        : '';
    final speaker = last.speakerName ?? '她';
    final altText = switch (versionNum % 3) {
      2 =>
        '$speaker沉默片刻，将黄铜镇纸重新挪回信封一角，唇角浮起一丝极淡的弧度：「既是故人托付，那这盏茶算我请的——不过进里屋之前，先把你衣摆上的码头泥擦干净。」$guidanceSuffix',
      0 =>
        '$speaker指尖轻敲柜台，抬眼扫过门缝外漫进来的海雾，压低声音道：「这章印我三年前在旧港见过一次。先把马灯熄了，随我从后廊走。」$guidanceSuffix',
      _ =>
        '$speaker将火漆信封贴在灯罩旁照了半息，神色骤然凝重，把青瓷茶盏推回你手边：「别急着开口，外头廊下刚多了两道脚步声。」$guidanceSuffix',
    };
    final nextId = variantKey == null ? last.id : _nextId('p');
    onStream?.call(accepted: true);
    _emitDemoReply(current, nextId, altText, onStream);

    // 重刷清除旧文本上的过期锚点、旧插画、旧音轨与旧检定记录
    final refreshed = PassageVm(
      id: nextId,
      floor: last.floor,
      kind: last.kind,
      content: altText,
      speakerName: last.speakerName,
      speakerSubtitle: last.speakerSubtitle,
      speakerAvatarAssetId: last.speakerAvatarAssetId,
      resolvedSpeakerAvatar: last.resolvedSpeakerAvatar,
      finishReason: FinishReasonKind.stop,
      modelName: current.activeModelId,
      savedAnchors: const <StoryAnnotationAnchor>[],
      illustrations: const <IllustrationVm>[],
      audioSegments: const <AudioLineVm>[],
      evolution: const EvolutionSummaryVm(
        worldChangesCount: 1,
        changeHighlights: <String>['已重刷末段并重置旧引文与检定记录'],
      ),
      directorBrief: directorBrief,
    );
    existing?.add(refreshed);
    final updatedPassages = <PassageVm>[
      ...current.passages.sublist(0, current.passages.length - 1),
      refreshed,
    ];
    final updated = current.copyWith(
      headCommitId: 'c_$nextId',
      session: current.session.copyWith(
        lastExcerpt: altText,
        updatedAtLabel: '刚刚',
      ),
      passages: updatedPassages,
    );
    _commitActiveBranchState(sessionId, updated);
    return _requireSession(sessionId);
  }

  List<StoryAnnotationAnchor> _reanchorSaved(
    String nextContent,
    List<StoryAnnotationAnchor> anchors,
  ) {
    final reanchored = <StoryAnnotationAnchor>[];
    for (final anchor in anchors) {
      final quote = (anchor.preview ?? '').trim();
      if (quote.isNotEmpty) {
        final idx = nextContent.indexOf(quote);
        if (idx >= 0) {
          reanchored.add(
            anchor.copyWith(start: idx, end: idx + quote.length, isSaved: true),
          );
        }
      } else if (anchor.end <= nextContent.length &&
          anchor.start < anchor.end) {
        reanchored.add(anchor);
      }
    }
    return reanchored;
  }

  @override
  Future<StageStateVm> editPassage(
    String sessionId,
    String passageId,
    String content,
  ) async {
    _directorPreviews.remove(sessionId);
    final current = _requireSession(sessionId);
    final original = current.passages
        .where((p) => p.id == passageId)
        .firstOrNull;
    if (original == null || original.content == content) {
      return current;
    }
    final updatedPassages = current.passages
        .map((p) {
          if (p.id != passageId) return p;
          final reanchored = _reanchorSaved(content, p.savedAnchors);
          final validAnchorIds = reanchored.map((a) => a.id).toSet();
          final updatedIllus = p.illustrations
              .map((illus) {
                if (illus.anchorId != null &&
                    !validAnchorIds.contains(illus.anchorId)) {
                  return IllustrationVm(
                    id: illus.id,
                    passageId: illus.passageId,
                    anchorId: null,
                    quote: null,
                    candidates: illus.candidates,
                    activeIndex: illus.activeIndex,
                    aspectRatio: illus.aspectRatio,
                  );
                }
                return illus;
              })
              .toList(growable: false);

          return p.copyWith(
            content: content,
            savedAnchors: reanchored,
            illustrations: updatedIllus,
            clearAudioLine: true,
            audioSegments: const <AudioLineVm>[],
          );
        })
        .toList(growable: false);

    final updated = current.copyWith(
      session: updatedPassages.isEmpty
          ? current.session
          : current.session.copyWith(lastExcerpt: updatedPassages.last.content),
      passages: updatedPassages,
    );
    _editedPassageIds.add(passageId);
    final variantKey = _replyVariantKey(updated);
    if (variantKey != null && _replyVariants.containsKey(variantKey)) {
      final list = _replyVariants[variantKey]!;
      list.removeWhere((p) => p.id == passageId);
      if (list.isEmpty) {
        _replyVariants.remove(variantKey);
      }
    }
    _commitActiveBranchState(sessionId, updated);
    return _requireSession(sessionId);
  }

  @override
  Future<StageStateVm> deleteFromPassage(
    String sessionId,
    String passageId,
  ) async {
    _directorPreviews.remove(sessionId);
    final current = _requireSession(sessionId);
    final idx = current.passages.indexWhere((p) => p.id == passageId);
    if (idx < 0) return current;
    final oldKey = _replyVariantKey(current);
    final deletedIds = current.passages.sublist(idx).map((p) => p.id).toSet();
    if (oldKey != null) {
      _replyVariants[oldKey]?.removeWhere((p) => deletedIds.contains(p.id));
      if (_replyVariants[oldKey]?.isEmpty ?? false) {
        _replyVariants.remove(oldKey);
      }
    }
    final kept = current.passages.sublist(0, idx);
    final floorCount = kept.isEmpty ? 0 : kept.last.floor;
    final updated = current.copyWith(
      session: current.session.copyWith(
        floorCount: floorCount,
        lastExcerpt: kept.isEmpty ? '' : kept.last.content,
      ),
      passages: kept,
    );
    _commitActiveBranchState(sessionId, updated);
    return _requireSession(sessionId);
  }

  @override
  Future<StageStateVm> branchFromPassage(
    String sessionId,
    String passageId,
    String branchName,
  ) async {
    _directorPreviews.remove(sessionId);
    final current = _requireSession(sessionId);
    // 1. 先完整落盘当前活跃分支的最新状态，确保原世界线毫发无损
    final prevActiveId = _activeBranchIdOf(current);
    final prevActiveRef = current.branches
        .where((b) => b.id == prevActiveId)
        .firstOrNull;
    if (prevActiveRef != null && !prevActiveRef.isBookmark) {
      _branchSnapshots.putIfAbsent(
        sessionId,
        () => <String, _DemoBranchSnapshot>{},
      )[prevActiveId] = _DemoBranchSnapshot.fromStage(
        current,
      );
    }

    // 2. 切取目标层之前的共享前缀并构造独立新分支快照
    final idx = current.passages.indexWhere((p) => p.id == passageId);
    final cut = idx >= 0
        ? current.passages.sublist(0, idx + 1)
        : List<PassageVm>.from(current.passages);
    final headFloor = cut.isEmpty ? 1 : cut.last.floor;
    final cutClaims = current.claims
        .where((c) => c.floor <= headFloor)
        .toList(growable: false);
    final cutClaimIds = cutClaims.map((c) => c.id).toSet();
    final cutThreads = current.threads
        .where(
          (t) =>
              t.evidenceClaimIds.isEmpty ||
              t.evidenceClaimIds.any(cutClaimIds.contains),
        )
        .toList(growable: false);
    final cutStarMap = _filterStarMapForFloor(
      current.starMap,
      headFloor,
      current.session.clockLabel,
    );
    final cutRecallXRay = _filterRecallForFloor(
      current.recallXRay,
      cutStarMap,
      headFloor,
    );

    // 3. 回退或重建目标楼层的轨道值与微前端态，绝不残留未来楼层内容
    final prevHistory = _floorHistory[sessionId]?[prevActiveId];
    _DemoFloorState? floorSnap = prevHistory?[headFloor];
    if (floorSnap == null && prevHistory != null && prevHistory.isNotEmpty) {
      final eligible = prevHistory.keys.where((f) => f <= headFloor).toList()
        ..sort();
      if (eligible.isNotEmpty) {
        floorSnap = prevHistory[eligible.last];
      }
    }

    final List<TrackerValueVm> cutTrackers;
    final Map<String, Object?> cutMicroState;
    if (floorSnap != null) {
      cutTrackers = List<TrackerValueVm>.from(floorSnap.trackers);
      cutMicroState = Map<String, Object?>.from(floorSnap.microFrontendState);
    } else {
      final char = _characters
          .where((c) => c.id == current.session.characterId)
          .firstOrNull;
      final playerTurns = cut
          .where((p) => p.kind == StoryPassageKind.player)
          .length;
      cutTrackers = char != null
          ? char.trackers
                .map((def) {
                  if (def.kind == TrackerKind.numeric && def.id == 'tr_trust') {
                    final val = (def.initialNumeric + playerTurns * 2).clamp(
                      def.min,
                      def.max,
                    );
                    return TrackerValueVm(
                      defId: def.id,
                      label: def.label,
                      kind: def.kind,
                      numericValue: val,
                      min: def.min,
                      max: def.max,
                      textValue: def.initialText,
                      unit: def.unit,
                      tone: def.tone,
                    );
                  }
                  return TrackerValueVm(
                    defId: def.id,
                    label: def.label,
                    kind: def.kind,
                    numericValue: def.initialNumeric,
                    min: def.min,
                    max: def.max,
                    textValue: def.initialText,
                    unit: def.unit,
                    tone: def.tone,
                  );
                })
                .toList(growable: false)
          : List<TrackerValueVm>.from(current.trackers);
      final rebuilt = Map<String, Object?>.from(current.microFrontendState);
      rebuilt.remove('当前层');
      rebuilt.remove('最新动向');
      final trust = cutTrackers.where((t) => t.defId == 'tr_trust').firstOrNull;
      if (trust != null && rebuilt.containsKey('信任')) {
        rebuilt['信任'] = trust.numericValue.round();
      }
      final lastPlayer = cut
          .where((p) => p.kind == StoryPassageKind.player)
          .lastOrNull;
      if (lastPlayer != null) {
        rebuilt['当前层'] = headFloor;
        rebuilt['最新动向'] = lastPlayer.content.length > 12
            ? '${lastPlayer.content.substring(0, 12)}…'
            : lastPlayer.content;
      }
      cutMicroState = _enrichMicroFrontendState(
        flat: rebuilt,
        clockLabel: current.session.clockLabel,
        trackers: cutTrackers,
        entities: current.entities,
        threads: cutThreads,
        suggestions: _suggestionsFromPassages(cut),
      );
    }

    final newBranchId = _nextId('br');
    final newBranch = BranchRefVm(
      id: newBranchId,
      name: branchName.trim().isEmpty ? '新分支 #$headFloor' : branchName.trim(),
      isBookmark: false,
      headFloor: headFloor,
      clockLabel: current.session.clockLabel,
      updatedAtLabel: '刚刚',
      excerpt: cut.isEmpty ? '' : cut.last.content,
      isActive: true,
      parentName: current.session.activeBranchName,
    );
    final nextBranches = <BranchRefVm>[
      ...current.branches.map((b) => b.copyWith(isActive: false)),
      newBranch,
    ];
    final updated = current.copyWith(
      session: current.session.copyWith(
        activeBranchName: newBranch.name,
        floorCount: headFloor,
        lastExcerpt: cut.isEmpty ? '' : cut.last.content,
      ),
      passages: cut,
      trackers: cutTrackers,
      claims: cutClaims,
      threads: cutThreads,
      starMap: cutStarMap,
      recallXRay: cutRecallXRay,
      branches: nextBranches,
      microFrontendState: cutMicroState,
    );
    _branchSnapshots.putIfAbsent(
      sessionId,
      () => <String, _DemoBranchSnapshot>{},
    )[newBranchId] = _DemoBranchSnapshot.fromStage(
      updated,
      scenarioKv: _demoScenarioKv[sessionId] ?? const <String, Object?>{},
    );
    if (prevHistory != null) {
      for (final entry in prevHistory.entries) {
        if (entry.key <= headFloor) {
          _recordFloorState(
            sessionId,
            newBranchId,
            entry.key,
            trackers: entry.value.trackers,
            microFrontendState: entry.value.microFrontendState,
          );
        }
      }
    }
    _recordFloorState(
      sessionId,
      newBranchId,
      headFloor,
      trackers: cutTrackers,
      microFrontendState: cutMicroState,
    );
    _sessions[sessionId] = updated;
    return updated;
  }

  @override
  Future<StageStateVm> switchBranch(String sessionId, String branchId) async {
    _directorPreviews.remove(sessionId);
    final current = _requireSession(sessionId);
    final target = current.branches.where((b) => b.id == branchId).firstOrNull;
    if (target == null) return current;

    // 先保存当前活跃分支（非书签）的最新状态
    final prevActiveId = _activeBranchIdOf(current);
    final prevActiveRef = current.branches
        .where((b) => b.id == prevActiveId)
        .firstOrNull;
    if (prevActiveRef != null && !prevActiveRef.isBookmark) {
      _branchSnapshots.putIfAbsent(
        sessionId,
        () => <String, _DemoBranchSnapshot>{},
      )[prevActiveId] = _DemoBranchSnapshot.fromStage(
        current,
        scenarioKv: _demoScenarioKv[sessionId] ?? const <String, Object?>{},
      );
    }

    if (target.isBookmark) {
      // 从不可变书签读档：派生一条独立可读写的恢复分支，绝不破坏原书签与其他分支
      final snap = _bookmarkSnapshots[sessionId]?[target.id];
      if (snap == null) return current;
      final restoredBranchId = _nextId('br');
      final restoredBranch = BranchRefVm(
        id: restoredBranchId,
        name: '读档 · ${target.name}',
        isBookmark: false,
        headFloor: snap.floorCount,
        clockLabel: snap.clockLabel,
        updatedAtLabel: '刚刚',
        excerpt: snap.lastExcerpt,
        isActive: true,
        parentName: target.name,
      );
      final nextBranches = <BranchRefVm>[
        ...current.branches.map((b) => b.copyWith(isActive: false)),
        restoredBranch,
      ];
      final restored = snap.applyTo(
        current,
        activeBranchName: restoredBranch.name,
        branches: nextBranches,
      );
      _demoScenarioKv[sessionId] = Map<String, Object?>.from(snap.scenarioKv);
      _branchSnapshots.putIfAbsent(
        sessionId,
        () => <String, _DemoBranchSnapshot>{},
      )[restoredBranchId] = _DemoBranchSnapshot.fromStage(
        restored,
        floorHistory: snap.floorHistory,
        scenarioKv: snap.scenarioKv,
      );
      for (final entry in snap.floorHistory.entries) {
        _recordFloorState(
          sessionId,
          restoredBranchId,
          entry.key,
          trackers: entry.value.trackers,
          microFrontendState: entry.value.microFrontendState,
        );
      }
      _recordFloorState(
        sessionId,
        restoredBranchId,
        snap.floorCount,
        trackers: restored.trackers,
        microFrontendState: restored.microFrontendState,
      );
      _sessions[sessionId] = restored;
      return restored;
    }

    final snap = _branchSnapshots[sessionId]?[target.id];
    if (snap != null) {
      _demoScenarioKv[sessionId] = Map<String, Object?>.from(snap.scenarioKv);
    }
    final nextBranches = current.branches
        .map((b) => b.copyWith(isActive: b.id == target.id))
        .toList(growable: false);
    final restored = snap != null
        ? snap.applyTo(
            current,
            activeBranchName: target.name,
            branches: nextBranches,
          )
        : current.copyWith(
            session: current.session.copyWith(activeBranchName: target.name),
            branches: nextBranches,
          );
    _sessions[sessionId] = restored;
    return restored;
  }

  @override
  Future<StageStateVm> createBookmark(String sessionId, String name) async {
    final current = _requireSession(sessionId);
    final headFloor = current.passages.isEmpty
        ? 1
        : current.passages.last.floor;
    final bookmarkId = _nextId('bm');
    final bookmark = BranchRefVm(
      id: bookmarkId,
      name: name.trim().isEmpty ? '书签 · 第 $headFloor 层' : name.trim(),
      isBookmark: true,
      headFloor: headFloor,
      clockLabel: current.session.clockLabel,
      updatedAtLabel: '刚刚',
      excerpt: current.passages.isEmpty ? '' : current.passages.last.content,
      parentName: current.session.activeBranchName,
    );
    final activeBranchId = _activeBranchIdOf(current);
    final activeHistory = _floorHistory[sessionId]?[activeBranchId];
    final savedHistory = <int, _DemoFloorState>{
      if (activeHistory != null)
        for (final entry in activeHistory.entries)
          if (entry.key <= headFloor) entry.key: entry.value,
      headFloor: _DemoFloorState(
        trackers: List<TrackerValueVm>.unmodifiable(current.trackers),
        microFrontendState: Map<String, Object?>.unmodifiable(
          Map<String, Object?>.from(current.microFrontendState),
        ),
      ),
    };
    _bookmarkSnapshots.putIfAbsent(
      sessionId,
      () => <String, _DemoBranchSnapshot>{},
    )[bookmarkId] = _DemoBranchSnapshot.fromStage(
      current,
      floorHistory: savedHistory,
      scenarioKv: _demoScenarioKv[sessionId] ?? const <String, Object?>{},
    );

    final updated = current.copyWith(
      branches: <BranchRefVm>[...current.branches, bookmark],
    );
    _sessions[sessionId] = updated;
    return updated;
  }

  @override
  Future<StageStateVm> deleteBookmark(
    String sessionId,
    String bookmarkId,
  ) async {
    final current = _requireSession(sessionId);
    _bookmarkSnapshots[sessionId]?.remove(bookmarkId);
    final updated = current.copyWith(
      branches: current.branches
          .where((b) => b.id != bookmarkId)
          .toList(growable: false),
    );
    _sessions[sessionId] = updated;
    return updated;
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
    final toggled = await updateSession(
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
    final updated = toggled.copyWith(
      activeModelId: activeModelId,
      hasModelOverride: activeModelId != null ? true : null,
      epistemicStrict: epistemicStrict,
    );
    _sessions[sessionId] = updated;
    return updated.session.snapshot;
  }

  @override
  Future<StageStateVm> updateClaim(
    String sessionId,
    String claimId, {
    String? value,
    bool? confirmed,
    bool? forget,
  }) async {
    final current = _requireSession(sessionId);
    final nextClaims = forget == true
        ? current.claims.where((c) => c.id != claimId).toList(growable: false)
        : current.claims
              .map(
                (c) => c.id == claimId
                    ? c.copyWith(value: value, confirmed: confirmed)
                    : c,
              )
              .toList(growable: false);
    final updated = current.copyWith(claims: nextClaims);
    _commitActiveBranchState(sessionId, updated);
    return _requireSession(sessionId);
  }

  @override
  Future<StageStateVm> advanceOffscreenThread(
    String sessionId,
    String threadId,
  ) async {
    final current = _requireSession(sessionId);
    final nextThreads = current.threads
        .map(
          (t) => t.id == threadId
              ? t.copyWith(
                  status: '已推进',
                  summary: '${t.summary}（已于离场结算：巡逻队提前抵达二号泊位并盘查过往马车）',
                )
              : t,
        )
        .toList(growable: false);
    final newClaim = ClaimVm(
      id: _nextId('cl'),
      subject: '离场局势',
      predicate: '巡逻进展',
      value: '潮汐司巡逻小队已提前封锁二号泊位路口',
      floor: current.passages.length,
      confirmed: true,
      visibleToActor: false,
    );
    final updated = current.copyWith(
      threads: nextThreads,
      claims: <ClaimVm>[...current.claims, newClaim],
      microFrontendState: _enrichMicroFrontendState(
        flat: current.microFrontendState,
        clockLabel: current.session.clockLabel,
        trackers: current.trackers,
        entities: current.entities,
        threads: nextThreads,
        suggestions: _suggestionsFromPassages(current.passages),
      ),
    );
    _commitActiveBranchState(sessionId, updated);
    return _requireSession(sessionId);
  }

  @override
  Future<sdk.NodeMeta> backfillChronicle(
    String sessionId,
    String nodeId, {
    bool force = false,
  }) async {
    final current = _requireSession(sessionId);
    var resultFacts = 1;
    final nextPassages = current.passages
        .map((p) {
          if (p.id != nodeId) return p;
          final prev = p.evolution;
          final nextChanges = (prev?.worldChangesCount ?? 0) > 0
              ? prev!.worldChangesCount
              : 1;
          resultFacts = nextChanges;
          final nextHighlights = (prev?.changeHighlights.isNotEmpty ?? false)
              ? prev!.changeHighlights
              : const <String>['补抽归档 1 条世界事实变化'];
          return p.copyWith(
            chronicleStatus: 'done',
            evolution: (prev ?? const EvolutionSummaryVm()).copyWith(
              worldChangesCount: nextChanges,
              changeHighlights: nextHighlights,
              chronicleStatus: 'done',
              clearChronicleError: true,
            ),
          );
        })
        .toList(growable: false);
    final updated = current.copyWith(passages: nextPassages);
    _commitActiveBranchState(sessionId, updated);
    return sdk.NodeMeta(facts: resultFacts, chronicleStatus: 'done');
  }

  @override
  Future<String> exportCognition(
    String sessionId, {
    String perspective = 'public',
  }) async {
    final current = _requireSession(sessionId);
    final claims = perspective == 'director'
        ? current.claims
        : current.claims.where((c) => c.visibleToActor).toList(growable: false);
    return jsonEncode(<String, Object?>{
      'sessionId': sessionId,
      'perspective': perspective,
      'clock': current.session.clockLabel,
      'claims': claims
          .map(
            (c) => <String, Object?>{
              'subject': c.subject,
              'predicate': c.predicate,
              'value': c.value,
            },
          )
          .toList(growable: false),
    });
  }

  @override
  Future<StarMapProjectionVm> queryStarMap(
    String sessionId, {
    required bool strict,
    int? maxDepth,
    String? viewerEntityId,
  }) async {
    var map = _requireSession(sessionId).starMap;
    if (maxDepth != null && maxDepth < map.maxFloor) {
      final clamped = maxDepth < map.minFloor ? map.minFloor : maxDepth;
      map = _filterStarMapForFloor(map, clamped, map.clockLabel);
    }
    final normalizedViewer = strict ? null : viewerEntityId?.trim();
    if (normalizedViewer != null && normalizedViewer.isNotEmpty) {
      final nextNodes = map.nodes
          .map((node) {
            final override =
                _demoEntityBeliefs['$sessionId|$normalizedViewer|${node.id}'];
            if (override == null) return node;
            final isRift =
                override == 'misbelieved' || override == 'conflicted';
            return StarMapNode(
              id: node.id,
              label: node.label,
              kind: isRift
                  ? StarMapNodeKind.rift
                  : (node.kind == StarMapNodeKind.rift
                        ? StarMapNodeKind.event
                        : node.kind),
              semanticKind: node.semanticKind,
              kindLabel: isRift ? '认知裂隙' : node.kindLabel,
              sublabel: node.sublabel,
              floor: node.floor,
              exactFloor: node.exactFloor,
              detailSummary: node.detailSummary,
              detailQuote: node.detailQuote,
              detailQuotes: node.detailQuotes,
              detailMeta: node.detailMeta,
              modality: node.modality,
              sceneTag: node.sceneTag,
              aliases: node.aliases,
              zone: node.zone,
              knowledgeStatus: override,
              riftSummary: isRift ? node.riftSummary : null,
              isSecret: node.isSecret,
              isPersonLike: node.isPersonLike,
              evidenceStale: node.evidenceStale,
              hasOpenLoop: node.hasOpenLoop,
              isKnownToActor: node.isKnownToActor,
              importance: node.importance,
            );
          })
          .toList(growable: false);
      return StarMapProjectionVm(
        nodes: nextNodes,
        edges: map.edges,
        minFloor: map.minFloor,
        maxFloor: map.maxFloor,
        clockLabel: map.clockLabel,
      );
    }
    return map;
  }

  @override
  Future<void> forgetClaimForEntity(
    String sessionId,
    String entityId,
    String claimId,
  ) async {
    _requireSession(sessionId);
    _demoEntityBeliefs['$sessionId|$entityId|$claimId'] = 'unaware';
  }

  @override
  Future<void> reviseEntityBelief(
    String sessionId,
    String entityId,
    String claimId, {
    required sdk.Attitude attitude,
    String? believedValue,
  }) async {
    _requireSession(sessionId);
    final status = switch (attitude) {
      sdk.Attitude.accepts => 'believed',
      sdk.Attitude.doubts => 'conflicted',
      sdk.Attitude.rejects => 'conflicted',
      sdk.Attitude.unknown => 'unknown',
    };
    _demoEntityBeliefs['$sessionId|$entityId|$claimId'] = status;
  }

  @override
  Future<(StarMapProjectionVm, RecallXRayVm)> queryRecallXRay(
    String sessionId, {
    required bool strict,
    String query = '',
  }) async {
    final stage = _requireSession(sessionId);
    return (stage.starMap, stage.recallXRay);
  }

  @override
  Future<RecallXRayVm> queryRecallOnly(
    String sessionId, {
    required bool strict,
    String query = '',
  }) async {
    final (_, ray) = await queryRecallXRay(
      sessionId,
      strict: strict,
      query: query,
    );
    return ray;
  }

  @override
  Future<StageStateVm> generateIllustration(
    String sessionId, {
    required String passageId,
    required List<StoryAnnotationAnchor> anchors,
    required StoryGenerationIntent intent,
    required String modelId,
  }) async {
    final current = _requireSession(sessionId);
    final passage = current.passages
        .where((p) => p.id == passageId)
        .firstOrNull;
    if (passage == null) return current;

    // 多选与自动挑句均落入 savedAnchors，保证引文回跳脉冲闭环
    final effectiveAnchors = <StoryAnnotationAnchor>[];
    if (anchors.isNotEmpty) {
      for (final a in anchors) {
        final preview =
            a.preview ??
            passage.content.substring(
              a.start.clamp(0, passage.content.length),
              a.end.clamp(0, passage.content.length),
            );
        effectiveAnchors.add(a.copyWith(isSaved: true, preview: preview));
      }
    } else {
      final sentence = findSentenceRange(
        passage.content,
        0,
        savedAnchors: passage.savedAnchors,
      );
      final start = sentence?.start ?? 0;
      final end = sentence?.end ?? passage.content.length.clamp(0, 24);
      final preview = passage.content.substring(start, end);
      effectiveAnchors.add(
        StoryAnnotationAnchor(
          id: _nextId('anc'),
          start: start,
          end: end,
          isSaved: true,
          preview: preview,
        ),
      );
    }

    final existingIds = passage.savedAnchors.map((a) => a.id).toSet();
    final newSavedAnchors = <StoryAnnotationAnchor>[
      ...passage.savedAnchors,
      for (final a in effectiveAnchors)
        if (!existingIds.contains(a.id)) a,
    ];

    final newIllusList = <IllustrationVm>[...passage.illustrations];
    final assetKey = intent == StoryGenerationIntent.comic
        ? 'lu_rain_pier'
        : 'shen_lantern_study';

    for (final anchor in effectiveAnchors) {
      final quote = anchor.preview ?? '';
      final newCandId = _nextId('med_illus');
      final newCandidate = IllustrationCandidateVm(
        id: newCandId,
        assetId: assetKey,
        quote: quote,
        positivePrompt: 'editorial narrative scene: $quote, warm amber mist',
        negativePrompt: 'lowres, cluttered watermark',
        modelName: modelId,
        styleName: '暖灯水粉手绘',
        seed: 100000 + _seq * 137,
        generationDuration: const Duration(milliseconds: 2800),
        lineageOperation: 'generate',
      );
      newIllusList.add(
        IllustrationVm(
          id: _nextId('illus'),
          passageId: passage.id,
          anchorId: anchor.id,
          quote: quote,
          candidates: <IllustrationCandidateVm>[newCandidate],
        ),
      );

      _media.insert(
        0,
        MediaItemVm(
          id: newCandId,
          assetId: assetKey,
          kind: MediaItemKind.image,
          title: quote.isEmpty ? '新生成插画' : quote,
          subtitle: '$modelId · 新生成',
          group: '雾港',
          quote: quote,
          modelName: modelId,
          styleName: '暖灯水粉手绘',
          positivePrompt: newCandidate.positivePrompt,
          seed: newCandidate.seed,
          fileSizeBytes: 2300000,
          lineageOperation: 'generate',
          references: <MediaReferenceVm>[
            MediaReferenceVm(
              targetKind: 'session_passage',
              targetId: sessionId,
              label: '剧目插画 · ${current.session.title}',
            ),
          ],
        ),
      );
    }

    final updatedPassages = current.passages
        .map(
          (p) => p.id == passage.id
              ? p.copyWith(
                  savedAnchors: newSavedAnchors,
                  illustrations: newIllusList,
                )
              : p,
        )
        .toList(growable: false);

    final updated = current.copyWith(passages: updatedPassages);
    _commitActiveBranchState(sessionId, updated);
    _recordLog(
      DevLogCategoryVm.media,
      DevLogLevelVm.info,
      '完成段落配图（${effectiveAnchors.length} 处）',
      details: 'model=$modelId, intent=${intent.name}',
      durationMs: 420,
    );
    return _requireSession(sessionId);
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
    final current = _requireSession(sessionId);
    final childId = _nextId('med_refine');
    final op = hasMask ? 'inpaint' : 'img2img';
    final assetKey = hasMask ? 'bailu_paper_lamp' : 'shen_amber_portrait';

    final updatedPassages = current.passages
        .map((p) {
          final hasTarget = p.illustrations.any((i) => i.id == illustrationId);
          if (!hasTarget) return p;
          final nextIllus = p.illustrations
              .map((illus) {
                if (illus.id != illustrationId) return illus;
                final parent = illus.candidates.firstWhere(
                  (c) => c.id == parentCandidateId,
                  orElse: () => illus.candidates.first,
                );
                final child = IllustrationCandidateVm(
                  id: childId,
                  assetId: assetKey,
                  quote: illus.quote,
                  positivePrompt: promptDraft,
                  negativePrompt: parent.negativePrompt,
                  modelName: modelName,
                  styleName: styleName,
                  seed: (parent.seed ?? 400000) + 77,
                  generationDuration: const Duration(milliseconds: 3100),
                  lineageOperation: op,
                  parentMediaId: parent.id,
                  parentLabel: parent.styleName ?? '上一版候选',
                );
                final nextCands = <IllustrationCandidateVm>[
                  ...illus.candidates,
                  child,
                ];
                return illus.copyWith(
                  candidates: nextCands,
                  activeIndex: nextCands.length - 1,
                );
              })
              .toList(growable: false);
          return p.copyWith(illustrations: nextIllus);
        })
        .toList(growable: false);

    _media.insert(
      0,
      MediaItemVm(
        id: childId,
        assetId: assetKey,
        kind: MediaItemKind.image,
        title: hasMask ? '局部重绘 · 精细版' : '以图生图 · 润色版',
        subtitle: '$modelName · $styleName',
        group: '雾港',
        positivePrompt: promptDraft,
        modelName: modelName,
        styleName: styleName,
        seed: 512000 + _seq,
        fileSizeBytes: 2560000,
        lineageOperation: op,
        parentMediaId: parentCandidateId,
        parentLabel: '单图工坊父图',
        references: <MediaReferenceVm>[
          MediaReferenceVm(
            targetKind: 'session_passage',
            targetId: sessionId,
            label: '剧目插画 · ${current.session.title}',
          ),
        ],
      ),
    );

    final updated = current.copyWith(passages: updatedPassages);
    _commitActiveBranchState(sessionId, updated);
    _recordLog(
      DevLogCategoryVm.media,
      DevLogLevelVm.info,
      hasMask ? '单图工坊完成局部重绘' : '单图工坊完成以图生图',
      details: 'op=$op, maskBytes=${maskPngBytes?.length ?? 0}',
      durationMs: 310,
    );
    return _requireSession(sessionId);
  }

  @override
  Future<StageStateVm> selectIllustrationCandidate(
    String sessionId,
    String candidateId,
  ) async {
    final current = _requireSession(sessionId);
    final updatedPassages = current.passages
        .map((p) {
          final nextIllus = p.illustrations
              .map((illus) {
                final idx = illus.candidates.indexWhere(
                  (c) => c.id == candidateId,
                );
                if (idx < 0) return illus;
                return illus.copyWith(activeIndex: idx);
              })
              .toList(growable: false);
          return p.copyWith(illustrations: nextIllus);
        })
        .toList(growable: false);
    final updated = current.copyWith(passages: updatedPassages);
    _commitActiveBranchState(sessionId, updated);
    return _requireSession(sessionId);
  }

  @override
  Future<StageStateVm> toggleIllustrationFavorite(
    String sessionId,
    String candidateId,
  ) async {
    final current = _requireSession(sessionId);
    var nextStar = false;
    final updatedPassages = current.passages
        .map((p) {
          final nextIllus = p.illustrations
              .map((illus) {
                final nextCands = illus.candidates
                    .map((c) {
                      if (c.id == candidateId) {
                        nextStar = !c.isStarred;
                        return c.copyWith(isStarred: nextStar);
                      }
                      return c;
                    })
                    .toList(growable: false);
                return illus.copyWith(candidates: nextCands);
              })
              .toList(growable: false);
          return p.copyWith(illustrations: nextIllus);
        })
        .toList(growable: false);

    for (var i = 0; i < _media.length; i++) {
      if (_media[i].id == candidateId) {
        _media[i] = _media[i].copyWith(isStarred: nextStar);
      }
    }

    final updated = current.copyWith(passages: updatedPassages);
    _commitActiveBranchState(sessionId, updated);
    return _requireSession(sessionId);
  }

  @override
  Future<List<AudioLineVm>> prepareAndSynthesizeAudio(
    String sessionId,
    String passageId, {
    bool? runDirector,
    bool force = false,
    String? ttsProfileId,
    String? voice,
  }) async {
    final current = _requireSession(sessionId);
    final passage = current.passages
        .where((p) => p.id == passageId)
        .firstOrNull;
    if (passage == null) return const <AudioLineVm>[];
    final existing = passage.audioLine;
    final matchedProfile = ttsProfileId == null
        ? null
        : _ttsProfiles.where((p) => p.id == ttsProfileId).firstOrNull;
    final resolvedVoiceName =
        matchedProfile?.name ?? voice ?? existing?.voiceName ?? '默认声线';
    return <AudioLineVm>[
      AudioLineVm(
        id: existing?.id ?? _nextId('aud'),
        passageId: passageId,
        annotationId: existing?.annotationId ?? 'ann_aud_$passageId',
        speakerName: passage.speakerName ?? '旁白',
        voiceName: resolvedVoiceName,
        duration: existing?.duration ?? const Duration(seconds: 7),
        spokenText: existing?.spokenText.isNotEmpty == true
            ? existing!.spokenText
            : passage.content,
        expressiveText: existing?.expressiveText,
        expressiveDialect: existing?.expressiveDialect,
        emotion: existing?.emotion ?? '',
        direction: existing?.direction ?? '',
      ),
    ];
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
    AudioLineVm? updatedLine;
    for (final entry in _sessions.entries.toList()) {
      final s = entry.value;
      var changed = false;
      final nextPassages = s.passages
          .map((p) {
            var line = p.audioLine;
            var segs = p.audioSegments;
            if (line != null &&
                (line.annotationId == annotationId ||
                    line.id == annotationId)) {
              line = line.copyWith(
                spokenText: spokenText ?? line.spokenText,
                expressiveText: expressiveText ?? line.expressiveText,
                speakerName: speaker ?? line.speakerName,
                emotion: emotion ?? line.emotion,
                direction: direction ?? line.direction,
              );
              updatedLine = line;
              changed = true;
            }
            if (segs.isNotEmpty) {
              segs = segs
                  .map((seg) {
                    if (seg.annotationId == annotationId ||
                        seg.id == annotationId) {
                      final nextSeg = seg.copyWith(
                        spokenText: spokenText ?? seg.spokenText,
                        expressiveText: expressiveText ?? seg.expressiveText,
                        speakerName: speaker ?? seg.speakerName,
                        emotion: emotion ?? seg.emotion,
                        direction: direction ?? seg.direction,
                      );
                      updatedLine = nextSeg;
                      changed = true;
                      return nextSeg;
                    }
                    return seg;
                  })
                  .toList(growable: false);
            }
            return p.copyWith(audioLine: line, audioSegments: segs);
          })
          .toList(growable: false);
      if (changed) {
        _sessions[entry.key] = s.copyWith(passages: nextPassages);
      }
    }
    return updatedLine;
  }

  final _assets = <String, ({String mimeType, Uint8List bytes})>{};
  @override
  Future<String> uploadAsset(Uint8List bytes, String mimeType) async {
    final id = (++_seq).toRadixString(16).padLeft(64, '0');
    _assets[id] = (mimeType: mimeType, bytes: Uint8List.fromList(bytes));
    return id;
  }

  @override
  Future<MicroImage?> readMicroImage(String assetId) async {
    final asset = _assets[assetId];
    return asset == null
        ? null
        : (mimeType: asset.mimeType, bytes: Uint8List.fromList(asset.bytes));
  }

  @override
  Future<({Uint8List bytes, String mimeType})?> readScenarioRemoteMedia(
    String sessionId,
    String relPath,
  ) async => null;

  @override
  Future<AssetInfo?> getAssetMeta(String assetId) async {
    final asset = _assets[assetId];
    if (asset == null) return null;
    return AssetInfo(
      id: assetId,
      mimeType: asset.mimeType,
      byteLength: asset.bytes.length,
    );
  }

  @override
  Future<Uint8List?> readAssetBytes(String assetId) async {
    final asset = _assets[assetId];
    return asset == null ? null : Uint8List.fromList(asset.bytes);
  }

  @override
  Future<bool> stopMedia(String taskId) async => true;

  @override
  Future<List<CharacterVm>> listCharacters() async =>
      List<CharacterVm>.unmodifiable(_characters);

  @override
  Future<CharacterVm> saveCharacter(CharacterVm character) async {
    final idx = _characters.indexWhere((c) => c.id == character.id);
    final saved = character.copyWith(updatedAtLabel: '刚刚');
    if (idx >= 0) {
      _characters[idx] = saved;
    } else {
      _characters.insert(0, saved);
    }
    return saved;
  }

  @override
  Future<void> deleteCharacters(List<String> ids) async {
    for (final item in _characters.where((e) => ids.contains(e.id))) {
      _trashItem(
        TrashKind.character,
        item.id,
        item.name,
        () => _characters.insert(0, item),
      );
    }
    _characters.removeWhere((c) => ids.contains(c.id));
  }

  @override
  Future<void> restoreCharacters(List<CharacterVm> characters) async {
    for (final e in characters) {
      _deleted.remove((TrashKind.character, e.id));
    }
    for (final c in characters.reversed) {
      if (!_characters.any((e) => e.id == c.id)) {
        _characters.insert(0, c);
      }
    }
  }

  @override
  Future<List<WorldVm>> listWorlds() async =>
      List<WorldVm>.unmodifiable(_worlds);

  @override
  Future<WorldVm> saveWorld(WorldVm world) async {
    final idx = _worlds.indexWhere((w) => w.id == world.id);
    final saved = world.copyWith(updatedAtLabel: '刚刚');
    if (idx >= 0) {
      _worlds[idx] = saved;
    } else {
      _worlds.insert(0, saved);
    }
    return saved;
  }

  @override
  Future<void> deleteWorlds(List<String> ids) async {
    final idSet = ids.toSet();
    for (final item in _worlds.where((e) => ids.contains(e.id))) {
      _trashItem(
        TrashKind.world,
        item.id,
        item.name,
        () => _worlds.insert(0, item),
      );
    }
    _worlds.removeWhere((w) => idSet.contains(w.id));
    // 安全解绑已删除世界的角色默认引用，并暂存原绑定供撤销恢复
    for (var i = 0; i < _characters.length; i++) {
      final c = _characters[i];
      if (c.defaultWorldId != null && idSet.contains(c.defaultWorldId)) {
        final prevWorldId = c.defaultWorldId!;
        _deletedWorldCharBindings.putIfAbsent(
          prevWorldId,
          () => <String, String>{},
        )[c.id] = prevWorldId;
        _characters[i] = c.copyWith(clearDefaultWorldId: true);
      }
    }
  }

  @override
  Future<void> restoreWorlds(
    List<WorldVm> worlds, {
    Map<String, String> previousCharacterWorldIds = const <String, String>{},
  }) async {
    for (final e in worlds) {
      _deleted.remove((TrashKind.world, e.id));
    }
    final restoredIds = worlds.map((w) => w.id).toSet();
    final charBindings = <String, String>{};
    for (final w in worlds.reversed) {
      if (!_worlds.any((e) => e.id == w.id)) {
        _worlds.insert(0, w);
      }
      final savedBindings = _deletedWorldCharBindings.remove(w.id);
      if (savedBindings != null) {
        charBindings.addAll(savedBindings);
      }
    }
    for (final entry in previousCharacterWorldIds.entries) {
      if (restoredIds.contains(entry.value)) {
        charBindings[entry.key] = entry.value;
      }
    }
    if (charBindings.isNotEmpty) {
      for (var i = 0; i < _characters.length; i++) {
        final c = _characters[i];
        final prevWorldId = charBindings[c.id];
        if (prevWorldId != null &&
            (c.defaultWorldId == null || c.defaultWorldId!.trim().isEmpty)) {
          _characters[i] = c.copyWith(defaultWorldId: prevWorldId);
        }
      }
    }
  }

  @override
  Future<StyleCatalogVm> getStyleCatalog() async => demoStyleCatalog;

  @override
  Future<String> exportNarrativeStyle(String id) async => jsonEncode({
    'format': 'velaria-v1',
    'type': 'narrative_style',
    'resource': _styles
        .firstWhere((s) => s.id == id)
        .copyWith(isDefault: false)
        .toSdk()
        .toJson(),
  });

  @override
  Future<StyleVm> importNarrativeStyle(String json) async => saveStyle(
    StyleVm.fromSdk(sdk.NarrativeStyle.fromJson(decodeStyleDocument(json)))
        .copyWith(id: '', isDefault: false),
  );

  @override
  Future<StyleReviewVm> reviewStyleDrift(
    String sessionId, {
    int turns = 5,
    String? profileId,
  }) async {
    _requireSession(sessionId);
    return StyleReviewVm(
      summary: '最近 $turns 轮叙事连贯，结尾略显重复。',
      keep: const ['对白自然，人物立场清晰。'],
      issues: const ['连续用问句收尾。'],
      nextGuidance: '以具体动作收尾，留出接话的空隙。',
    );
  }

  @override
  Future<StyleVm> extractStyleFromSample(
    String sampleText, {
    String? name,
    String? profileId,
  }) async {
    if (sampleText.trim().isEmpty) throw const FormatException('请先填写范文');
    return StyleVm(
      id: '',
      name: (name ?? '').trim().isEmpty ? '范文提炼' : name!.trim(),
      group: '未分组',
      summary: '用短句和现场细节推进叙事。',
      instructions: '以简洁的动作呈现情绪，保留自然停顿。',
      axes: demoStyleCatalog.axes,
      blocks: demoStyleCatalog.recipes.first.blocks.take(2).toList(),
    );
  }

  @override
  Future<List<StyleVm>> listStyles() async =>
      List<StyleVm>.unmodifiable(_styles);

  @override
  Future<StyleVm> saveStyle(StyleVm style) async {
    if (style.name.trim().isEmpty) throw const FormatException('请填写名称');
    if (style.id.isEmpty) style = style.copyWith(id: _nextId('style'));
    if (style.isDefault) {
      for (final (i, item) in _styles.indexed) {
        if (item.isDefault) _styles[i] = item.copyWith(isDefault: false);
      }
    }
    final idx = _styles.indexWhere((s) => s.id == style.id);
    if (idx >= 0) {
      _styles[idx] = style;
    } else {
      _styles.insert(0, style);
    }
    return style;
  }

  @override
  Future<void> deleteStyles(List<String> ids) async {
    for (final item in _styles.where((e) => ids.contains(e.id))) {
      _trashItem(
        TrashKind.narrativeStyle,
        item.id,
        item.name,
        () => _styles.insert(0, item),
      );
    }
    _styles.removeWhere((s) => ids.contains(s.id));
  }

  @override
  Future<void> restoreStyles(List<StyleVm> styles) async {
    for (final e in styles) {
      _deleted.remove((TrashKind.narrativeStyle, e.id));
    }
    for (final s in styles.reversed) {
      if (!_styles.any((e) => e.id == s.id)) {
        _styles.insert(0, s);
      }
    }
  }

  @override
  Future<List<SkillVm>> listSkills() async =>
      List<SkillVm>.unmodifiable(_skills);

  @override
  Future<SkillVm> saveSkill(SkillVm skill) async {
    final idx = _skills.indexWhere((s) => s.id == skill.id);
    if (idx >= 0) {
      _skills[idx] = skill;
    } else {
      _skills.insert(0, skill);
    }
    return skill;
  }

  @override
  Future<void> deleteSkills(List<String> ids) async {
    for (final item in _skills.where((e) => ids.contains(e.id))) {
      _trashItem(
        TrashKind.skill,
        item.id,
        item.name,
        () => _skills.insert(0, item),
      );
    }
    _skills.removeWhere((s) => ids.contains(s.id));
  }

  @override
  Future<void> restoreSkills(List<SkillVm> skills) async {
    for (final e in skills) {
      _deleted.remove((TrashKind.skill, e.id));
    }
    for (final s in skills.reversed) {
      if (!_skills.any((e) => e.id == s.id)) {
        _skills.insert(0, s);
      }
    }
  }

  @override
  Future<void> bulkUpdateResourceGroup({
    required String resourceKind,
    required List<String> ids,
    required String group,
  }) async {
    final idSet = ids.toSet();
    switch (resourceKind) {
      case 'scenario':
        for (final id in ids) {
          final entry = _scenarios[id];
          if (entry != null) {
            _scenarios[id] = Scenario.fromJson({
              ...entry.toJson(),
              'group': group,
            });
          }
        }
      case 'character':
        for (var i = 0; i < _characters.length; i++) {
          if (idSet.contains(_characters[i].id)) {
            _characters[i] = _characters[i].copyWith(group: group);
          }
        }
      case 'world':
        for (var i = 0; i < _worlds.length; i++) {
          if (idSet.contains(_worlds[i].id)) {
            _worlds[i] = _worlds[i].copyWith(group: group);
          }
        }
      case 'style':
        for (var i = 0; i < _styles.length; i++) {
          if (idSet.contains(_styles[i].id)) {
            _styles[i] = _styles[i].copyWith(group: group);
          }
        }
      case 'skill':
        for (var i = 0; i < _skills.length; i++) {
          if (idSet.contains(_skills[i].id)) {
            _skills[i] = _skills[i].copyWith(group: group);
          }
        }
      case 'media':
        await updateMediaGroup(ids, group);
    }
  }

  @override
  Future<List<MediaItemVm>> listMedia() async =>
      List<MediaItemVm>.unmodifiable(_media);

  @override
  Future<MediaItemVm?> toggleMediaFavorite(String mediaId) async {
    final idx = _media.indexWhere((m) => m.id == mediaId);
    if (idx < 0) return null;
    final next = _media[idx].copyWith(isStarred: !_media[idx].isStarred);
    _media[idx] = next;
    // 同步舞台中同 ID 插画候选的收藏态
    for (final entry in _sessions.entries.toList()) {
      final s = entry.value;
      final nextPassages = s.passages
          .map((p) {
            final nextIllus = p.illustrations
                .map((illus) {
                  final nextCands = illus.candidates
                      .map(
                        (c) => c.id == mediaId
                            ? c.copyWith(isStarred: next.isStarred)
                            : c,
                      )
                      .toList(growable: false);
                  return illus.copyWith(candidates: nextCands);
                })
                .toList(growable: false);
            return p.copyWith(illustrations: nextIllus);
          })
          .toList(growable: false);
      _sessions[entry.key] = s.copyWith(passages: nextPassages);
    }
    return next;
  }

  @override
  Future<MediaItemVm?> setMediaNsfw(String mediaId, bool nsfw) async {
    final idx = _media.indexWhere((m) => m.id == mediaId);
    if (idx < 0) return null;
    final next = _media[idx].copyWith(isNsfw: nsfw);
    _media[idx] = next;
    return next;
  }

  @override
  Future<void> updateMediaGroup(List<String> ids, String group) async {
    for (var i = 0; i < _media.length; i++) {
      if (ids.contains(_media[i].id)) {
        _media[i] = _media[i].copyWith(group: group);
      }
    }
  }

  @override
  Future<void> deleteMediaCards(List<String> ids) async {
    _media.removeWhere((m) => ids.contains(m.id));
  }

  @override
  Future<void> restoreMediaCards(List<MediaItemVm> items) async {
    for (final item in items.reversed) {
      if (!_media.any((m) => m.id == item.id)) {
        _media.insert(0, item);
      }
    }
  }

  @override
  Future<void> assignCharacterMedia({
    required String characterId,
    required String assetId,
    required bool asAvatar,
  }) async {
    final idx = _characters.indexWhere((c) => c.id == characterId);
    if (idx < 0) return;
    final char = _characters[idx];
    if (asAvatar) {
      _characters[idx] = char.copyWith(avatarAssetId: assetId);
    } else if (!char.referenceAssetIds.contains(assetId)) {
      _characters[idx] = char.copyWith(
        referenceAssetIds: <String>[...char.referenceAssetIds, assetId],
      );
    }

    // 同步更新媒体引用微标
    final label = asAvatar ? '角色头像 · ${char.name}' : '参考图 · ${char.name}';
    final targetKind = asAvatar ? 'character_avatar' : 'character_ref';
    for (var i = 0; i < _media.length; i++) {
      final m = _media[i];
      if (m.assetId == assetId) {
        final hasRef = m.references.any(
          (r) => r.targetKind == targetKind && r.targetId == characterId,
        );
        if (!hasRef) {
          _media[i] = m.copyWith(
            references: <MediaReferenceVm>[
              ...m.references,
              MediaReferenceVm(
                targetKind: targetKind,
                targetId: characterId,
                label: label,
              ),
            ],
          );
        }
      }
    }
  }

  @override
  Future<String> assistAuthoring({
    required String kind,
    required String instruction,
    required String currentDraft,
  }) async {
    final topic = instruction.trim().isEmpty ? '雾港旧事' : instruction.trim();
    if (kind == 'appearance') {
      return '气质沉静克制，眉目清晰，常着低饱和靛青或茶褐天然织物；围绕「$topic」带有一件具象随身旧物，灯光下轮廓柔和。';
    }
    if (kind == 'world') {
      return '$currentDraft\n\n### 扩写设定（$topic）\n每逢入夜潮信更替，旧港区便自发形成一套无需明言的默契：灯火不灭处可交易消息，钟声停摆处则由巡夜人接管。';
    }
    return '${currentDraft.trim()}\n\n### 补充切片（$topic）\n- 习惯在开口前停顿半息，先观察来人袖口与鞋底痕迹；\n- 极珍视口头约定，一旦允诺便会留到最后。';
  }

  final _scenarios = <String, Scenario>{};
  final _players = <String, PlayerProfile>{};
  List<QuickPhraseVm> _quickPhrases = const [];
  @override
  List<QuickPhraseVm> get quickPhrases => _quickPhrases;
  @override
  Future<void> saveQuickPhrases(List<QuickPhraseVm> phrases) async {
    if (phrases.length > maxQuickPhrases ||
        phrases.any((p) => p.label.trim().isEmpty || p.text.trim().isEmpty)) {
      throw ArgumentError('常用短语最多 16 条，名称与内容不能为空');
    }
    _quickPhrases = List.unmodifiable(phrases);
  }

  @override
  Future<QuickActionResultVm> runPluginQuickAction(
    String pluginId,
    String actionId, {
    String? sessionId,
  }) async {
    if (safeMode) throw StateError(safeModeHint);
    final action = (await listPlugins())
        .where((p) => p.enabled && p.pluginId == pluginId)
        .expand((p) => p.quickActions)
        .firstWhere(
          (a) => a.id == actionId && a.kind == QuickActionKind.runAction,
        );
    return QuickActionResultVm(notice: action.label, fillDraft: action.payload);
  }

  bool _safeMode = true;
  @override
  bool get safeMode => _safeMode;
  @override
  Future<void> setSafeMode(bool value) async {
    _safeMode = value;
  }

  @override
  Future<List<Scenario>> listScenarios() async => _scenarios.values.toList();
  @override
  Future<Scenario> putScenario(Scenario value) async {
    final id = value.id.isEmpty ? _nextId('sc') : value.id;
    return _scenarios[id] = Scenario.fromJson({
      ...value.toJson(),
      'id': id,
      if (value.workId.isEmpty) 'workId': id,
    });
  }

  @override
  Future<void> deleteScenarios(List<String> ids) async {
    for (final id in ids) {
      await deleteScenario(id);
    }
  }

  @override
  Future<void> deleteScenario(String id) async {
    final removed = _scenarios.remove(id);
    if (removed != null) {
      _trashItem(
        TrashKind.scenario,
        id,
        removed.title,
        () => _scenarios[id] = removed,
      );
    }
  }

  @override
  Future<List<PlayerProfile>> listPlayerProfiles() async =>
      _players.values.toList();
  @override
  Future<PlayerProfile> putPlayerProfile(PlayerProfile value) async {
    final id = value.id.isEmpty ? _nextId('pl') : value.id;
    if (value.isDefault) {
      _players.updateAll(
        (_, p) => p.isDefault
            ? PlayerProfile.fromJson({...p.toJson(), 'isDefault': false})
            : p,
      );
    }
    return _players[id] = PlayerProfile.fromJson({...value.toJson(), 'id': id});
  }

  @override
  Future<void> deletePlayerProfile(String id) async {
    final removed = _players.remove(id);
    if (removed != null) {
      _trashItem(
        TrashKind.playerProfile,
        id,
        removed.name,
        () => _players[id] = PlayerProfile.fromJson({
          ...removed.toJson(),
          if (_players.values.any((p) => p.isDefault)) 'isDefault': false,
        }),
      );
    }
  }

  @override
  Future<List<ScenarioHealthIssue>> checkScenarioHealth(
    Scenario scenario,
  ) async => const [];
  @override
  Future<AssistTextResult> assistText({
    required AssistTextMode mode,
    required String prompt,
    String? context,
    String? profileId,
  }) async => AssistTextResult(
    text: mode == AssistTextMode.diagnose ? '请检查模型设置和网络连接。' : context ?? prompt,
  );
  @override
  Future<ScenarioDraftResult> cocreateDraft(
    String idea, {
    String? profileId,
    String? stage,
    Scenario? currentScenario,
    List<String> lockedFields = const [],
  }) async => ScenarioDraftResult(
    scenario: Scenario.fromJson({
      ...?currentScenario?.toJson(),
      'summary': idea,
    }),
    changedFields: const ['summary'],
    summary: '调整简介',
  );
  @override
  Future<ScenarioPackagePreview> inspectScenarioPackage(String path) async =>
      throw UnsupportedError('演示模式不支持打包导入导出');

  @override
  Future<PackageExportResult> exportScenarioPackage({
    required String outputPath,
    String? scenarioId,
    Scenario? scenario,
  }) async => throw UnsupportedError('演示模式不支持打包导入导出');

  @override
  Future<Scenario> importScenarioPackage(
    String path, {
    ScenarioImportMode mode = ScenarioImportMode.copy,
    String? targetScenarioId,
  }) async => throw UnsupportedError('演示模式不支持打包导入导出');

  final _deleted = <(TrashKind, String), (TrashItem, void Function())>{};
  void _trashItem(
    TrashKind kind,
    String id,
    String title,
    void Function() restore,
  ) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _deleted[(kind, id)] = (
      TrashItem(
        deletedAt: now,
        expiresAt: now + 30 * 86400,
        id: id,
        kind: kind,
        title: title,
      ),
      restore,
    );
  }

  @override
  Future<List<TrashItem>> listTrash() async =>
      _deleted.values.map((e) => e.$1).toList().reversed.toList();
  @override
  Future<void> restoreTrash(TrashKind kind, String id) async {
    _deleted.remove((kind, id))?.$2();
  }

  @override
  Future<int> purgeTrash({TrashKind? kind, String? id}) async {
    final count = _deleted.length;
    _deleted.removeWhere(
      (key, _) =>
          (kind == null || key.$1 == kind) && (id == null || key.$2 == id),
    );
    return count - _deleted.length;
  }

  @override
  Future<DiagnosticsSnapshot> diagnosticsSnapshot() async =>
      DiagnosticsSnapshot(
        activeTasks: [],
        providerSummary: [],
        recentLogs: [],
        safeMode: safeMode,
        schemaVersion: 9,
      );
  @override
  Future<List<ActiveTask>> listActiveTasks() async => const [];
  @override
  Future<bool> cancelTask(String taskId) async => false;
  @override
  Future<RequestUrlResponse> requestUrl(
    String url, {
    String? method,
    Map<String, String> headers = const {},
    String? body,
    int? timeoutMs,
  }) async {
    if (_safeMode) throw StateError(safeModeHint);
    throw UnsupportedError('演示环境不访问网络');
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
    final scenario = inlineScenario ?? _scenarios[scenarioId];
    final player = playerOverrideMode == PlayerOverrideMode.scenarioPreset
        ? scenario?.defaultPlayerPreset?.name
        : playerCustomName ?? _players[playerProfileId]?.name;
    final StageStateVm base;
    if (scenario == null) {
      if (protagonistCharacterId == null) throw StateError('请选择剧本或角色');
      base = await startSession(
        characterId: protagonistCharacterId,
        playerName: player,
        openingIndex: openingIndex ?? 0,
      );
    } else {
      final actor =
          scenario.cast
              .where((a) => a.id == scenario.leadCharacterId)
              .firstOrNull ??
          scenario.cast.firstOrNull;
      final world = scenario.world;
      final html = _assets[scenario.uiBundleAssetId];
      base = _startDemo(
        CharacterVm(
          id: actor?.id ?? 'narrator',
          name: actor?.name ?? '旁白',
          subtitle: '',
          group: '',
          profileMarkdown: actor?.profile ?? '',
          openings: [
            for (final opening in scenario.openings)
              opening
                  .replaceAll('{{user}}', player ?? '我')
                  .replaceAll('{{char}}', actor?.name ?? '旁白'),
          ],
          uiBundleHtml: html == null ? null : utf8.decode(html.bytes),
          trackers: [
            for (final def in scenario.trackers.where((t) => t.showInHud))
              TrackerDefVm(
                id: def.key,
                label: def.label,
                kind: def.initialValue is num
                    ? TrackerKind.numeric
                    : TrackerKind.text,
                min: def.min?.toDouble() ?? 0,
                max: def.max?.toDouble() ?? 100,
                initialNumeric: def.initialValue is num
                    ? (def.initialValue as num).toDouble()
                    : 0,
                initialText: def.initialValue?.toString() ?? '',
                unit: def.unit,
              ),
          ],
          appearance: actor?.appearance.description ?? '',
          outfits: const {},
          voiceName: '默认声线',
          avatarAssetId: actor?.appearance.avatarAssetId,
        ),
        world == null ? null : WorldVm(world),
        openingIndex ?? 0,
        player,
      );
    }
    final id = base.session.id;
    final snapshot = sdk.Session(
      id: id,
      scenarioSnapshot: _withDefaultStyle(scenario ?? const Scenario()),
      scenarioId: scenarioId,
      enableAgentTools: enableAgentTools ?? base.enableAgentTools,
      enableDirector: enableDirector ?? scenario?.enableDirector ?? base.enableDirector,
      directorMode: directorMode ?? base.directorMode,
      directorPreview: directorPreview ?? base.directorPreview,
      directorNotes: directorNotes ?? base.directorNotes,
      autoExtractMemory: autoExtractMemory ?? base.autoExtractMemory,
      sandbox: sandbox,
      styleOverride: _styles.where((s) => s.id == styleId).firstOrNull?.toSdk(),
      styleId: styleId,
      playerProfileId: playerProfileId,
      playerName: player ?? '',
      playerOverrideMode: playerOverrideMode,
    );
    final summary = base.session.copyWith(
      title: title ?? scenario?.title,
      snapshot: snapshot,
    );
    return _sessions[id] = base.copyWith(
      session: summary,
      autoExtractMemory: snapshot.autoExtractMemory,
      enableAgentTools: snapshot.enableAgentTools,
      enableDirector: snapshot.enableDirector,
      directorMode: snapshot.directorMode,
      directorPreview: snapshot.directorPreview,
      directorNotes: List<sdk.DirectorNote>.unmodifiable(snapshot.directorNotes),
      avoidanceAnchors: List<sdk.AvoidanceAnchor>.unmodifiable(
        snapshot.avoidanceAnchors,
      ),
      microFrontendState: {
        ...base.microFrontendState,
        'sessionId': id,
        'workId': snapshot.scenarioSnapshot.workId,
        'headCommitId': base.resolvedHeadCommitId,
        'kvRevision': 0,
        'claims': const <Map<String, Object?>>[],
        if (scenario != null) ...{
          'assets': scenario.namedUiAssets,
          'dataAssets': scenario.namedDataAssets,
        },
      },
    );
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
    final base = _requireSession(sessionId);
    final old = base.session.snapshot ?? sdk.Session(id: sessionId);
    final selected = styleId?.trim();
    final snapshot = sdk.Session.fromJson({
      ...old.toJson(),
      if (epistemicMode != null) 'epistemicMode': epistemicMode.toJson(),
      'enableAgentTools': enableAgentTools ?? base.enableAgentTools,
      'enableDirector': enableDirector ?? base.enableDirector,
      'directorMode': (directorMode ?? base.directorMode).toJson(),
      'directorPreview': directorPreview ?? base.directorPreview,
      'directorNotes': (directorNotes ?? base.directorNotes)
          .map((n) => n.toJson())
          .toList(growable: false),
      'autoExtractMemory': autoExtractMemory ?? base.autoExtractMemory,
      if (selected != null) 'styleId': selected.isEmpty ? null : selected,
      if (styleOverride != null)
        'styleOverride': styleOverride
            .copyWith(isDefault: false)
            .toSdk()
            .toJson()
      else if (selected != null)
        'styleOverride': selected.isEmpty
            ? null
            : _styles.firstWhere((s) => s.id == selected).toSdk().toJson(),
      'playerProfileId': ?playerProfileId,
      if (playerOverrideMode != null)
        'playerOverrideMode': playerOverrideMode.value,
    });
    return _sessions[sessionId] = base.copyWith(
      session: base.session.copyWith(snapshot: snapshot, title: title),
      epistemicStrict: epistemicMode != null
          ? epistemicMode == sdk.EpistemicMode.strict
          : base.epistemicStrict,
      autoExtractMemory: snapshot.autoExtractMemory,
      enableAgentTools: snapshot.enableAgentTools,
      enableDirector: snapshot.enableDirector,
      directorMode: snapshot.directorMode,
      directorPreview: snapshot.directorPreview,
      directorNotes: List<sdk.DirectorNote>.unmodifiable(snapshot.directorNotes),
      avoidanceAnchors: List<sdk.AvoidanceAnchor>.unmodifiable(
        snapshot.avoidanceAnchors,
      ),
    );
  }

  @override
  Future<List<ProviderVm>> listProviders() async =>
      List<ProviderVm>.unmodifiable(_providers);

  static void _validateLlmSampling(ProviderVm p) {
    final bodyErr = validateExtraBodyJsonObject(p.extraBodyJson);
    if (bodyErr != null) {
      throw FormatException(bodyErr);
    }
    for (final entry in p.extraHeaders.entries) {
      if (!isValidCustomHeaderName(entry.key) ||
          !isValidCustomHeaderValue(entry.value)) {
        throw const FormatException('额外请求头名称或值无效。');
      }
    }
    final contextWindow = p.contextWindow ?? defaultLlmContextWindow;
    final limit = p.maxOutputTokens ?? (contextWindow ~/ 2).clamp(1, 16384);
    if (limit <= 0 || limit >= contextWindow) {
      throw FormatException('最大输出量必须大于 0 且小于上下文窗口（$contextWindow）。');
    }
    final anthropicNonThinking =
        p.llmBackend == LlmBackendKindVm.anthropic &&
        (p.thinkingBudget == null || p.thinkingBudget! <= 0);
    final maxTemp = anthropicNonThinking ? 1.0 : 2.0;
    if (p.temperature != null &&
        (p.temperature! < 0.0 || p.temperature! > maxTemp)) {
      throw FormatException(
        anthropicNonThinking
            ? 'Anthropic 非思考模式温度必须在 0 到 1 之间。'
            : '温度必须在 0 到 2 之间。',
      );
    }
    if (p.topP != null && (p.topP! <= 0.0 || p.topP! > 1.0)) {
      throw const FormatException('Top-P 必须大于 0 且不超过 1。');
    }
    if (p.topK != null && p.topK! <= 0) {
      throw const FormatException('Top-K 必须大于 0。');
    }
    if ((p.frequencyPenalty != null &&
            (p.frequencyPenalty! < -2.0 || p.frequencyPenalty! > 2.0)) ||
        (p.presencePenalty != null &&
            (p.presencePenalty! < -2.0 || p.presencePenalty! > 2.0))) {
      throw const FormatException('频率惩罚与存在惩罚必须在 -2 到 2 之间。');
    }
    if (p.llmBackend == LlmBackendKindVm.anthropic &&
        p.thinkingBudget != null &&
        p.thinkingBudget! > 0 &&
        (p.thinkingBudget! < 1024 || p.thinkingBudget! >= limit)) {
      throw const FormatException('Anthropic 思考预算必须为 0，或至少为 1024 且小于最大输出量。');
    }
  }

  @override
  Future<ProviderVm> saveProvider(
    ProviderVm provider, {
    String? apiKeyPlaintext,
  }) async {
    if (provider.kind == ProviderKind.llm) {
      provider = provider.copyWith(
        contextWindow: provider.contextWindow ?? defaultLlmContextWindow,
      );
      _validateLlmSampling(provider);
    }
    final existingIdx = _providers.indexWhere((p) => p.id == provider.id);
    final existing = existingIdx >= 0 ? _providers[existingIdx] : null;
    final backendChanged =
        existing != null &&
        (provider.kind == ProviderKind.llm
            ? existing.llmBackend != provider.llmBackend
            : existing.presetKey != provider.presetKey);
    final originChanged =
        existing != null &&
        hasEndpointOriginChanged(existing.endpoint, provider.endpoint);
    final hasNewSecret = apiKeyPlaintext != null && apiKeyPlaintext.isNotEmpty;
    final preserveOldSecret =
        existing != null &&
        !backendChanged &&
        !originChanged &&
        provider.hasApiKey;
    final nextProvider = hasNewSecret
        ? provider.copyWith(hasApiKey: true, apiKeyMask: '已存系统凭据库')
        : (preserveOldSecret
              ? provider
              : provider.copyWith(hasApiKey: false, apiKeyMask: ''));
    // 若为 LLM 且设为默认正文 AI，单选互斥清除其余 LLM 的 isDefault。
    if (nextProvider.kind == ProviderKind.llm && nextProvider.isDefault) {
      for (var i = 0; i < _providers.length; i++) {
        final other = _providers[i];
        if (other.kind == ProviderKind.llm &&
            other.id != nextProvider.id &&
            other.isDefault) {
          _providers[i] = other.copyWith(isDefault: false);
        }
      }
    }
    if (existingIdx >= 0) {
      _providers[existingIdx] = nextProvider;
    } else {
      _providers.add(nextProvider);
    }
    // 切换默认正文 AI 时，同步更新所有未设单局覆盖的缓存会话，避免后续发言回退旧模型。
    if (nextProvider.kind == ProviderKind.llm &&
        nextProvider.isDefault &&
        nextProvider.id.isNotEmpty) {
      for (final entry in _sessions.entries.toList()) {
        if (!_sessionModelOverrides.containsKey(entry.key) &&
            entry.value.activeModelId != nextProvider.id) {
          _sessions[entry.key] = entry.value.copyWith(
            activeModelId: nextProvider.id,
            hasModelOverride: false,
          );
        }
      }
    }
    return nextProvider;
  }

  @override
  Future<void> deleteProvider(String providerId) async {
    _providers.removeWhere((p) => p.id == providerId);
    _modelBindings.removeWhere((_, boundId) => boundId == providerId);
    _sessionModelOverrides.removeWhere((_, modelId) => modelId == providerId);
    for (final entry in _sessions.entries.toList()) {
      if (entry.value.activeModelId == providerId) {
        final fallback = _resolveEffectiveModelId('');
        _sessions[entry.key] = entry.value.copyWith(
          activeModelId: fallback,
          hasModelOverride: false,
        );
      }
    }
  }

  @override
  Future<ProviderVm> duplicateModelProfile(
    String profileId, {
    String? name,
  }) async {
    final source = _providers
        .where((p) => p.id == profileId && p.kind == ProviderKind.llm)
        .firstOrNull;
    if (source == null) {
      throw StateError('未找到要复制的模型方案');
    }
    final resolvedName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : '${source.name}（副本）';
    final copy = source.copyWith(
      id: _nextId('llm'),
      name: resolvedName,
      isDefault: false,
      extraHeaders: Map<String, String>.unmodifiable(source.extraHeaders),
    );
    _providers.add(copy);
    return copy;
  }

  @override
  Future<List<ProviderModelOptionVm>> listProviderModels({
    required LlmBackendKindVm backend,
    required String baseUrl,
    String? profileId,
    String? apiKey,
    Map<String, String> extraHeaders = const <String, String>{},
  }) async {
    if (onListProviderModels != null) {
      return onListProviderModels!(
        backend: backend,
        baseUrl: baseUrl,
        profileId: profileId,
        apiKey: apiKey,
        extraHeaders: extraHeaders,
      );
    }
    final trimmedUrl = baseUrl.trim();
    if (trimmedUrl.isEmpty) {
      throw const FormatException('请先填写接口地址');
    }
    if (profileId != null && profileId.isNotEmpty) {
      final saved = _providers
          .where((p) => p.id == profileId && p.kind == ProviderKind.llm)
          .firstOrNull;
      if (saved != null && hasEndpointOriginChanged(saved.endpoint, trimmedUrl)) {
        final hasFreshKey = apiKey != null && apiKey.trim().isNotEmpty;
        final hasFreshAuthHeader = extraHeaders.entries.any(
          (e) =>
              isAuthHeader(e.key) &&
              e.value.trim().isNotEmpty &&
              e.value != savedAuthHeader,
        );
        final savedHadAuth =
            saved.hasApiKey ||
            saved.extraHeaders.keys.any(isAuthHeader);
        if (savedHadAuth && !hasFreshKey && !hasFreshAuthHeader) {
          throw const FormatException('服务地址已变更，请重新填写密钥后再拉取模型。');
        }
      }
    }
    return switch (backend) {
      LlmBackendKindVm.openAiCompat => const <ProviderModelOptionVm>[
        ProviderModelOptionVm(id: 'gpt-4.1', label: 'GPT-4.1'),
        ProviderModelOptionVm(id: 'gpt-4.1-mini', label: 'GPT-4.1 Mini'),
        ProviderModelOptionVm(id: 'deepseek-chat', label: 'DeepSeek Chat'),
      ],
      LlmBackendKindVm.gemini => const <ProviderModelOptionVm>[
        ProviderModelOptionVm(id: 'gemini-2.5-pro', label: 'Gemini 2.5 Pro'),
        ProviderModelOptionVm(
          id: 'gemini-2.5-flash',
          label: 'Gemini 2.5 Flash',
        ),
      ],
      LlmBackendKindVm.anthropic => const <ProviderModelOptionVm>[
        ProviderModelOptionVm(
          id: 'claude-sonnet-4-5',
          label: 'Claude Sonnet 4.5',
        ),
        ProviderModelOptionVm(id: 'claude-opus-4-1', label: 'Claude Opus 4.1'),
      ],
      LlmBackendKindVm.ollama => const <ProviderModelOptionVm>[
        ProviderModelOptionVm(id: 'qwen2.5:14b', label: 'Qwen 2.5 14B'),
        ProviderModelOptionVm(id: 'llama3.3:70b', label: 'Llama 3.3 70B'),
      ],
    };
  }

  @override
  Future<AppUpdateInfoVm> checkAppUpdate() async {
    if (onCheckAppUpdate != null) {
      return onCheckAppUpdate!();
    }
    return const AppUpdateInfoVm(
      status: AppUpdateStatusVm.upToDate,
      hasUpdate: false,
      currentVersion: kVelariaAppVersion,
      latestVersion: kVelariaAppVersion,
      notes: '',
      releaseUrl: 'https://github.com/ZZZdragondYNGPHX/Velaria/releases',
      assets: <AppUpdateAssetVm>[],
    );
  }

  @override
  Future<List<ImageConnectionVm>> listImageConnections() async =>
      List<ImageConnectionVm>.unmodifiable(_imageConnections);

  @override
  Future<ImageConnectionVm> saveImageConnection(
    ImageConnectionVm connection, {
    String? secretPlaintext,
  }) async {
    final id = connection.id.isEmpty ? _nextId('conn') : connection.id;
    final idx = _imageConnections.indexWhere((c) => c.id == id);
    final existing = idx >= 0 ? _imageConnections[idx] : null;
    final backendChanged =
        existing != null && existing.backendType != connection.backendType;
    final originChanged =
        existing != null &&
        hasEndpointOriginChanged(existing.endpoint, connection.endpoint);
    final hasNewSecret = secretPlaintext != null && secretPlaintext.isNotEmpty;
    final preserveOldSecret =
        !backendChanged && !originChanged && connection.hasSecret;
    final hasSecret = hasNewSecret || preserveOldSecret;
    final resolved = ImageConnectionVm(
      id: id,
      name: connection.name,
      backendType: connection.backendType,
      endpoint: connection.endpoint,
      autoAppendPath: connection.autoAppendPath,
      authHeaderName: connection.authHeaderName,
      hasSecret: hasSecret,
      secretMask: hasSecret ? '已存系统凭据库' : '',
      timeoutMs: connection.timeoutMs,
    );
    if (idx >= 0) {
      _imageConnections[idx] = resolved;
    } else {
      _imageConnections.add(resolved);
    }
    return resolved;
  }

  @override
  Future<void> deleteImageConnection(String id) async {
    _imageConnections.removeWhere((c) => c.id == id);
  }

  @override
  Future<List<ImagePromptPresetVm>> listImagePromptPresets() async =>
      List<ImagePromptPresetVm>.unmodifiable(_imagePromptPresets);

  @override
  Future<ImagePromptPresetVm> saveImagePromptPreset(
    ImagePromptPresetVm preset,
  ) async {
    final id = preset.id.isEmpty ? _nextId('iprompt') : preset.id;
    final resolved = ImagePromptPresetVm(
      id: id,
      name: preset.name,
      backendType: preset.backendType,
      note: preset.note,
      builtin: preset.builtin,
      multiPanel: preset.multiPanel,
      systemRules: preset.systemRules,
      extraRules: preset.extraRules,
      contextTemplate: preset.contextTemplate,
    );
    final idx = _imagePromptPresets.indexWhere((p) => p.id == id);
    if (idx >= 0) {
      _imagePromptPresets[idx] = resolved;
    } else {
      _imagePromptPresets.add(resolved);
    }
    return resolved;
  }

  @override
  Future<void> deleteImagePromptPreset(String id) async {
    _imagePromptPresets.removeWhere((p) => p.id == id);
  }

  @override
  Future<List<ImageStylePresetVm>> listImageStyles() async =>
      List<ImageStylePresetVm>.unmodifiable(_imageStyles);

  @override
  Future<ImageStylePresetVm> saveImageStyle(ImageStylePresetVm preset) async {
    final id = preset.id.isEmpty ? _nextId('istyle') : preset.id;
    final resolved = ImageStylePresetVm(
      id: id,
      name: preset.name,
      backendType: preset.backendType,
      builtin: preset.builtin,
      positivePrefix: preset.positivePrefix,
      positiveSuffix: preset.positiveSuffix,
      negativePrompt: preset.negativePrompt,
      isDefault: preset.isDefault,
    );
    final idx = _imageStyles.indexWhere((p) => p.id == id);
    if (idx >= 0) {
      _imageStyles[idx] = resolved;
    } else {
      _imageStyles.add(resolved);
    }
    return resolved;
  }

  @override
  Future<void> deleteImageStyle(String id) async {
    _imageStyles.removeWhere((s) => s.id == id);
  }

  @override
  Future<ImageStylePresetVm> importStylePresetJson(String json) async {
    final decoded = jsonDecode(json);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('请选择单份带名称和后端类型的画风 JSON。');
    }
    final rawBackend = (decoded['backendType'] as String?)?.trim();
    if (rawBackend == null || rawBackend.isEmpty) {
      throw const FormatException('请选择单份带名称和后端类型的画风 JSON。');
    }
    final backend = switch (rawBackend) {
      'comfy_ui' || 'comfyui' => ImageBackendKind.comfyUi,
      'open_ai' || 'openai' => ImageBackendKind.openAi,
      _ => ImageBackendKind.nai,
    };
    final name = (decoded['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) {
      throw const FormatException('画风名称不能为空。');
    }
    final created = ImageStylePresetVm(
      id: _nextId('istyle'),
      name: name,
      backendType: backend,
      builtin: false,
      positivePrefix: (decoded['positivePrefix'] as String?) ?? '',
      positiveSuffix: (decoded['positiveSuffix'] as String?) ?? '',
      negativePrompt: (decoded['negativePrompt'] as String?) ?? '',
      isDefault: false,
    );
    _imageStyles.add(created);
    return created;
  }

  @override
  Future<List<ImageProfileVm>> listImageProfiles() async =>
      List<ImageProfileVm>.unmodifiable(_imageProfiles);

  @override
  Future<ImageProfileVm> saveImageProfile(
    ImageProfileVm profile, {
    String? secretPlaintext,
  }) async {
    final id = profile.id.isEmpty ? _nextId('iprof') : profile.id;
    final resolved = ImageProfileVm(
      id: id,
      name: profile.name,
      backendType: profile.backendType,
      connectionId: profile.connectionId,
      baseUrl: profile.baseUrl,
      promptMode: profile.promptMode,
      llmPresetId: profile.llmPresetId,
      defaultStylePresetId: profile.defaultStylePresetId,
      defaultSize: profile.defaultSize,
      width: profile.width,
      height: profile.height,
      coverAssetId: profile.coverAssetId,
      resolvedCover: profile.resolvedCover,
      naiParams: profile.naiParams,
      comfyParams: profile.comfyParams,
      openaiParams: profile.openaiParams,
      isDefault: profile.isDefault,
    );
    if (resolved.isDefault) {
      for (var i = 0; i < _imageProfiles.length; i++) {
        if (_imageProfiles[i].id != id && _imageProfiles[i].isDefault) {
          _imageProfiles[i] = _imageProfiles[i].copyWith(isDefault: false);
        }
      }
    }
    final idx = _imageProfiles.indexWhere((p) => p.id == id);
    if (idx >= 0) {
      _imageProfiles[idx] = resolved;
    } else {
      _imageProfiles.add(resolved);
    }
    return resolved;
  }

  @override
  Future<void> deleteImageProfile(String id) async {
    _imageProfiles.removeWhere((p) => p.id == id);
  }

  @override
  Future<ImageProfileVm> bindAssetToProfileCover({
    required String assetId,
    required String profileId,
  }) async {
    final idx = _imageProfiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) {
      throw StateError('未找到生图模型方案：$profileId');
    }
    final updated = _imageProfiles[idx].copyWith(coverAssetId: assetId);
    _imageProfiles[idx] = updated;
    return updated;
  }

  @override
  Future<List<TtsProfileVm>> listTtsProfiles() async =>
      List<TtsProfileVm>.unmodifiable(_ttsProfiles);

  @override
  Future<TtsProfileVm> saveTtsProfile(
    TtsProfileVm profile, {
    String? secretPlaintext,
  }) async {
    final id = profile.id.isEmpty ? _nextId('tts') : profile.id;
    final idx = _ttsProfiles.indexWhere((p) => p.id == id);
    final existing = idx >= 0 ? _ttsProfiles[idx] : null;
    final providerChanged =
        existing != null && existing.providerKind != profile.providerKind;
    final originChanged =
        existing != null &&
        hasEndpointOriginChanged(existing.baseUrl, profile.baseUrl);
    final hasNewSecret = secretPlaintext != null && secretPlaintext.isNotEmpty;
    final preserveOldSecret =
        !providerChanged && !originChanged && profile.hasSecret;
    final hasSecret = hasNewSecret || preserveOldSecret;
    final resolved = TtsProfileVm(
      id: id,
      name: profile.name,
      providerKind: profile.providerKind,
      baseUrl: profile.baseUrl,
      model: profile.model,
      voiceId: profile.voiceId,
      narratorVoiceId: profile.narratorVoiceId,
      format: profile.format,
      speed: profile.speed,
      volume: profile.volume,
      instructions: profile.instructions,
      hasSecret: hasSecret,
      secretMask: hasSecret ? '已存系统凭据库' : '',
      isDefault: profile.isDefault,
      openaiParams: profile.openaiParams,
      fishAudioParams: profile.fishAudioParams,
      mimoParams: profile.mimoParams,
      minimaxParams: profile.minimaxParams,
      gptsovitsParams: profile.gptsovitsParams,
    );
    if (resolved.isDefault) {
      for (var i = 0; i < _ttsProfiles.length; i++) {
        if (_ttsProfiles[i].id != id && _ttsProfiles[i].isDefault) {
          _ttsProfiles[i] = _ttsProfiles[i].copyWith(isDefault: false);
        }
      }
    }
    if (idx >= 0) {
      _ttsProfiles[idx] = resolved;
    } else {
      _ttsProfiles.add(resolved);
    }
    return resolved;
  }

  @override
  Future<void> deleteTtsProfile(String id) async {
    _ttsProfiles.removeWhere((p) => p.id == id);
  }

  @override
  Future<MediaSettingsVm> loadMediaSettings() async => _mediaSettings;

  @override
  Future<MediaSettingsVm> saveMediaSettings(MediaSettingsVm settings) async {
    _mediaSettings = settings;
    return _mediaSettings;
  }

  @override
  Future<NarrativePolicyVm> loadNarrativePolicy() async => _policy.copyWith(
    modelBindings: Map<String, String>.unmodifiable(_modelBindings),
  );

  @override
  Future<NarrativePolicyVm> saveNarrativePolicy(
    NarrativePolicyVm policy,
  ) async {
    _policy = policy.copyWith(
      modelBindings: Map<String, String>.unmodifiable(_modelBindings),
    );
    return _policy;
  }

  @override
  Future<Map<String, String>> setModelBinding(
    String slotKey,
    String? profileId,
  ) async {
    final cleaned = profileId?.trim() ?? '';
    if (cleaned.isEmpty) {
      _modelBindings.remove(slotKey);
    } else {
      _modelBindings[slotKey] = cleaned;
    }
    final snapshot = Map<String, String>.unmodifiable(_modelBindings);
    _policy = _policy.copyWith(modelBindings: snapshot);
    return snapshot;
  }

  @override
  Future<ReadingAppearanceVm> loadAppearance() async => _appearance;

  @override
  Future<ReadingAppearanceVm> saveAppearance(
    ReadingAppearanceVm appearance,
  ) async {
    _appearance = appearance;
    return _appearance;
  }

  RemoteMediaCacheStats _remoteMediaCache = const RemoteMediaCacheStats(
    fileCount: 0,
    totalBytes: 0,
  );

  @override
  Future<StorageStatsVm> loadStorageStats() async => _storage;

  @override
  Future<RemoteMediaCacheStats> loadRemoteMediaCacheStats() async =>
      _remoteMediaCache;

  @override
  Future<RemoteMediaCacheStats> clearRemoteMediaCache() async {
    final cleared = _remoteMediaCache;
    _remoteMediaCache = const RemoteMediaCacheStats(
      fileCount: 0,
      totalBytes: 0,
    );
    return cleared;
  }

  @override
  Future<StorageStatsVm> runSafeGc() async {
    final freed = _storage.reclaimableCacheBytes;
    _storage = StorageStatsVm(
      storyKnowledgeBytes: _storage.storyKnowledgeBytes,
      imageBytes: _storage.imageBytes,
      audioBytes: _storage.audioBytes,
      reclaimableCacheBytes: 0,
      mediaCount: _media.length,
      unreferencedAssetCount: 0,
    );
    _recordLog(
      DevLogCategoryVm.backup,
      DevLogLevelVm.info,
      '安全 GC 完成，释放 ${StorageStatsVm.formatBytes(freed)}',
      details: 'gc reclaimedBytes=$freed',
      durationMs: 24,
    );
    return _storage;
  }

  @override
  Future<String> createLocalBackup({
    required bool encrypted,
    String? passphrase,
    String? outputPath,
  }) async {
    if (encrypted && (passphrase == null || passphrase.isEmpty)) {
      throw StateError('加密备份必须提供口令');
    }
    final filename =
        outputPath ??
        (encrypted
            ? 'velaria-full-encrypted-${DateTime.now().millisecondsSinceEpoch}.vela.enc'
            : 'velaria-stories-${DateTime.now().millisecondsSinceEpoch}.vela');
    _recordLog(
      DevLogCategoryVm.backup,
      DevLogLevelVm.info,
      encrypted ? '导出端到端加密全量备份' : '导出本地普通备份',
      details: 'path=$filename, encrypted=$encrypted',
      durationMs: 65,
    );
    return filename;
  }

  @override
  Future<void> restoreLocalBackup(String path, {String? passphrase}) async {
    _recordLog(
      DevLogCategoryVm.backup,
      DevLogLevelVm.info,
      '已从本地备份恢复数据',
      details: 'path=$path',
      durationMs: 80,
    );
  }

  @override
  Future<WebDavConfigVm> loadWebDavConfig({
    bool includeSnapshots = true,
  }) async => _webDav;

  @override
  Future<WebDavConfigVm> saveWebDavConfig(
    WebDavConfigVm config, {
    String? passwordPlaintext,
  }) async {
    _webDav = config.copyWith(
      hasPassword:
          config.hasPassword ||
          (passwordPlaintext != null && passwordPlaintext.isNotEmpty),
    );
    return _webDav;
  }

  @override
  Future<bool> testWebDav() async => _webDav.serverUrl.trim().isNotEmpty;

  @override
  Future<WebDavConfigVm> uploadWebDavSnapshot({
    required bool encrypted,
    String? passphrase,
  }) async {
    final snap = WebDavSnapshotVm(
      id: _nextId('snap'),
      filename: encrypted
          ? 'velaria-cloud-now.vela.enc'
          : 'velaria-cloud-now.vela',
      sizeBytes: _storage.totalBytes,
      createdAtLabel: '刚刚',
      encrypted: encrypted,
    );
    _webDav = _webDav.copyWith(
      lastBackupLabel: '刚刚',
      snapshots: <WebDavSnapshotVm>[snap, ..._webDav.snapshots],
    );
    _recordLog(
      DevLogCategoryVm.backup,
      DevLogLevelVm.info,
      '上传 WebDAV 快照：${snap.filename}',
      durationMs: 140,
    );
    return _webDav;
  }

  @override
  Future<String> restoreWebDavSnapshot(
    String snapshotId, {
    String? passphrase,
  }) async {
    final snap = _webDav.snapshots
        .where((s) => s.id == snapshotId || s.filename == snapshotId)
        .firstOrNull;
    if (snap == null) {
      throw StateError('未找到云端快照：$snapshotId');
    }
    return '已校验并准备从云端快照「${snap.filename}」恢复';
  }

  @override
  Future<WebDavConfigVm> deleteWebDavSnapshot(String snapshotId) async {
    _webDav = _webDav.copyWith(
      snapshots: _webDav.snapshots
          .where((s) => s.id != snapshotId && s.filename != snapshotId)
          .toList(growable: false),
    );
    return _webDav;
  }

  @override
  Future<List<DevLogEntryVm>> listDevLogs({
    DevLogCategoryVm? category,
    DevLogLevelVm? level,
    String? traceId,
    String? search,
    int? limit,
  }) async {
    final q = search?.trim().toLowerCase() ?? '';
    final tid = traceId?.trim() ?? '';
    final filtered = _devLogs.where((entry) {
      if (category != null && entry.category != category) return false;
      if (level != null && entry.level != level) return false;
      if (tid.isNotEmpty && entry.traceId != tid) return false;
      if (q.isNotEmpty) {
        final hay = '${entry.summary} ${entry.details ?? ''} ${entry.traceId}'
            .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    });
    final list = filtered.toList(growable: false);
    if (limit != null && limit > 0 && list.length > limit) {
      return list.sublist(0, limit);
    }
    return list;
  }

  @override
  Future<void> clearDevLogs() async {
    _devLogs.clear();
  }

  @override
  Future<List<PluginGroup>> listPlugins() async =>
      List<PluginGroup>.unmodifiable(_plugins);
  @override
  Future<PluginPackagePreview> inspectPluginPackage(String path) async =>
      throw UnsupportedError('请使用原生客户端');
  @override
  Future<PackageExportResult> exportPluginPackage(
    String pluginId, {
    required String outputPath,
  }) async => throw UnsupportedError('请使用原生客户端');
  @override
  Future<PluginGroup> importPluginPackage(String path) async =>
      throw UnsupportedError('请使用原生客户端');
  @override
  Future<void> togglePlugin(String pluginId, bool enabled) async {
    final idx = _plugins.indexWhere((p) => p.pluginId == pluginId);
    if (idx < 0) throw UnsupportedError('请使用原生客户端');
    final p = _plugins[idx];
    _plugins[idx] = PluginGroup(
      assetCount: p.assetCount,
      author: p.author,
      description: p.description,
      devDir: p.devDir,
      enabled: enabled,
      extensionId: p.extensionId,
      hasUi: p.hasUi,
      hookCount: p.hookCount,
      hookEvents: p.hookEvents,
      hookIds: p.hookIds,
      modelSlots: p.modelSlots,
      name: p.name,
      pluginId: p.pluginId,
      quickActions: p.quickActions,
      slot: p.slot,
      updateUrl: p.updateUrl,
      version: p.version,
    );
  }
  @override
  Future<void> uninstallPlugin(String pluginId, {bool clearKv = false}) async {
    _plugins.removeWhere((p) => p.pluginId == pluginId);
    final prefix = 'plugin:$pluginId:';
    _modelBindings.removeWhere((key, _) => key.startsWith(prefix));
    _policy = _policy.copyWith(
      modelBindings: Map<String, String>.unmodifiable(_modelBindings),
    );
  }
  @override
  Future<PluginUpdatePreview> checkPluginUpdate(String pluginId) async =>
      throw UnsupportedError('请使用原生客户端');
  @override
  Future<PluginGroup> applyPluginUpdate(
    String pluginId,
    String stagedToken,
  ) async => throw UnsupportedError('请使用原生客户端');
  @override
  Future<void> cancelPluginUpdate(
    String pluginId,
    String stagedToken,
  ) async {}
  @override
  Future<PluginGroup> reloadPluginFromDir(
    String? pluginId,
    String dir, {
    bool replaceExisting = false,
  }) async => throw UnsupportedError('请使用原生客户端');

  @override
  Future<List<ExtensionPackVm>> listExtensions() async =>
      List<ExtensionPackVm>.unmodifiable(_extensions);

  @override
  Future<ExtensionPackVm> saveExtension(ExtensionPackVm extension) async {
    final name = extension.name.trim();
    if (name.isEmpty) {
      throw const FormatException('请填写名称。');
    }
    if (extension.entryHtml.trim().isEmpty ||
        utf8.encode(extension.entryHtml).length > 4 * 1024 * 1024) {
      throw const FormatException('扩展入口 HTML 不能为空且不能超过 4 MiB。');
    }
    final id = extension.id.trim().isEmpty ? _nextId('ext') : extension.id;
    final idx = _extensions.indexWhere((e) => e.id == id);
    final existing = idx >= 0 ? _extensions[idx] : null;
    final preservedSlots = extension.modelSlots.isNotEmpty
        ? extension.modelSlots
        : (existing?.modelSlots ?? const <PluginModelSlot>[]);
    final saved = extension.copyWith(
      id: id,
      name: name,
      modelSlots: preservedSlots,
    );
    if (idx >= 0) {
      _extensions[idx] = saved;
    } else {
      _extensions.add(saved);
    }
    final pluginIdx = _plugins.indexWhere(
      (p) =>
          p.extensionId == id ||
          (saved.pluginId.isNotEmpty && p.pluginId == saved.pluginId),
    );
    if (pluginIdx >= 0) {
      final p = _plugins[pluginIdx];
      _plugins[pluginIdx] = PluginGroup(
        assetCount: p.assetCount,
        author: saved.author.isNotEmpty ? saved.author : p.author,
        description: saved.description.isNotEmpty
            ? saved.description
            : p.description,
        devDir: p.devDir,
        enabled: saved.enabled,
        extensionId: p.extensionId,
        hasUi: p.hasUi,
        hookCount: p.hookCount,
        hookEvents: p.hookEvents,
        hookIds: p.hookIds,
        modelSlots: preservedSlots.isNotEmpty ? preservedSlots : p.modelSlots,
        name: saved.name,
        pluginId: p.pluginId,
        quickActions: p.quickActions,
        slot: p.slot,
        updateUrl: p.updateUrl,
        version: saved.version,
      );
    }
    return saved;
  }

  @override
  Future<void> deleteExtension(String id) async {
    _extensions.removeWhere((e) => e.id == id);
  }

  @override
  Future<Object?> dispatchRawRequest(Map<String, Object?> request) async {
    checkExtensionRequest(safeMode, request);
    final reqType = request['type'];
    if (reqType == 'query') {
      final query = request['query'];
      if (query is! Map) {
        throw const FormatException('查询请求缺少有效的 query 对象。');
      }
      final qType = query['type'];
      switch (qType) {
        case 'get_style_catalog':
          return sdk.StyleCatalog(
            axes: demoStyleCatalog.axes.map((a) => a.toSdk()).toList(),
            components: demoStyleCatalog.components,
            recipes: demoStyleCatalog.recipes.map((s) => s.toSdk()).toList(),
          ).toJson();
        case 'list_sessions':
          return _sessions.values
              .map(
                (s) => <String, Object?>{
                  'id': s.session.id,
                  'title': s.session.title,
                  'characterId': s.session.characterId,
                  'characterName': s.session.characterName,
                  'worldName': s.session.worldName,
                  'floorCount': s.session.floorCount,
                  'activeBranchName': s.session.activeBranchName,
                  'clockLabel': s.session.clockLabel,
                },
              )
              .toList(growable: false);
        case 'list_characters':
          return _characters
              .map(
                (c) => <String, Object?>{
                  'id': c.id,
                  'name': c.name,
                  'subtitle': c.subtitle,
                  'group': c.group,
                },
              )
              .toList(growable: false);
        case 'list_worlds':
          return _worlds
              .map(
                (w) => <String, Object?>{
                  'id': w.id,
                  'name': w.name,
                  'subtitle': w.subtitle,
                  'group': w.group,
                },
              )
              .toList(growable: false);
        case 'list_extensions':
          return _extensions
              .map(
                (e) => <String, Object?>{
                  'id': e.id,
                  'name': e.name,
                  'version': e.version,
                  'slot': e.slot.wireValue,
                  'enabled': e.enabled,
                },
              )
              .toList(growable: false);
        case 'list_lifecycle_hooks':
          return _lifecycleHooks
              .map(
                (h) => <String, Object?>{
                  'id': h.id,
                  'name': h.name,
                  'event': h.event.wireValue,
                  'transport': h.transport.wireValue,
                  'enabled': h.enabled,
                  'timeoutMs': h.timeoutMs,
                },
              )
              .toList(growable: false);
        case 'stage_state':
          final sid = query['sessionId'] as String? ?? '';
          final stage = _sessions[sid];
          if (stage == null) {
            throw FormatException('未找到剧目：$sid');
          }
          return <String, Object?>{
            'sessionId': stage.session.id,
            'title': stage.session.title,
            'clockLabel': stage.session.clockLabel,
            'floorCount': stage.passages.length,
            'entitiesCount': stage.entities.length,
            'claimsCount': stage.claims.length,
            'threadsCount': stage.threads.length,
          };
        case 'status':
          return const <String, Object?>{
            'mode': 'demo',
            'schema': 'velaria-v1',
          };
        default:
          throw FormatException('演示环境暂不支持该查询：$qType');
      }
    }
    if (reqType == 'command') {
      final cmd = request['command'];
      if (cmd is! Map) {
        throw const FormatException('命令请求缺少有效的 command 对象。');
      }
      throw FormatException('演示环境暂不支持直接分发命令：${cmd['type']}');
    }
    throw const FormatException('请求必须包含合法的 type（query 或 command）。');
  }

  static bool _isValidHookHttpUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final split = trimmed.split('://');
    if (split.length != 2) return false;
    final rest = split[1];
    if (rest.startsWith('/') ||
        rest.split(RegExp(r'[/?#]')).first.contains('@')) {
      return false;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') &&
        uri.hasAuthority &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasFragment;
  }

  @override
  Future<List<ChangeLog>> listChangeLogs({int? limit}) async => const [];
  @override
  Future<void> undoChangeLog(String id, {bool force = false}) async =>
      throw StateError('暂无记录');
  @override
  Future<LanSyncHostStatus> startLanSyncHost({
    String? deviceName,
    int? port,
  }) async => throw UnsupportedError('请使用原生客户端');
  @override
  Future<void> stopLanSyncHost() async {}
  @override
  Future<LanSyncHostStatus> getLanSyncStatus() async => const LanSyncHostStatus(
    active: false,
    addresses: [],
    attemptsRemaining: 0,
    deviceName: '',
    port: 0,
  );
  @override
  Future<List<LanSyncPeer>> discoverLanSyncPeers({int? timeoutMs}) async =>
      const [];
  @override
  Future<LanSyncSummary> runLanSync({
    required String address,
    required String pairingCode,
    required LanSyncDirection direction,
  }) async => throw UnsupportedError('请使用原生客户端');

  @override
  Future<List<LifecycleHookVm>> listLifecycleHooks() async =>
      List<LifecycleHookVm>.unmodifiable(_lifecycleHooks);

  @override
  Future<LifecycleHookVm> saveLifecycleHook(LifecycleHookVm hook) async {
    final name = hook.name.trim();
    if (name.isEmpty) {
      throw const FormatException('请填写名称。');
    }
    var normalizedUrl = hook.url.trim();
    final normalizedCmd = hook.command.trim();
    if (hook.transport == HookTransportVm.command) {
      if (normalizedCmd.isEmpty) {
        throw const FormatException('请填写 Hook 命令。');
      }
    } else if (hook.transport == HookTransportVm.script) {
      if (hook.script.trim().isEmpty ||
          utf8.encode(hook.script).length > 2 * 1024 * 1024) {
        throw const FormatException('脚本不能为空且不能超过 2 MiB。');
      }
    } else {
      if (!_isValidHookHttpUrl(normalizedUrl)) {
        throw const FormatException('请填写不含凭据或片段的 HTTP 或 HTTPS 地址。');
      }
    }
    final normalizedTimeout = hook.transport == HookTransportVm.script
        ? (hook.timeoutMs == 0 ? 2000 : hook.timeoutMs.clamp(1, 5000))
        : hook.timeoutMs == 0
        ? 5000
        : hook.timeoutMs.clamp(500, 30000);
    final id = hook.id.trim().isEmpty ? _nextId('hook') : hook.id;
    final saved = hook.copyWith(
      id: id,
      name: name,
      command: normalizedCmd,
      args: List<String>.unmodifiable(hook.args),
      url: normalizedUrl,
      timeoutMs: normalizedTimeout,
    );
    final idx = _lifecycleHooks.indexWhere((h) => h.id == id);
    if (idx >= 0) {
      _lifecycleHooks[idx] = saved;
    } else {
      _lifecycleHooks.add(saved);
    }
    return saved;
  }

  @override
  Future<void> deleteLifecycleHook(String id) async {
    _lifecycleHooks.removeWhere((h) => h.id == id);
  }
}
