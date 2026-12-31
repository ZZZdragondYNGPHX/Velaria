import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../design/vela_dynamic_island.dart';
import '../design/vela_rail_shell.dart';
import '../widgets/engines/engines.dart';
import 'models.dart';
import 'native_velaria_gateway.dart';
import 'stage_audio_player.dart';
import 'velaria_backend.dart';

/// 资源库 4 分区。
enum LibrarySection {
  scenarios,
  profiles,
  characters,
  worlds,
  stylesAndSkills,
  media,
  trash,
}

/// 设置工坊 5 分区。
enum SettingsSection {
  modelsAndMedia,
  memoryAndNarrative,
  appearanceAndReading,
  backupAndStorage,
  extensionsAndScripts,
}

/// 媒体分区筛选类型。
enum MediaFilterKind { all, image, audio, starred, nsfw }

/// 单次舞台发言请求的结果分类：精准区分成功、进入试戏预审、明确失败、已回滚孤立用户楼与取消/过期，杜绝迟到错误误回填。
enum SendMessageOutcome {
  sent,
  previewing,
  failed,
  reverted,
  replyFailed,
  cancelledOrStale,
}

class StreamPacer {
  StreamPacer(this.emit);
  final ValueChanged<String> emit;
  final _buffer = <String>[];
  Timer? _timer;
  void add(String text) {
    _buffer.addAll(text.characters);
    if (_timer != null) return;
    _tick();
    if (_buffer.isNotEmpty) {
      _timer = Timer.periodic(const Duration(milliseconds: 16), (_) => _tick());
    }
  }

  void _tick() {
    final n = (_buffer.length / 10).ceil();
    final chunk = _buffer.take(n).join();
    _buffer.removeRange(0, n);
    if (_buffer.isEmpty) reset();
    emit(chunk);
  }

  void flush() {
    if (_buffer.isEmpty) return;
    final rest = _buffer.join();
    reset();
    emit(rest);
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    _buffer.clear();
  }
}

/// 顶层应用壳控制器：管理 3 域导航、全局外观偏好、后台脉冲任务与 5 秒底部轻撤销条。
class AppShellController extends ChangeNotifier {
  AppShellController({required this.gateway});

  final VelariaGateway gateway;

  VelaDestination _destination = VelaDestination.stage;
  ReadingAppearanceVm _appearance = const ReadingAppearanceVm();
  final List<VelaRailTaskItem> _tasks = <VelaRailTaskItem>[];
  final List<VelaIslandActivity> _recentIslandRecords = <VelaIslandActivity>[];
  VelaIslandNotice? _islandFlash;
  Timer? _islandFlashTimer;
  int _islandFlashSeq = 0;
  UndoEntryVm? _activeUndo;
  Timer? _undoTimer;
  String? _statusToast;
  Timer? _toastTimer;
  int _undoSeq = 0;
  bool _disposed = false;

  VelaDestination get destination => _destination;
  ReadingAppearanceVm get appearance => _appearance;
  List<ActiveTask> _activeTasks = const [];
  List<ActiveTask> get activeTasks => _activeTasks;
  int _taskRevision = 0;
  int get taskRevision => _taskRevision;
  void syncTasks(List<ActiveTask> value) {
    _taskRevision++;
    // 回执只接管本会话对应的提交态。所有后端任务按 taskId 独立展示。
    for (final task in value) {
      if (task.sessionId == null ||
          _activeTasks.any((t) => t.taskId == task.taskId)) {
        continue;
      }
      final index = _tasks.indexWhere(
        (local) =>
            local.sessionId == task.sessionId && local.kind == _taskKind(task),
      );
      if (index >= 0) _tasks.removeAt(index);
    }
    _activeTasks = List.unmodifiable(value);
    _safeNotify();
  }

  Future<void> refreshTasks() async {
    final revision = _taskRevision;
    final tasks = await gateway.listActiveTasks();
    if (revision == _taskRevision && !_disposed) syncTasks(tasks);
  }

  // Rust 为每种媒体任务只保留一个运行中的请求。
  Future<void> stopMedia(String subject) async {
    try {
      await gateway.stopMedia(subject);
    } catch (error) {
      showNotice('停止模型请求失败：$error');
    }
  }

  Future<void> cancelTask(String id) async {
    try {
      if (!await gateway.cancelTask(id)) await refreshTasks();
    } catch (error) {
      showNotice('取消失败：$error');
    }
  }

  static VelaIslandKind _taskKind(ActiveTask t) => switch (t.kind) {
    TaskKind.chat => VelaIslandKind.generating,
    TaskKind.chronicle => VelaIslandKind.memory,
    TaskKind.lanSync => VelaIslandKind.system,
    // SDK Media 统一承载配音、生图与共创，子类只影响图标。
    TaskKind.media => switch (t.label) {
      '准备台词' || '合成语音' => VelaIslandKind.audio,
      '插画草稿' || '生成插画' => VelaIslandKind.image,
      _ => VelaIslandKind.system,
    },
  };
  List<VelaRailTaskItem> get tasks => [
    for (final t in _activeTasks)
      VelaRailTaskItem(
        id: t.taskId,
        title: t.label,
        kind: _taskKind(t),
        onCancel: () => cancelTask(t.taskId),
      ),
    ..._tasks,
  ];
  List<VelaIslandActivity> get recentIslandRecords =>
      List<VelaIslandActivity>.unmodifiable(_recentIslandRecords);
  VelaIslandNotice? get islandFlash => _islandFlash;
  UndoEntryVm? get activeUndo => _activeUndo;
  String? get statusToast => _statusToast;

  bool hasVisibleIsland({required bool isGenerating}) =>
      isGenerating || tasks.any((t) => t.isActive) || _islandFlash != null;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  bool _previewing = false;
  Future<void> load() async {
    final current = _appearance;
    await refreshTasks();
    final saved = await gateway.loadAppearance();
    if (_previewing || current != _appearance) return;
    _appearance = saved;
    _safeNotify();
  }

  void selectDestination(VelaDestination dest) {
    if (_destination == dest) return;
    _destination = dest;
    _safeNotify();
  }

  void previewAppearance(ReadingAppearanceVm value) {
    _previewing = true;
    _appearance = value;
    _safeNotify();
  }

  Future<void> updateAppearance(ReadingAppearanceVm next) async {
    try {
      _appearance = await gateway.saveAppearance(next);
      _safeNotify();
    } finally {
      _previewing = false;
    }
  }

  Future<void> setHideStatusBar(bool value) async {
    if (_appearance.hideStatusBar == value) return;
    await updateAppearance(_appearance.copyWith(hideStatusBar: value));
  }

  void upsertTask(VelaRailTaskItem item) {
    final idx = _tasks.indexWhere((t) => t.id == item.id);
    if (idx >= 0) {
      _tasks[idx] = item;
    } else {
      _tasks.insert(0, item);
    }
    _safeNotify();
  }

  static String _defaultCompletionMessage(VelaIslandKind kind) =>
      switch (kind) {
        VelaIslandKind.generating => '演绎已完成',
        VelaIslandKind.memory => '已归档变化',
        VelaIslandKind.image => '插画已就绪',
        VelaIslandKind.audio => '语音已就绪',
        VelaIslandKind.system => '已完成',
      };

  void completeTask(
    String taskId, {
    String? completionMessage,
    bool silent = false,
  }) {
    final idx = _tasks.indexWhere((t) => t.id == taskId);
    if (idx < 0) return;
    final removed = _tasks.removeAt(idx);
    if (!silent) {
      final kind = classifyVelaIslandKind(removed);
      final msg =
          (completionMessage != null && completionMessage.trim().isNotEmpty)
          ? completionMessage.trim()
          : _defaultCompletionMessage(kind);
      flashIslandCompletion(kind: kind, message: msg, detail: removed.detail);
      return;
    }
    _safeNotify();
  }

  void flashIslandCompletion({
    required VelaIslandKind kind,
    required String message,
    String? detail,
    Duration duration = const Duration(milliseconds: 1800),
  }) {
    final clean = message.trim();
    if (clean.isEmpty) return;
    _islandFlashTimer?.cancel();
    final seq = ++_islandFlashSeq;
    _islandFlash = VelaIslandNotice(
      id: 'island_done_$seq',
      kind: kind,
      message: clean,
    );
    _recentIslandRecords.insert(
      0,
      VelaIslandActivity(
        id: 'island_rec_$seq',
        kind: kind,
        title: clean,
        detail: detail,
        isActive: false,
      ),
    );
    if (_recentIslandRecords.length > 4) {
      _recentIslandRecords.removeRange(4, _recentIslandRecords.length);
    }
    _islandFlashTimer = Timer(duration, () {
      if (_islandFlash?.id == 'island_done_$seq') {
        _islandFlash = null;
        _safeNotify();
      }
    });
    _safeNotify();
  }

  /// 显示全局 5 秒底部轻撤销条。
  void showUndo({
    required String message,
    required VoidCallback onUndo,
    Duration duration = const Duration(seconds: 5),
  }) {
    _undoTimer?.cancel();
    _activeUndo = UndoEntryVm(
      id: 'undo_${++_undoSeq}',
      message: message,
      onUndo: onUndo,
    );
    _undoTimer = Timer(duration, () {
      _activeUndo = null;
      _safeNotify();
    });
    _safeNotify();
  }

  void triggerUndo() {
    final entry = _activeUndo;
    if (entry == null) return;
    _undoTimer?.cancel();
    _activeUndo = null;
    _safeNotify();
    entry.onUndo();
  }

  void dismissUndo() {
    if (_activeUndo == null) return;
    _undoTimer?.cancel();
    _activeUndo = null;
    _safeNotify();
  }

  void showNotice(
    String message, {
    Duration duration = const Duration(seconds: 3),
  }) {
    _toastTimer?.cancel();
    _statusToast = message;
    _toastTimer = Timer(duration, () {
      _statusToast = null;
      _safeNotify();
    });
    _safeNotify();
  }

  void dismissNotice() {
    _toastTimer?.cancel();
    _statusToast = null;
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    _islandFlashTimer?.cancel();
    _undoTimer?.cancel();
    _toastTimer?.cancel();
    super.dispose();
  }
}

/// 域 1 · 舞台会话控制器：
/// - 严格会话归属与请求令牌校验 + `try/finally` 必释忙态；
/// - 实时流式增量接收（正文 / 思考 / 工具轨迹）与静默史官演化微标无感点亮；
/// - 舞台级音频与 60fps 扫光宿主持有（跨楼/跨句自动连播、接入 `audioplayers` 与 `PreviewAudioFocus`）；
/// - 划词多选/自动挑句/单图工坊真实 PNG 遮罩重绘 + 跨域联动同步。
class StageSessionController extends ChangeNotifier {
  StageSessionController({
    required this.gateway,
    required this.shell,
    this.onMediaChanged,
  }) {
    _cardBridge = VelariaCardBridgeController(
      assetAccess: MicroAssetAccess(
        allowedAssetIds: () => _activeStage?.microAssetIds ?? const {},
        snapshotKey: () => _activeStage,
        read: gateway.readMicroImage,
      ),
      remoteMediaReader: gateway.readScenarioRemoteMedia,
      checkRemoteMediaOrigins: () => _activeStage?.hasRemoteMediaOrigins ?? false,
      actionBlockReason: cardActionBlockReason,
      scenarioBlockReason: () => cardActionBlockReason(draft: true),
      story: VelariaStoryBridge(
        current: _storyFrame,
        generate: _generateStory,
        stop: stopGenerating,
        setViewMode: setImmersiveViewMode,
      ),
      onSendAction: (text) => unawaited(sendMessage(text)),
      onScenarioListKv: listActiveScenarioKv,
      onScenarioCommitState: ({patch, kvPatch = const <sdk.KvPatchItem>[]}) =>
          commitScenarioState(patch: patch, kvPatch: kvPatch),
      onScenarioCommitAndSend: ({
        required text,
        patch,
        kvPatch = const <sdk.KvPatchItem>[],
        outcomeBrief,
        skipReply = false,
      }) async {
        final accepted = Completer<void>();
        _clearDirectorPreview(notify: false, discardRemote: true);
        final done = _executeSendMessage(
          text.trim(),
          prePatch: patch,
          scenarioKvPatch: kvPatch,
          outcomeBrief: outcomeBrief,
          skipReply: skipReply,
          onAccepted: accepted,
        );
        unawaited(done);
        await accepted.future;
      },
    );
    karaokeClock.onCompleted = _onKaraokeClockCompleted;
    _audioPlayer = StageAudioPlayer(
      onPositionChanged: (pos) {
        if (_disposed || _speakingPassageId == null) return;
        final dur = karaokeClock.duration > Duration.zero
            ? karaokeClock.duration
            : const Duration(seconds: 7);
        // 播放器的进度回报可能晚于本地插值，避免扫光来回跳。
        if (pos < karaokeClock.position &&
            karaokeClock.position - pos < const Duration(milliseconds: 200)) {
          return;
        }
        karaokeClock.syncAudioPosition(pos, dur, playing: true);
      },
      onDurationChanged: (dur) {
        if (_disposed || _speakingPassageId == null) return;
        karaokeClock.syncAudioPosition(
          karaokeClock.position,
          dur,
          playing: karaokeClock.isPlaying,
        );
      },
      onCompleted: _onRealAudioCompleted,
      onFocusLost: () {
        if (_disposed) return;
        karaokeClock.pause();
        _safeNotify();
      },
    );
    _bgSub = gateway.backgroundEvents.listen(_handleBackgroundEvent);
    _kvSub = gateway.pluginKvChanges.listen(_handlePluginKvChanged);
    shell.addListener(_onShellChanged);
  }

  final VelariaGateway gateway;
  final AppShellController shell;
  VoidCallback? onMediaChanged;

  NarrativePolicyVm _policy = const NarrativePolicyVm();
  StreamSubscription<GatewayBackgroundEvent>? _bgSub;
  StreamSubscription<({String? pluginId, String? sessionId})>? _kvSub;
  bool _disposed = false;

  List<SessionSummaryVm> _sessions = <SessionSummaryVm>[];
  StageStateVm? _activeStage;
  bool _loading = false;
  bool _switchingSession = false;
  bool _isGenerating = false;
  bool _isRegenerating = false;
  int _sessionEpoch = 0;
  int _sessionsRequestToken = 0;
  int _generationToken = 0;
  (String, String)? get _queueKey {
    final stage = _activeStage;
    return stage == null ? null : (stage.session.id, stage.activeBranchId);
  }

  final _queue =
      <(String, String), ({String text, String? brief, bool held})>{};
  ({String text, String? brief, bool held})? get queued => _queue[_queueKey];
  bool enqueue(String text, {String? brief}) {
    final sid = _activeStage?.session.id;
    if (sid == null ||
        !_isGenerating ||
        _switchingSession ||
        queued != null ||
        text.trim().isEmpty) {
      return false;
    }
    _queue[_queueKey!] = (text: text, brief: brief, held: false);
    _safeNotify();
    return true;
  }

  void cancelQueue() {
    _queue.remove(_queueKey);
    _safeNotify();
  }

  void _holdQueue((String, String) key) {
    final item = _queue[key];
    if (item != null) {
      _queue[key] = (text: item.text, brief: item.brief, held: true);
    }
  }

  void _restoreQueuedItem(
    (String, String) key,
    String text,
    String? brief,
  ) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final next = _queue[key];
    final briefs = [?brief, ?next?.brief];
    _queue[key] = (
      text: next == null ? trimmed : [trimmed, next.text].join('\n'),
      brief: briefs.isEmpty ? null : briefs.join('，'),
      held: true,
    );
  }

  Future<void> _deliverQueue((String, String) key, int epoch) async {
    final item = _queue[key];
    if (item == null ||
        item.held ||
        key != _queueKey ||
        !_ownsSession(key.$1, epoch)) {
      return;
    }
    _queue.remove(key);
    _safeNotify();
    final result = await sendMessage(
      item.text,
      outcomeBrief: item.brief,
      previewSource: DirectorPreviewSource.queue,
    );
    if (result == SendMessageOutcome.failed ||
        result == SendMessageOutcome.reverted) {
      _restoreQueuedItem(key, item.text, item.brief);
      _safeNotify();
    }
  }

  // 实时流式展示态
  late final _pacer = StreamPacer((chunk) {
    _streamingContent += chunk;
    _safeNotify();
  });
  // 仅用于通知舞台揭示已落库的正文，不参与流式草稿和生成锁。
  String? _pseudoStreamNodeId;
  String? get pseudoStreamNodeId => _pseudoStreamNodeId;
  String _streamingContent = '';
  String _streamingThinking = '';
  String? _streamingToolStatus;
  String? _pendingUserMessage;
  bool _missingChatModelHint = false;
  bool _providersSynced = false;
  bool _hasChatModel = true;

  // 划词配图状态
  String? _annotatingPassageId;
  final List<StoryAnnotationAnchor> _pendingSelections =
      <StoryAnnotationAnchor>[];
  String? _activeSelectionId;
  StoryGenerationIntent _annotationIntent = StoryGenerationIntent.illustration;
  String _annotationModelId = 'NovelAI Diffusion V4.5';

  // 原位 60fps 扫光朗读 + 真实音频播放状态
  final KaraokeClockController karaokeClock = KaraokeClockController();
  late final StageAudioPlayer _audioPlayer;
  String? _speakingPassageId;
  List<AudioLineVm> _speakingSegments = const <AudioLineVm>[];
  int _speakingSegmentIndex = 0;
  bool _audioLoading = false;
  bool _continuousPlay = true;
  double _playbackRate = 1.0;
  int _audioToken = 0;
  String? _activeAudioTaskId;
  AudioLookahead? _audioWindow;
  Timer? _pauseTimer;
  bool _annotationModelUserPicked = false;

  // 幕后抽屉状态
  int _backstageTabIndex = 0;
  double _backstageWidth = 372.0;
  int? _starMapFloorSlice;
  int? _committedStarMapFloorSlice;
  int _starMapHeadMaxFloor = 1;
  bool _starMapLoading = false;
  String? _starMapError;
  String? _selectedStarNodeId;
  String? _starMapViewerEntityId;
  String? _committedStarMapViewerEntityId;
  bool _revisingBelief = false;
  StarMapRecallWave? _activeRecallWave;
  int _rippleCounter = 0;
  int _stageSnapshotVersion = 0;
  int _toggleEpoch = 0;
  int _pendingToggleUpdates = 0;
  int _starMapRequestToken = 0;
  int _backstageRefreshToken = 0;
  Timer? _starMapSliceDebounce;
  final Set<String> _backfillingNodeIds = <String>{};
  final Set<String> _evolvingNodeIds = <String>{};
  final Map<String, DateTime> _recentBackfillCompleted = <String, DateTime>{};
  int _syncedTaskRevision = -1;
  bool _isBatchBackfilling = false;
  int _batchBackfillDone = 0;
  int _batchBackfillTotal = 0;

  bool isBackfillingNode(String nodeId) =>
      _backfillingNodeIds.contains(nodeId);

  bool get isAnyBackfillRunning =>
      _isBatchBackfilling || _backfillingNodeIds.isNotEmpty;

  Set<String> get evolvingNodeIds => Set<String>.unmodifiable(_evolvingNodeIds);

  bool isNodeEvolving(String nodeId) =>
      _evolvingNodeIds.contains(nodeId) || _backfillingNodeIds.contains(nodeId);

  void _onShellChanged() {
    if (_disposed || _switchingSession) return;
    if (_syncedTaskRevision == shell.taskRevision) return;
    _syncedTaskRevision = shell.taskRevision;
    _syncEvolvingNodesFromTasks(shell.activeTasks);
  }

  void _syncEvolvingNodesFromTasks(
    List<sdk.ActiveTask> tasks, {
    bool notify = true,
  }) {
    final sid = _activeStage?.session.id;
    final next = <String>{
      if (sid != null)
        for (final t in tasks)
          if (t.kind == sdk.TaskKind.chronicle &&
              t.sessionId == sid &&
              t.subjectId != null &&
              t.subjectId!.trim().isNotEmpty &&
              t.label != '线索推进')
            t.subjectId!,
    };
    final changed =
        next.length != _evolvingNodeIds.length ||
        !_evolvingNodeIds.containsAll(next);
    if (!changed) return;
    _evolvingNodeIds
      ..clear()
      ..addAll(next);
    if (notify) _safeNotify();
  }

  bool get isBatchBackfilling => _isBatchBackfilling;
  int get batchBackfillDone => _batchBackfillDone;
  int get batchBackfillTotal => _batchBackfillTotal;

  List<PassageVm> get pendingBackfillPassages {
    final stage = _activeStage;
    if (stage == null) return const <PassageVm>[];
    return stage.passages
        .where((p) {
          if (p.isUser) return false;
          final status = p.effectiveChronicleStatus;
          return status == 'failed' || status == 'stale';
        })
        .toList(growable: false);
  }

  bool _consumeBackfillEvolvedDedup(String sid, String? nodeId) {
    if (nodeId == null) return false;
    if (_backfillingNodeIds.contains(nodeId)) return true;
    final key = '$sid|$nodeId';
    final completedAt = _recentBackfillCompleted.remove(key);
    if (completedAt == null) return false;
    return DateTime.now().difference(completedAt) < const Duration(seconds: 3);
  }

  // 导演试戏预审状态
  PendingDirectorPreview? _pendingDirectorPreview;
  int _directorPreviewToken = 0;

  // 最近一次生成失败上下文（供输入舱上方持久失败轻条展示与原地重试）
  StageTurnFailure? _lastTurnFailure;

  // 末楼同父兄弟回复候选（< 2/3 > 切换胶囊状态）
  ReplyVariantsVm _replyVariants = ReplyVariantsVm.empty;
  bool _isSwitchingReplyVariant = false;
  bool _isMutatingPassage = false;
  bool _stageSyncPending = false;
  Future<bool>? _resyncingStageFuture;
  int _replyVariantsRequestToken = 0;

  ReplyVariantsVm get replyVariants => _replyVariants;
  bool get isSwitchingReplyVariant => _isSwitchingReplyVariant;
  bool get isMutatingPassage => _isMutatingPassage;
  bool get isPassageMutationBusy =>
      _isMutatingPassage || _isSwitchingReplyVariant;
  bool get needsStageResync => _stageSyncPending;

  /// 当前舞台末楼是否具备重刷资格（原生舞台与微前端剧情桥唯一真相源）：
  /// 仅对非玩家且非开场白末楼开放，与后端 `reply_parent` 对齐，不依赖候选列表。
  bool get canRerollLastPassage {
    final stage = _activeStage;
    if (stage == null || stage.passages.isEmpty) return false;
    final last = stage.passages.last;
    return !last.isUser && !last.isOpening;
  }

  StageTurnFailure? get activeTurnFailure {
    final f = _lastTurnFailure;
    final stage = _activeStage;
    if (f == null || stage == null) return null;
    if (f.sessionId != stage.session.id ||
        f.branchId != stage.activeBranchId) {
      return null;
    }
    return f;
  }

  void dismissTurnFailure() {
    if (_lastTurnFailure == null) return;
    _lastTurnFailure = null;
    _safeNotify();
  }

  // Phase 2 幕后导演席状态（耳麦记录仅轻缓存于内存，绝不写入主故事流）
  sdk.DirectorStateView? _directorState;
  bool _directorStateLoading = false;
  String? _directorStateError;
  bool _refreshingDirectorCues = false;
  int _refreshCuesToken = 0;
  int _directorContextEpoch = 0;
  int _directorStateRequestToken = 0;
  sdk.StoryCue? _instantCue;
  bool _rollingInstantCue = false;
  int _instantCueToken = 0;
  String? _instantCueError;
  String? _lastInstantCueFocusHint;
  bool _conferLoading = false;
  int _conferToken = 0;
  bool _updatingDirectorBackstage = false;
  String? _directorConsultError;
  String? _lastFailedConferMessage;
  bool _lastConferFailureWasReroll = false;
  ({String contextKey, String messageId})? _pendingConferOptimisticMsg;
  final Map<String, List<DirectorConferMessageVm>> _directorChatByContext =
      <String, List<DirectorConferMessageVm>>{};
  int _directorChatSeq = 0;

  // B 层微前端桥接
  late final VelariaCardBridgeController _cardBridge;
  bool _microFrontendExpanded = false;
  bool? _immersiveOverride;
  String? _storyError;
  int _storyEditRevision = 0;
  late bool _lastSafeMode = gateway.safeMode;
  int _scenarioKvRevision = 0;
  int _worldStateRefreshToken = 0;
  int _pendingLocalScenarioKvEchoes = 0;
  bool _pendingScenarioKvRefresh = false;
  String? _switchingTargetSessionId;

  static String _directorContextKeyFor(StageStateVm stage) =>
      '${stage.session.id}|${stage.activeBranchId}|${stage.epistemicStrict ? 'strict' : 'omniscient'}';

  String? get directorContextKey {
    final stage = _activeStage;
    return stage == null ? null : _directorContextKeyFor(stage);
  }

  void _purgeDirectorChatForSession(String sessionId) {
    final prefix = '$sessionId|';
    _directorChatByContext.removeWhere((key, _) => key.startsWith(prefix));
  }

  PendingDirectorPreview? get pendingDirectorPreview => _pendingDirectorPreview;
  bool get isPreviewLoading => _pendingDirectorPreview?.isLoading == true;
  bool get isDirectorDeskVisible =>
      _policy.enableDirector && (_activeStage?.enableDirector ?? false);
  bool get isDirectorPreviewEnabled =>
      isDirectorDeskVisible && (_activeStage?.directorPreview ?? false);
  sdk.DirectorStateView? get directorState => _directorState;
  bool get directorStateLoading => _directorStateLoading;
  String? get directorStateError => _directorStateError;
  bool get isRefreshingDirectorCues => _refreshingDirectorCues;
  bool get isDirectorBackstageBusy =>
      _refreshingDirectorCues || (_directorState?.backstageRunning == true);
  int get directorContextEpoch => _directorContextEpoch;
  sdk.StoryCue? get instantCue => _instantCue;
  bool get rollingInstantCue => _rollingInstantCue;
  String? get instantCueError => _instantCueError;
  String? get lastInstantCueFocusHint => _lastInstantCueFocusHint;
  bool get conferLoading => _conferLoading;
  bool get isDirectorConsulting => _conferLoading || _rollingInstantCue;
  bool get isDirectorContextTransitioning =>
      _switchingSession || _pendingToggleUpdates > 0;
  String? get directorConsultError => _directorConsultError;
  String? get lastFailedConferMessage => _lastFailedConferMessage;
  bool get lastConferFailureWasReroll => _lastConferFailureWasReroll;
  bool get updatingDirectorBackstage => _updatingDirectorBackstage;
  List<DirectorConferMessageVm> get directorChatHistory {
    if (isDirectorContextTransitioning) {
      return const <DirectorConferMessageVm>[];
    }
    final key = directorContextKey;
    if (key == null) return const <DirectorConferMessageVm>[];
    return List<DirectorConferMessageVm>.unmodifiable(
      _directorChatByContext[key] ?? const <DirectorConferMessageVm>[],
    );
  }

  List<SessionSummaryVm> get sessions =>
      List<SessionSummaryVm>.unmodifiable(_sessions);
  StageStateVm? get activeStage => _activeStage;
  bool get loading => _loading;
  bool get isSwitchingSession => _switchingSession || _stopping != null;
  bool get isSessionTransitioning => _switchingSession;
  bool get isGenerating => _isGenerating;
  bool get isRegenerating => _isRegenerating;
  int get sessionEpoch => _sessionEpoch;
  Timer? _stopLock;
  bool get canStop => _stopLock?.isActive != true;
  void stopFromInput() {
    if (canStop) stopGenerating();
  }

  String get streamingContent => _streamingContent;
  String get streamingThinking => _streamingThinking;
  String? get streamingToolStatus => _streamingToolStatus;
  String? get pendingUserMessage => _pendingUserMessage;
  bool get missingChatModelHint => _missingChatModelHint;
  int get audioToken => _audioToken;

  String? get annotatingPassageId => _annotatingPassageId;
  bool get isAnnotating => _annotatingPassageId != null;
  List<StoryAnnotationAnchor> get pendingSelections =>
      List<StoryAnnotationAnchor>.unmodifiable(_pendingSelections);
  String? get activeSelectionId => _activeSelectionId;
  StoryGenerationIntent get annotationIntent => _annotationIntent;
  String get annotationModelId => _annotationModelId;

  String? get speakingPassageId => _speakingPassageId;
  List<AudioLineVm> get speakingSegments =>
      List<AudioLineVm>.unmodifiable(_speakingSegments);
  bool get continuousPlay => _continuousPlay;
  double get playbackRate => _playbackRate;
  bool get audioLoading => _audioLoading;

  AudioLineVm? get activeAudioLine {
    final stage = _activeStage;
    final pid = _speakingPassageId;
    if (stage == null || pid == null) return null;
    if (_speakingSegments.isNotEmpty &&
        _speakingSegmentIndex < _speakingSegments.length) {
      return _speakingSegments[_speakingSegmentIndex];
    }
    return stage.passages.where((p) => p.id == pid).firstOrNull?.audioLine;
  }

  /// 同步全局 `MediaSettings` 中的播放倍速与跨楼连播开关至舞台播放器与扫光时钟。
  void syncNarrativePolicy(NarrativePolicyVm next) {
    final previous = _policy;
    _policy = next;
    if (previous.enableVoice && !next.enableVoice) stopAudio();
    if (previous.enableIllustrations && !next.enableIllustrations) {
      cancelAnnotation();
    }
    if (previous.enableSilentHistorian && !next.enableSilentHistorian) {
      _starMapSliceDebounce?.cancel();
      _starMapSliceDebounce = null;
      _starMapRequestToken += 1;
      _starMapLoading = false;
      _starMapError = null;
    }
    final notesChanged =
        previous.directorNotes.length != next.directorNotes.length ||
        Iterable<int>.generate(previous.directorNotes.length).any((i) {
          final a = previous.directorNotes[i];
          final b = next.directorNotes[i];
          return a.id != b.id || a.text != b.text || a.enabled != b.enabled;
        });
    if ((previous.enableDirector && !next.enableDirector) || notesChanged) {
      _clearDirectorPreview(notify: true, discardRemote: true);
    }
    if (previous.enableDirector && !next.enableDirector) {
      _resetDirectorDeskRuntime(notify: true);
    } else if (!previous.enableDirector &&
        next.enableDirector &&
        _activeStage?.enableDirector == true) {
      _invalidateDirectorContext(loading: true, notify: true);
      unawaited(refreshDirectorState(silent: false));
    }
  }

  void syncMediaSettings(MediaSettingsVm settings) {
    final nextRate = settings.ttsPlaybackRate.clamp(0.5, 2.5);
    _continuousPlay = settings.ttsAutoContinueNextFloor;
    _playbackRate = nextRate;
    unawaited(_audioPlayer.setPlaybackRate(nextRate));
    if (_speakingPassageId != null) {
      karaokeClock.syncAudioPosition(
        karaokeClock.position,
        karaokeClock.duration,
        playing: karaokeClock.isPlaying,
        playbackRate: nextRate,
      );
    }
    _safeNotify();
  }

  /// 当模型方案列表刷新时，若用户未手动切换单次方案，默认选中默认生图方案。
  void syncImageProfiles(List<ImageProfileVm> profiles) {
    if (profiles.isEmpty) return;
    final hasCurrent = profiles.any((p) => p.id == _annotationModelId);
    if (!hasCurrent || !_annotationModelUserPicked) {
      final preferred =
          profiles.where((p) => p.isDefault).firstOrNull ?? profiles.first;
      _annotationModelId = preferred.id;
      _safeNotify();
    }
  }

  /// 同步全局模型列表：检测是否存在可用的聊天角色模型，配好后自动清除无模型轻引导，
  /// 若当前舞台使用的模型已被删除则同步刷新舞台回落至有效模型。
  void syncProviders(List<ProviderVm> providers) {
    _providersSynced = true;
    final llms = providers
        .where((p) => p.kind == ProviderKind.llm)
        .toList(growable: false);
    final hasChat = llms.any((p) => p.enabled);
    _hasChatModel = hasChat;
    var changed = false;
    if (hasChat) {
      if (_missingChatModelHint) {
        _missingChatModelHint = false;
        changed = true;
      }
    } else if (_activeStage != null && !_missingChatModelHint) {
      _missingChatModelHint = true;
      changed = true;
    }
    if (changed) {
      _safeNotify();
    }
    final stage = _activeStage;
    if (stage != null) {
      final activeStillExists =
          stage.activeModelId.isNotEmpty &&
          llms.any((p) => p.id == stage.activeModelId);
      if (!activeStillExists &&
          (stage.activeModelId.isNotEmpty || llms.isNotEmpty)) {
        unawaited(refreshActiveStageIfOpen());
      } else if (!stage.hasModelOverride) {
        final preferredDefaultId =
            llms.where((p) => p.enabled && p.isDefault).firstOrNull?.id ??
            llms.where((p) => p.isDefault).firstOrNull?.id ??
            llms.where((p) => p.enabled).firstOrNull?.id ??
            llms.firstOrNull?.id ??
            '';
        if (preferredDefaultId.isNotEmpty &&
            preferredDefaultId != stage.activeModelId) {
          _activeStage = stage.copyWith(activeModelId: preferredDefaultId);
          _safeNotify();
        }
      }
    }
  }

  int get backstageTabIndex => _backstageTabIndex;
  double get backstageWidth => _backstageWidth;
  void setBackstageWidth(double value) {
    final clamped = value.clamp(300.0, 520.0);
    if (_backstageWidth == clamped) return;
    _backstageWidth = clamped;
    _safeNotify();
  }

  int? get starMapFloorSlice => _starMapFloorSlice;
  int? get committedStarMapFloorSlice => _committedStarMapFloorSlice;
  bool get isStarMapSlicePending =>
      _starMapLoading && _starMapFloorSlice != _committedStarMapFloorSlice;
  int get starMapHeadMaxFloor => _starMapHeadMaxFloor;
  bool get starMapLoading => _starMapLoading;
  String? get starMapError => _starMapError;
  String? get selectedStarNodeId => _selectedStarNodeId;
  String? get starMapViewerEntityId => _starMapViewerEntityId;
  String? get committedStarMapViewerEntityId => _committedStarMapViewerEntityId;
  bool get isStarMapLensPending =>
      _starMapViewerEntityId != _committedStarMapViewerEntityId;
  bool get isRevisingBelief => _revisingBelief;
  StarMapRecallWave? get activeRecallWave => _activeRecallWave;

  bool get immersiveActive {
    final stage = _activeStage;
    if (stage == null || !stage.hasMicroFrontend || gateway.safeMode) {
      return false;
    }
    return _immersiveOverride ??
        (stage.session.snapshot?.scenarioSnapshot.stageMode ==
            sdk.StageMode.immersive);
  }

  void setImmersiveViewMode(bool immersive) {
    if (gateway.safeMode || _activeStage?.hasMicroFrontend != true) return;
    if (immersiveActive == immersive) return;
    _immersiveOverride = immersive;
    _cardBridge.setPresentation(immersive ? 'immersive' : 'inline');
    _safeNotify();
  }

  void syncStageSafety() {
    if (_disposed || _lastSafeMode == gateway.safeMode) return;
    _lastSafeMode = gateway.safeMode;
    if (_lastSafeMode) {
      _cardBridge.cancelPendingCalls(safeModeHint);
      _cardBridge.story?.clear();
    }
    _cardBridge.setPresentation(immersiveActive ? 'immersive' : 'inline');
    _safeNotify();
  }

  static const _noModel = '尚未配置对话模型，请先前往设置配置。';

  StoryFrame? _storyFrame() {
    final stage = _activeStage;
    if (_disposed ||
        _switchingSession ||
        gateway.safeMode ||
        stage == null ||
        !stage.hasMicroFrontend) {
      return null;
    }
    return (
      stage: stage,
      storyEditRevision: _storyEditRevision,
      immersive: immersiveActive,
      generating: _isGenerating,
      regenerating: _isRegenerating,
      canStop: _isGenerating && canStop,
      canReroll:
          !_isGenerating &&
          !isSwitchingSession &&
          !_isSwitchingReplyVariant &&
          !_stageSyncPending &&
          !isAnyBackfillRunning &&
          _pendingDirectorPreview == null &&
          !_missingChatModelHint &&
          canRerollLastPassage,
      pendingUserMessage: _pendingUserMessage,
      streaming: _streamingContent,
      errorMessage: _missingChatModelHint ? _noModel : _storyError,
    );
  }

  Future<void> _generateStory(String? text) async {
    if (_missingChatModelHint) throw const FormatException(_noModel);
    if (_pendingDirectorPreview != null) {
      throw const FormatException('请先确认或取消导演预审');
    }
    final accepted = Completer<void>();
    if (text == null) {
      unawaited(regenerateLast(onAccepted: accepted));
    } else {
      unawaited(sendMessage(text, onAccepted: accepted));
    }
    try {
      await accepted.future;
    } catch (error) {
      // 禁止把底层文件路径、模型地址和异常栈传给剧本。
      if (_missingChatModelHint ||
          (error is sdk.ApiFailure && error.error.code == 'model.missing')) {
        throw const FormatException(_noModel);
      }
      throw FormatException(
        isDirectorPreviewEnabled ? '导演预审未能就绪，请稍后重试' : '未能受理本次行动，请检查模型配置后重试',
      );
    }
  }

  String? cardActionBlockReason({required bool draft}) {
    if (gateway.safeMode) return safeModeHint;
    if (isSwitchingSession) return '正在切换会话';
    if (_activeStage == null) return '暂无活跃会话';
    if (draft) return null;
    if (_isGenerating) {
      const message = '正在演绎中，请稍候';
      shell.showNotice(message);
      return message;
    }
    if (_isSwitchingReplyVariant) {
      const message = '正在切换回复版本，请稍候';
      shell.showNotice(message);
      return message;
    }
    if (_isMutatingPassage) {
      const message = '正在更新正文，请稍候';
      shell.showNotice(message);
      return message;
    }
    if (_stageSyncPending) {
      const message = '回复版本已切换但舞台尚未同步，正在重新同步，请稍候';
      shell.showNotice(message);
      unawaited(resyncActiveStage());
      return message;
    }
    if (isPreviewLoading) {
      const message = '导演正在准备台本，请稍候';
      shell.showNotice(message);
      return message;
    }
    return null;
  }

  VelariaCardBridgeController get cardBridge => _cardBridge;
  bool get microFrontendExpanded => _microFrontendExpanded;
  int get scenarioKvRevision => _scenarioKvRevision;

  Map<String, Object?> _microStateWithKvRevision(StageStateVm stage) {
    final base = stage.microFrontendState;
    if (base['kvRevision'] == _scenarioKvRevision &&
        base['sessionId'] == stage.session.id &&
        base['headCommitId'] == stage.resolvedHeadCommitId) {
      return base;
    }
    return <String, Object?>{
      ...base,
      'sessionId': stage.session.id,
      'headCommitId': stage.resolvedHeadCommitId,
      'kvRevision': _scenarioKvRevision,
    };
  }

  void _beginLocalScenarioKvWrite() {
    _pendingLocalScenarioKvEchoes += 1;
  }

  void _cancelLocalScenarioKvWrite(String sid, int epoch) {
    if (_ownsSession(sid, epoch) && _pendingLocalScenarioKvEchoes > 0) {
      _pendingLocalScenarioKvEchoes -= 1;
    }
  }

  Future<void> _refreshWorldStateLightweight(
    String sid,
    int epoch, {
    int? expectedSnapshotVersion,
    bool fallbackSyncMicro = false,
  }) async {
    final reqToken = ++_worldStateRefreshToken;
    try {
      final worldState = await gateway.loadWorldState(sid);
      if (_disposed ||
          !_ownsSession(sid, epoch) ||
          reqToken != _worldStateRefreshToken) {
        return;
      }
      if (expectedSnapshotVersion != null &&
          expectedSnapshotVersion != _stageSnapshotVersion) {
        return;
      }
      final cur = _activeStage!;
      final updated = applyWorldStateToStage(
        cur,
        worldState,
        kvRevision: _scenarioKvRevision,
      );
      _activeStage = updated;
      _cardBridge.updateState(updated.microFrontendState);
      _safeNotify();
    } catch (_) {
      if (!fallbackSyncMicro ||
          _disposed ||
          !_ownsSession(sid, epoch) ||
          reqToken != _worldStateRefreshToken) {
        return;
      }
      if (expectedSnapshotVersion != null &&
          expectedSnapshotVersion != _stageSnapshotVersion) {
        return;
      }
      final cur = _activeStage!;
      final updatedMicro = _microStateWithKvRevision(cur);
      _activeStage = cur.copyWith(microFrontendState: updatedMicro);
      _cardBridge.updateState(updatedMicro);
      _safeNotify();
    }
  }

  void _handlePluginKvChanged(({String? pluginId, String? sessionId}) event) {
    if (_disposed) return;
    if (_switchingSession) {
      final targetSid = _switchingTargetSessionId;
      if (targetSid != null &&
          (event.sessionId == null || event.sessionId == targetSid) &&
          (event.pluginId == null || event.pluginId!.startsWith('scenario:'))) {
        _pendingScenarioKvRefresh = true;
      }
      return;
    }
    final stage = _activeStage;
    if (stage == null) return;
    if (event.sessionId != null && event.sessionId != stage.session.id) return;
    final pid = event.pluginId;
    if (pid != null) {
      final snapshot = stage.session.snapshot;
      final scenario = snapshot?.scenarioSnapshot;
      final validNamespaces = <String>{
        if (scenario != null && scenario.workId.trim().isNotEmpty)
          'scenario:${scenario.workId.trim()}',
        if (scenario != null && scenario.id.trim().isNotEmpty)
          'scenario:${scenario.id.trim()}',
        if (snapshot?.scenarioId != null &&
            snapshot!.scenarioId!.trim().isNotEmpty)
          'scenario:${snapshot.scenarioId!.trim()}',
        'scenario:${stage.session.id}',
      };
      if (!validNamespaces.contains(pid)) return;
    }
    if (_pendingLocalScenarioKvEchoes > 0) {
      _pendingLocalScenarioKvEchoes -= 1;
      return;
    }
    _scenarioKvRevision += 1;
    unawaited(
      _refreshWorldStateLightweight(
        stage.session.id,
        _sessionEpoch,
        expectedSnapshotVersion: _stageSnapshotVersion,
        fallbackSyncMicro: true,
      ),
    );
  }

  /// 读取当前活跃会话的本局专属剧本 KV。
  Future<Map<String, Object?>> listActiveScenarioKv() async {
    final stage = _activeStage;
    if (_disposed || stage == null || _switchingSession) {
      throw StateError('暂无活跃会话');
    }
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final entries = await gateway.listScenarioKv(sid);
    if (!_ownsSession(sid, epoch)) {
      throw StateError('会话已切换，已取消读取');
    }
    return <String, Object?>{
      for (final entry in entries) entry.key: entry.value,
    };
  }

  /// 零 Token 原子提交当前会话的认知补丁与剧本私有 KV，原地平滑刷新世界态与 B 层快照。
  Future<Map<String, Object?>> commitScenarioState({
    sdk.CognitivePatch? patch,
    List<KvPatchItem> kvPatch = const <KvPatchItem>[],
  }) async {
    final stage = _activeStage;
    if (_disposed || stage == null || _switchingSession) {
      throw StateError('暂无活跃会话');
    }
    if (_isGenerating) {
      throw StateError('正在演绎中，请稍候');
    }
    if (_isSwitchingReplyVariant) {
      throw StateError('正在切换回复版本，请稍候');
    }
    if (_isMutatingPassage) {
      throw StateError('正在更新正文，请稍候');
    }
    if (_stageSyncPending) {
      unawaited(resyncActiveStage());
      throw StateError('回复版本已切换但舞台尚未同步，请重新同步后再试');
    }
    if (isPreviewLoading) {
      throw StateError('导演正在准备台本，请稍候');
    }
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final hasKvWrite = kvPatch.isNotEmpty;
    if (hasKvWrite) {
      _beginLocalScenarioKvWrite();
    }
    final sdk.WorldState worldState;
    try {
      worldState = await gateway.commitScenarioState(
        sid,
        patch: patch,
        kvPatch: kvPatch,
      );
    } catch (_) {
      if (hasKvWrite) {
        _cancelLocalScenarioKvWrite(sid, epoch);
      }
      rethrow;
    }
    if (!_ownsSession(sid, epoch)) {
      throw StateError('会话已切换，本次状态提交已忽略');
    }
    if (kvPatch.isNotEmpty) {
      _scenarioKvRevision += 1;
    }
    final current = _activeStage!;
    final updated = applyWorldStateToStage(
      current,
      worldState,
      kvRevision: _scenarioKvRevision,
    );
    _stageSnapshotVersion += 1;
    _worldStateRefreshToken += 1;
    _activeStage = updated;
    _cardBridge.updateState(updated.microFrontendState);
    _safeNotify();
    return <String, Object?>{
      'headCommitId': updated.resolvedHeadCommitId,
      'time': updated.session.clockLabel,
      'kvRevision': _scenarioKvRevision,
      'trackers': updated.microFrontendState['trackers'],
    };
  }

  void _safeNotify() {
    if (_disposed) return;
    _cardBridge.story?.sync();
    notifyListeners();
  }

  bool _ownsSession(String sessionId, int epoch) =>
      !_disposed &&
      _activeStage?.session.id == sessionId &&
      _sessionEpoch == epoch;

  MiniAudioPlaybackState? get miniAudioState {
    final stage = _activeStage;
    final pid = _speakingPassageId;
    if (stage == null || pid == null) return null;
    final idx = stage.passages.indexWhere((p) => p.id == pid);
    if (idx < 0) return null;
    final p = stage.passages[idx];
    final currentSeg =
        (_speakingSegments.isNotEmpty &&
            _speakingSegmentIndex < _speakingSegments.length)
        ? _speakingSegments[_speakingSegmentIndex]
        : p.audioLine;
    final cleanSpoken = (currentSeg != null && currentSeg.spokenText.isNotEmpty)
        ? currentSeg.spokenText
        : p.content;
    return MiniAudioPlaybackState(
      speakerName: currentSeg?.speakerName ?? p.speakerName ?? '旁白',
      currentLineText: cleanSpoken,
      expressiveText: currentSeg?.expressiveText,
      emotion: currentSeg?.emotion,
      direction: currentSeg?.direction,
      playbackRate: _playbackRate,
      speakerAvatar: p.speakerAvatar,
      voiceName: currentSeg?.voiceName ?? '默认声线',
      isPlaying: karaokeClock.isPlaying,
      isLoading: _audioLoading,
      continuousPlay: _continuousPlay,
      position: karaokeClock.position,
      duration: currentSeg?.duration ?? const Duration(seconds: 7),
      currentIndex: idx,
      totalCount: stage.passages.length,
    );
  }

  void _handleBackgroundEvent(GatewayBackgroundEvent event) {
    if (_disposed) return;
    if (event.kind == 'active_tasks_changed') {
      shell.syncTasks(event.tasks);
      return;
    }
    if (event.kind == 'settings_changed') {
      unawaited(shell.load());
      return;
    }
    if (event.kind == 'director_backstage_updated') {
      final sid = event.sessionId;
      if (_switchingSession ||
          _pendingToggleUpdates > 0 ||
          _refreshingDirectorCues ||
          sid == null ||
          _activeStage?.session.id != sid) {
        return;
      }
      if (isDirectorDeskVisible) {
        unawaited(refreshDirectorState(silent: true));
      }
      return;
    }
    if (event.kind == 'node_evolving') {
      final sid = event.sessionId;
      final nodeId = event.nodeId;
      if (_switchingSession ||
          sid == null ||
          nodeId == null ||
          _activeStage?.session.id != sid) {
        return;
      }
      if (_evolvingNodeIds.add(nodeId)) {
        _safeNotify();
      }
      return;
    }
    if (event.kind == 'node_evolved') {
      final sid = event.sessionId;
      if (_switchingSession || sid == null || _activeStage?.session.id != sid) {
        return;
      }
      final removedEvolving =
          event.nodeId != null && _evolvingNodeIds.remove(event.nodeId);
      // 同一节点由手动补抽触发的伴生 node_evolved（返回前或返回后到达）：跳过局部覆写、重复提示与重复整局加载
      if ((event.nodeId != null &&
              _backfillingNodeIds.contains(event.nodeId)) ||
          _consumeBackfillEvolvedDedup(sid, event.nodeId)) {
        if (removedEvolving) _safeNotify();
        return;
      }
      final stage = _activeStage!;
      if (event.nodeId != null && event.evolution != null) {
        final nextStatus = event.evolution!.chronicleStatus;
        final nextPassages = stage.passages
            .map(
              (p) => p.id == event.nodeId
                  ? p.copyWith(
                      evolution: event.evolution,
                      chronicleStatus: nextStatus ?? p.chronicleStatus,
                    )
                  : p,
            )
            .toList(growable: false);
        _activeStage = stage.copyWith(passages: nextPassages);
        _safeNotify();
      } else if (removedEvolving) {
        _safeNotify();
      }
      final changes = event.evolution?.worldChangesCount ?? 0;
      final archivedMsg = changes > 0 ? '已归档 $changes 项变化' : '已归档变化';
      shell.flashIslandCompletion(
        kind: VelaIslandKind.memory,
        message: archivedMsg,
      );
      // 静默同步最新世界状态与星图（记录快照版本并在视角切换写入期间跳过，避免旧全知快照覆盖严格视角）
      if (_pendingToggleUpdates > 0) return;
      final epoch = _sessionEpoch;
      final snapshotVersion = _stageSnapshotVersion;
      unawaited(
        gateway
            .loadSession(sid)
            .then((fresh) {
              if (_ownsSession(sid, epoch) &&
                  !_isGenerating &&
                  _pendingToggleUpdates == 0 &&
                  snapshotVersion == _stageSnapshotVersion) {
                var merged = fresh;
                if (event.nodeId != null && event.evolution != null) {
                  final hasPersisted = fresh.passages.any(
                    (p) => p.id == event.nodeId && p.evolution != null,
                  );
                  if (!hasPersisted) {
                    merged = fresh.copyWith(
                      passages: fresh.passages
                          .map(
                            (p) => p.id == event.nodeId
                                ? p.copyWith(evolution: event.evolution)
                                : p,
                          )
                          .toList(growable: false),
                    );
                  }
                }
                _setActiveStage(
                  merged,
                  resetBridge: false,
                  preserveBackstage: true,
                );
                _safeNotify();
              }
            })
            .catchError((_) {}),
      );
    } else if (event.kind == 'evolution_failed') {
      final sid = event.sessionId;
      if (_switchingSession || sid == null || _activeStage?.session.id != sid) {
        return;
      }
      final removedEvolving =
          event.nodeId != null && _evolvingNodeIds.remove(event.nodeId);
      // 同一节点由手动补抽触发的伴生 evolution_failed（返回前或返回后到达）：跳过重复报错提示与重复整局加载
      if ((event.nodeId != null &&
              _backfillingNodeIds.contains(event.nodeId)) ||
          _consumeBackfillEvolvedDedup(sid, event.nodeId)) {
        if (removedEvolving) _safeNotify();
        return;
      }
      if (removedEvolving) _safeNotify();
      final msg = event.error != null
          ? formatApiError(event.error!)
          : (event.errorMessage?.trim() ?? '');
      final isCancelled =
          event.error?.code == 'job.cancelled' ||
          msg.toLowerCase() == 'cancelled';
      if (msg.isNotEmpty && !isCancelled) {
        shell.showNotice('后台演化失败：$msg');
        // 不凭通用失败事件伪造 chronicleStatus = failed，仅安全回读后端持久化段落状态与错误摘要
        final nodeId = event.nodeId;
        if (nodeId != null && !_isGenerating && _pendingToggleUpdates == 0) {
          final epoch = _sessionEpoch;
          final snapshotVersion = _stageSnapshotVersion;
          unawaited(
            gateway
                .loadSession(sid)
                .then((fresh) {
                  if (_disposed ||
                      !_ownsSession(sid, epoch) ||
                      _isGenerating ||
                      _pendingToggleUpdates > 0 ||
                      snapshotVersion != _stageSnapshotVersion ||
                      fresh.epistemicStrict != _activeStage!.epistemicStrict) {
                    return;
                  }
                  final persisted = fresh.passages
                      .where((p) => p.id == nodeId)
                      .firstOrNull;
                  if (persisted == null ||
                      (persisted.chronicleStatus == null &&
                          persisted.evolution?.chronicleError == null)) {
                    return;
                  }
                  final cur = _activeStage!;
                  final persistedStatus = persisted.chronicleStatus;
                  final persistedError = persisted.evolution?.chronicleError;
                  final nextPassages = cur.passages
                      .map((p) {
                        if (p.id != nodeId) return p;
                        final existingEvo = p.evolution;
                        final nextEvo = existingEvo != null
                            ? existingEvo.copyWith(
                                chronicleStatus: persistedStatus,
                                chronicleError: persistedError,
                                clearChronicleError: persistedError == null,
                              )
                            : persisted.evolution;
                        return p.copyWith(
                          chronicleStatus: persistedStatus,
                          evolution: nextEvo,
                        );
                      })
                      .toList(growable: false);
                  _activeStage = cur.copyWith(passages: nextPassages);
                  _safeNotify();
                })
                .catchError((_) {}),
          );
        }
      }
    } else if (event.kind == 'session_deleted') {
      if (event.sessionId != null) {
        _purgeDirectorChatForSession(event.sessionId!);
      }
      if (event.sessionId == _activeStage?.session.id) {
        returnToStageLanding(deleted: true);
      }
    } else if (event.kind == 'restored') {
      unawaited(shell.refreshTasks());
      unawaited(loadSessions(openLatest: _activeStage != null));
    } else if (event.kind == 'stream_resync') {
      unawaited(shell.refreshTasks());
      if (_activeStage != null && !_isGenerating && !_switchingSession) {
        unawaited(refreshActiveStageIfOpen());
      }
    }
  }

  Future<void> loadSessions({bool openLatest = false}) async {
    final listToken = ++_sessionsRequestToken;
    _loading = true;
    _safeNotify();
    try {
      final list = await gateway.listSessions();
      if (_disposed || listToken != _sessionsRequestToken) return;
      _sessions = list;
      if (!openLatest && _activeStage?.session.snapshot?.sandbox == true) {
        return;
      }
      if (_sessions.isEmpty) {
        if (_activeStage != null ||
            _isGenerating ||
            _speakingPassageId != null) {
          returnToStageLanding();
        }
      } else if (openLatest) {
        await openSession(_sessions.first.id);
      } else if (_activeStage != null &&
          !_sessions.any((s) => s.id == _activeStage!.session.id)) {
        returnToStageLanding();
      }
    } catch (error) {
      if (!_disposed && listToken == _sessionsRequestToken) {
        shell.showNotice('加载剧目列表失败：$error');
      }
    } finally {
      if (!_disposed &&
          ((!_switchingSession && _loading) ||
              listToken == _sessionsRequestToken)) {
        if (!_switchingSession) _loading = false;
        _safeNotify();
      }
    }
  }

  Future<void> openSession(String sessionId) => _switchStage(
    () => gateway.loadSession(sessionId),
    '打开剧目失败',
    targetSessionId: sessionId,
  );

  void _applySwitchedStage(
    StageStateVm next, {
    required int epoch,
    required bool selectStage,
    required String? notice,
  }) {
    _stageSyncPending = false;
    _resyncingStageFuture = null;
    if (_storyError == _stageSyncPendingStoryError) {
      _storyError = null;
    }
    _setActiveStage(next, resetBridge: true);
    _syncedTaskRevision = shell.taskRevision;
    _syncEvolvingNodesFromTasks(shell.activeTasks, notify: false);
    if (next.session.snapshot?.sandbox != true) {
      ++_sessionsRequestToken;
      final idx = _sessions.indexWhere((s) => s.id == next.session.id);
      if (idx >= 0) {
        _sessions = [
          for (var i = 0; i < _sessions.length; i++)
            if (i == idx) next.session else _sessions[i],
        ];
      } else {
        _sessions = <SessionSummaryVm>[next.session, ..._sessions];
      }
    }
    if (_providersSynced) _missingChatModelHint = !_hasChatModel;
    if (selectStage) shell.selectDestination(VelaDestination.stage);
    if (notice != null) {
      shell.showNotice('$notice「${next.session.activeBranchName}」');
    }
    final listToken = ++_sessionsRequestToken;
    unawaited(
      gateway
          .listSessions()
          .then((refreshed) {
            if (!_disposed &&
                epoch == _sessionEpoch &&
                listToken == _sessionsRequestToken) {
              _sessions = refreshed;
              _safeNotify();
            }
          })
          .catchError((_) {}),
    );
  }

  Future<void> _switchStage(
    Future<StageStateVm> Function() load,
    String failure, {
    bool selectStage = false,
    String? notice,
    String? targetSessionId,
  }) async {
    if (_switchingSession || _disposed) return;
    _pseudoStreamNodeId = null;
    _switchingSession = true;
    if (_activeStage != null) _cardBridge.cancelPendingCalls();
    _cardBridge.story?.clear();
    _switchingTargetSessionId = targetSessionId;
    _pendingScenarioKvRefresh = false;
    final epoch = ++_sessionEpoch;
    _backfillingNodeIds.clear();
    _evolvingNodeIds.clear();
    _recentBackfillCompleted.clear();
    _isBatchBackfilling = false;
    _batchBackfillDone = 0;
    _batchBackfillTotal = 0;
    _lastTurnFailure = null;
    _replyVariants = ReplyVariantsVm.empty;
    _isSwitchingReplyVariant = false;
    _isMutatingPassage = false;
    _replyVariantsRequestToken += 1;
    _revisingBelief = false;
    _clearDirectorPreview(notify: false, discardRemote: true);
    _resetDirectorDeskRuntime();
    _sessionsRequestToken += 1;
    stopAudio();
    cancelAnnotation();
    _loading = true;
    _safeNotify();
    var switched = false;
    try {
      if (!await stopGenerating() || _disposed || epoch != _sessionEpoch) {
        return;
      }
      unawaited(shell.refreshTasks().catchError((_) {}));
      final next = await load();
      if (_disposed || epoch != _sessionEpoch) {
        if (selectStage) _closeSandbox(next.session);
        return;
      }
      _applySwitchedStage(
        next,
        epoch: epoch,
        selectStage: selectStage,
        notice: notice,
      );
      switched = true;
    } on StageSwitchedReloadFailure catch (reloadFailure) {
      if (!_disposed && epoch == _sessionEpoch && targetSessionId != null) {
        try {
          final recovered = await gateway.loadSession(targetSessionId);
          if (_disposed || epoch != _sessionEpoch) {
            if (selectStage) _closeSandbox(recovered.session);
            return;
          }
          _applySwitchedStage(
            recovered,
            epoch: epoch,
            selectStage: selectStage,
            notice: notice,
          );
          switched = true;
        } catch (_) {
          if (!_disposed &&
              epoch == _sessionEpoch &&
              _activeStage?.session.id == targetSessionId) {
            _stageSyncPending = true;
            _storyError = _stageSyncPendingStoryError;
            shell.showNotice(
              '已${reloadFailure.actionLabel}，但刷新舞台失败，请先重新同步后再继续：${formatVelariaError(reloadFailure.cause)}',
            );
          } else if (!_disposed && epoch == _sessionEpoch) {
            shell.showNotice(
              '$failure：${formatVelariaError(reloadFailure.cause)}',
            );
          }
        }
      } else if (!_disposed && epoch == _sessionEpoch) {
        shell.showNotice('$failure：${formatVelariaError(reloadFailure.cause)}');
      }
    } catch (error) {
      if (!_disposed && epoch == _sessionEpoch) {
        shell.showNotice('$failure：$error');
      }
    } finally {
      if (!_disposed && epoch == _sessionEpoch) {
        if (!switched &&
            !_stageSyncPending &&
            _activeStage != null &&
            _starMapLoading) {
          _starMapLoading = false;
          if (_policy.enableSilentHistorian) {
            unawaited(_refreshStarMap(_activeStage!.session.id));
          }
        }
        final shouldRefreshKv =
            switched && _pendingScenarioKvRefresh && _activeStage != null;
        _pendingScenarioKvRefresh = false;
        _switchingTargetSessionId = null;
        _loading = false;
        _switchingSession = false;
        if (_activeStage != null && _syncedTaskRevision != shell.taskRevision) {
          _syncedTaskRevision = shell.taskRevision;
          _syncEvolvingNodesFromTasks(shell.activeTasks, notify: false);
        }
        _safeNotify();
        if (shouldRefreshKv) {
          _scenarioKvRevision += 1;
          unawaited(
            _refreshWorldStateLightweight(
              _activeStage!.session.id,
              epoch,
              expectedSnapshotVersion: _stageSnapshotVersion,
              fallbackSyncMicro: true,
            ),
          );
        }
      }
    }
  }

  /// 独立试演控制器，不切换正式舞台，也不刷新正式剧目列表。
  List<String> _preserveAssetIds = const [];
  Future<void> startRehearsal(
    Scenario draft, {
    List<String> preserveAssetIds = const [],
  }) async {
    _preserveAssetIds = {...draft.assetIds, ...preserveAssetIds}.toList();
    final state = await gateway.createSession(
      inlineScenario: draft,
      sandbox: true,
    );
    if (_disposed) {
      await gateway.deleteSession(
        state.session.id,
        preserveAssetIds: _preserveAssetIds,
      );
      return;
    }
    _setActiveStage(state, resetBridge: true);
    _safeNotify();
  }

  Future<void>? _finishing;
  Future<void> finishRehearsal() =>
      _finishing ??= _finishRehearsal().whenComplete(() => _finishing = null);

  Future<void> _finishRehearsal() async {
    final session = _activeStage?.session;
    if (session == null || session.snapshot?.sandbox != true) return;
    cancelQueue();
    stopAudio();
    if (!await stopGenerating()) throw StateError("试演生成尚未停止");
    await gateway.deleteSession(
      session.id,
      preserveAssetIds: _preserveAssetIds,
    );
    if (!_disposed && _activeStage?.session.id == session.id) {
      returnToStageLanding(deleted: true);
    }
  }

  Future<void> startNewSession({
    String? characterId,
    String? scenarioId,
    Scenario? inlineScenario,
    bool sandbox = false,
    String? playerProfileId,
    PlayerOverrideMode playerOverrideMode = PlayerOverrideMode.scenarioPreset,
    String? styleId,
    String? worldId,
    int? openingIndex,
    String? playerName,
  }) => _switchStage(
    () =>
        scenarioId != null ||
            inlineScenario != null ||
            sandbox ||
            playerProfileId != null ||
            styleId != null
        ? gateway.createSession(
            scenarioId: scenarioId,
            inlineScenario: inlineScenario,
            sandbox: sandbox,
            protagonistCharacterId: characterId,
            openingIndex: openingIndex,
            playerProfileId: playerProfileId,
            playerOverrideMode: playerOverrideMode,
            playerCustomName: playerName,
            styleId: styleId,
          )
        : gateway.startSession(
            characterId: characterId!,
            worldId: worldId,
            openingIndex: openingIndex ?? 0,
            playerName: playerName,
          ),
    '开场失败',
    selectStage: true,
  );

  Future<void> renameSession(String sessionId, String title) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    try {
      final updated = await gateway.renameSession(sessionId, trimmed);
      if (_disposed) return;
      ++_sessionsRequestToken;
      _sessions = _sessions
          .map((s) => s.id == sessionId ? updated : s)
          .toList(growable: false);
      if (_activeStage?.session.id == sessionId) {
        _activeStage = _activeStage!.copyWith(session: updated);
      }
      shell.showNotice('已重命名剧目为「${updated.title}」');
      _safeNotify();
    } catch (error) {
      if (!_disposed) shell.showNotice('重命名剧目失败：$error');
    }
  }

  Future<bool> deleteSession(String sessionId) async {
    final wasActive = _activeStage?.session.id == sessionId;
    try {
      if (wasActive && !await stopGenerating()) return false;
      await gateway.deleteSession(sessionId);
      if (_disposed) return true;
      ++_sessionsRequestToken;
      if (wasActive && _activeStage?.session.id == sessionId) {
        returnToStageLanding(deleted: true);
      }
      _purgeDirectorChatForSession(sessionId);
      _sessions = _sessions
          .where((s) => s.id != sessionId)
          .toList(growable: false);
      shell.showNotice('已删除剧目');
      _safeNotify();
      return true;
    } catch (error) {
      if (!_disposed) shell.showNotice('删除剧目失败：$error');
      return false;
    }
  }

  /// 离开当前剧目返回开场页。
  void leaveStage() => returnToStageLanding();

  void _closeSandbox([SessionSummaryVm? session]) {
    final current = (session ?? _activeStage?.session)?.snapshot;
    if (current != null && current.sandbox) {
      unawaited(
        gateway
            .deleteSession(current.id, preserveAssetIds: _preserveAssetIds)
            .catchError((Object e) {
              if (!_disposed) shell.showNotice('关闭试演失败：$e');
            }),
      );
    }
  }

  void returnToStageLanding({bool deleted = false}) {
    stopAudio();
    cancelAnnotation();
    _clearDirectorPreview(discardRemote: true);
    _resetDirectorDeskRuntime();
    stopGenerating();
    _starMapSliceDebounce?.cancel();
    _starMapSliceDebounce = null;
    _backfillingNodeIds.clear();
    _evolvingNodeIds.clear();
    _recentBackfillCompleted.clear();
    _isBatchBackfilling = false;
    _batchBackfillDone = 0;
    _batchBackfillTotal = 0;
    _lastTurnFailure = null;
    _replyVariants = ReplyVariantsVm.empty;
    _isSwitchingReplyVariant = false;
    _isMutatingPassage = false;
    _replyVariantsRequestToken += 1;
    _sessionEpoch += 1;
    _stageSnapshotVersion += 1;
    _sessionsRequestToken += 1;
    _generationToken += 1;
    _starMapRequestToken += 1;
    _backstageRefreshToken += 1;
    _switchingSession = false;
    _isRegenerating = false;
    _loading = false;
    _starMapLoading = false;
    _starMapError = null;
    _starMapFloorSlice = null;
    _committedStarMapFloorSlice = null;
    _starMapHeadMaxFloor = 1;
    _pendingUserMessage = null;
    if (!deleted) _closeSandbox();
    _pseudoStreamNodeId = null;
    _activeStage = null;
    _immersiveOverride = null;
    _storyError = null;
    _selectedStarNodeId = null;
    _starMapViewerEntityId = null;
    _committedStarMapViewerEntityId = null;
    _revisingBelief = false;
    _scenarioKvRevision = 0;
    _worldStateRefreshToken += 1;
    _pendingLocalScenarioKvEchoes = 0;
    _pendingScenarioKvRefresh = false;
    _switchingTargetSessionId = null;
    _cardBridge.resetForSession();
    _safeNotify();
  }

  void _pruneSelectedStarNode(
    StarMapProjectionVm map, {
    required bool strict,
  }) {
    final selectedId = _selectedStarNodeId;
    if (selectedId == null) return;
    if (map.nodes.isEmpty) {
      _selectedStarNodeId = null;
      return;
    }
    final selected = map.nodes.where((n) => n.id == selectedId).firstOrNull;
    if (selected == null || (strict && !selected.isKnownToActor)) {
      _selectedStarNodeId = null;
    }
  }

  void _setActiveStage(
    StageStateVm state, {
    required bool resetBridge,
    bool refreshBackstage = true,
    bool preserveBackstage = false,
    bool? refreshVariants,
  }) {
    _stageSnapshotVersion += 1;
    final prev = _activeStage;
    if (prev?.session.id != state.session.id) {
      _immersiveOverride = null;
      _closeSandbox();
    }
    if (prev != null &&
        (prev.session.id != state.session.id ||
            prev.activeBranchId != state.activeBranchId ||
            prev.epistemicStrict != state.epistemicStrict ||
            prev.directorMode != state.directorMode ||
            !state.enableDirector ||
            !state.directorPreview)) {
      _clearDirectorPreview(
        discardRemote: true,
        notice:
            prev.session.id == state.session.id &&
                prev.activeBranchId != state.activeBranchId
            ? '分支已切换，原导演预审已清除'
            : null,
      );
    }
    final canReuseBackstage =
        preserveBackstage &&
        !resetBridge &&
        prev != null &&
        prev.session.id == state.session.id &&
        prev.epistemicStrict == state.epistemicStrict;
    final reusedPrevMap =
        canReuseBackstage &&
        state.starMap.nodes.isEmpty &&
        prev.starMap.nodes.isNotEmpty;
    var effective = state;
    if (effective.epistemicStrict &&
        effective.passages.any((p) => p.directorBrief?.fromOmniscient == true)) {
      effective = effective.copyWith(
        passages: [
          for (final p in effective.passages)
            p.directorBrief?.fromOmniscient == true
                ? p.copyWith(
                    clearDirectorBrief: true,
                    cards: const <PassageCardVm>[],
                  )
                : p,
        ],
      );
    }
    if (canReuseBackstage) {
      final reusedMap = reusedPrevMap ? prev.starMap : state.starMap;
      final reusedRecall =
          state.recallXRay.candidates.isEmpty &&
              prev.recallXRay.candidates.isNotEmpty
          ? prev.recallXRay
          : state.recallXRay;
      if (!identical(reusedMap, state.starMap) ||
          !identical(reusedRecall, state.recallXRay)) {
        effective = state.copyWith(
          starMap: reusedMap,
          recallXRay: reusedRecall,
        );
      }
    }
    _activeStage = effective;
    if (!canReuseBackstage || effective.epistemicStrict) {
      _starMapViewerEntityId = null;
      _committedStarMapViewerEntityId = null;
    } else if (_starMapViewerEntityId != null &&
        effective.starMap.nodes.isNotEmpty &&
        !effective.starMap.viewerLensCandidates.any(
          (c) => c.id == _starMapViewerEntityId,
        )) {
      _starMapViewerEntityId = null;
      _committedStarMapViewerEntityId = null;
    }
    if (!canReuseBackstage) {
      _selectedStarNodeId = null;
      _committedStarMapFloorSlice = null;
    }
    if (refreshBackstage || !canReuseBackstage) {
      _starMapSliceDebounce?.cancel();
      _starMapSliceDebounce = null;
      _starMapFloorSlice = null;
      _starMapRequestToken += 1;
      _backstageRefreshToken += 1;
      _starMapLoading = false;
      _starMapError = null;
    }
    final mapMax = effective.starMap.maxFloor > 0
        ? effective.starMap.maxFloor
        : 1;
    if (!canReuseBackstage) {
      if (effective.starMap.nodes.isNotEmpty) {
        _starMapHeadMaxFloor = mapMax;
      } else {
        final passageMax = effective.passages.isEmpty
            ? 1
            : effective.passages.last.floor;
        _starMapHeadMaxFloor = passageMax > mapMax ? passageMax : mapMax;
      }
    } else if (!reusedPrevMap && effective.starMap.nodes.isNotEmpty) {
      // 只有真实最新投影落地时才更新 headMaxFloor，绝不用历史切片的复用旧图缩窄上限
      _committedStarMapFloorSlice = null;
      _starMapHeadMaxFloor = mapMax;
    }
    _activeRecallWave = effective.recallXRay.toRecallWave();
    _pruneSelectedStarNode(
      effective.starMap,
      strict: effective.epistemicStrict,
    );
    if (resetBridge) {
      _lastSafeMode = gateway.safeMode;
      _storyError = null;
      _lastTurnFailure = null;
      _scenarioKvRevision = 0;
      _worldStateRefreshToken += 1;
      _pendingLocalScenarioKvEchoes = 0;
      final microState = _microStateWithKvRevision(effective);
      _activeStage = effective.copyWith(microFrontendState: microState);
      _cardBridge.resetForSession(
        sessionId: effective.session.id,
        initialState: microState,
      );
      if (immersiveActive) _cardBridge.setPresentation('immersive');
    } else {
      final timelineRolledBack =
          prev != null &&
          prev.session.id == effective.session.id &&
          (prev.activeBranchId != effective.activeBranchId ||
              effective.passages.length < prev.passages.length ||
              (prev.passages.isNotEmpty &&
                  effective.passages[prev.passages.length - 1].id !=
                      prev.passages.last.id));
      if (timelineRolledBack) {
        _cardBridge.cancelPendingCalls('会话分支已切换，操作已取消');
      }
      final microState = _microStateWithKvRevision(effective);
      _activeStage = effective.copyWith(microFrontendState: microState);
      _cardBridge.updateState(microState);
    }
    final directorContextChanged =
        prev == null ||
        prev.session.id != state.session.id ||
        prev.activeBranchId != state.activeBranchId ||
        prev.epistemicStrict != state.epistemicStrict ||
        prev.directorMode != state.directorMode ||
        prev.enableDirector != state.enableDirector;
    if (directorContextChanged) {
      _invalidateDirectorContext(
        loading: _policy.enableDirector && state.enableDirector,
      );
    } else if (!_policy.enableDirector || !state.enableDirector) {
      _invalidateDirectorContext();
    }
    if (refreshBackstage) {
      if (_policy.enableSilentHistorian) {
        unawaited(
          _refreshStarMapInBackground(
            effective.session.id,
            _sessionEpoch,
            strict: effective.epistemicStrict,
            maxDepth: null,
            viewerEntityId: effective.epistemicStrict
                ? null
                : _starMapViewerEntityId,
          ),
        );
      }
      if (_policy.showRecallXRay) {
        unawaited(
          _refreshRecallInBackground(
            effective.session.id,
            _sessionEpoch,
            strict: effective.epistemicStrict,
          ),
        );
      }
    }
    if (_policy.enableDirector &&
        effective.enableDirector &&
        (refreshBackstage || directorContextChanged)) {
      final silent = !directorContextChanged && _directorState != null;
      unawaited(refreshDirectorState(silent: silent));
    }
    final shouldRefreshVariants = refreshVariants ?? refreshBackstage;
    if (shouldRefreshVariants) {
      final lastPassage = effective.passages.lastOrNull;
      if (lastPassage == null || lastPassage.isUser) {
        _replyVariantsRequestToken += 1;
        _replyVariants = ReplyVariantsVm.empty;
      } else {
        if (_replyVariants.activeNodeId != lastPassage.id) {
          _replyVariants = ReplyVariantsVm.empty;
        }
        unawaited(
          _refreshReplyVariants(
            effective.session.id,
            _sessionEpoch,
            branchId: effective.activeBranchId,
            lastPassageId: lastPassage.id,
          ),
        );
      }
    }
  }

  Future<void> _refreshReplyVariants(
    String sid,
    int epoch, {
    required String branchId,
    required String? lastPassageId,
  }) async {
    final token = ++_replyVariantsRequestToken;
    if (_disposed || !_ownsSession(sid, epoch)) return;
    if (lastPassageId == null) {
      if (_replyVariants.variants.isNotEmpty ||
          _replyVariants.activeNodeId != null) {
        _replyVariants = ReplyVariantsVm.empty;
        _safeNotify();
      }
      return;
    }
    try {
      final variants = await gateway.listReplyVariants(sid);
      if (_disposed ||
          token != _replyVariantsRequestToken ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId ||
          _activeStage?.passages.lastOrNull?.id != lastPassageId) {
        return;
      }
      _replyVariants = variants;
      _safeNotify();
    } catch (_) {
      if (!_disposed &&
          token == _replyVariantsRequestToken &&
          _ownsSession(sid, epoch) &&
          _activeStage?.activeBranchId == branchId &&
          _activeStage?.passages.lastOrNull?.id == lastPassageId &&
          _replyVariants.activeNodeId != lastPassageId) {
        _replyVariants = ReplyVariantsVm.empty;
        _safeNotify();
      }
    }
  }

  /// 主动刷新当前会话末楼的同父兄弟回复候选列表。
  Future<void> refreshReplyVariants() async {
    final stage = _activeStage;
    if (_disposed || stage == null || _switchingSession) return;
    final last = stage.passages.lastOrNull;
    if (last == null || last.isUser) {
      _replyVariantsRequestToken += 1;
      if (_replyVariants.variants.isNotEmpty ||
          _replyVariants.activeNodeId != null) {
        _replyVariants = ReplyVariantsVm.empty;
        _safeNotify();
      }
      return;
    }
    await _refreshReplyVariants(
      stage.session.id,
      _sessionEpoch,
      branchId: stage.activeBranchId,
      lastPassageId: last.id,
    );
  }

  static const String _stageSyncPendingStoryError =
      '舞台状态已切换但刷新失败，请先重新同步后再继续';

  void _refreshSessionsListInBackground(String sid, int epoch) {
    final listToken = ++_sessionsRequestToken;
    unawaited(
      gateway
          .listSessions()
          .then((refreshed) {
            if (!_disposed &&
                _ownsSession(sid, epoch) &&
                listToken == _sessionsRequestToken) {
              _sessions = refreshed;
              _safeNotify();
            }
          })
          .catchError((_) {}),
    );
  }

  /// 在后端已提交版本切换但舞台刷新失败后，重新拉取当前会话快照并恢复前后端一致。
  Future<bool> resyncActiveStage({bool silentSuccess = false}) {
    final inFlight = _resyncingStageFuture;
    if (inFlight != null) return inFlight;
    final stage = _activeStage;
    if (_disposed || stage == null || _switchingSession) {
      return Future<bool>.value(false);
    }
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    late final Future<bool> job;
    job = () async {
      try {
        final fresh = await gateway.loadSession(sid);
        if (_disposed ||
            !_ownsSession(sid, epoch) ||
            _activeStage?.activeBranchId != branchId) {
          return false;
        }
        _stageSyncPending = false;
        if (_storyError == _stageSyncPendingStoryError) {
          _storyError = null;
        }
        final branchChanged = fresh.activeBranchId != branchId;
        if (branchChanged) {
          _setActiveStage(
            fresh,
            resetBridge: true,
            refreshBackstage: true,
            preserveBackstage: false,
            refreshVariants: false,
          );
          if (fresh.session.snapshot?.sandbox != true) {
            final idx = _sessions.indexWhere((s) => s.id == fresh.session.id);
            if (idx >= 0) {
              _sessions = [
                for (var i = 0; i < _sessions.length; i++)
                  if (i == idx) fresh.session else _sessions[i],
              ];
            }
          }
        } else {
          _applySameSessionSnapshot(
            fresh,
            toggleEpoch: toggleEpoch,
            refreshBackstage: true,
            preserveBackstage: true,
            refreshVariants: false,
          );
        }
        await _refreshReplyVariants(
          sid,
          epoch,
          branchId: fresh.activeBranchId,
          lastPassageId: fresh.passages.lastOrNull?.id,
        );
        _refreshSessionsListInBackground(sid, epoch);
        if (!silentSuccess && !_disposed && _ownsSession(sid, epoch)) {
          shell.showNotice('已重新同步至最新舞台内容，请确认后再继续');
        }
        _safeNotify();
        return true;
      } catch (error) {
        if (!_disposed &&
            _ownsSession(sid, epoch) &&
            _activeStage?.activeBranchId == branchId) {
          shell.showNotice('重新同步舞台失败：${formatVelariaError(error)}');
          _safeNotify();
        }
        return false;
      } finally {
        if (identical(_resyncingStageFuture, job)) {
          _resyncingStageFuture = null;
        }
      }
    }();
    _resyncingStageFuture = job;
    return job;
  }

  /// 切换当前会话末楼至指定的同父兄弟回复版本，并同步刷新正文、世界投影、导演态与微前端桥快照。
  Future<bool> selectReplyVariant(String nodeId) async {
    final stage = _activeStage;
    if (_disposed || stage == null || _switchingSession) return false;
    if (_isGenerating) {
      shell.showNotice('正在演绎中，暂不能切换回复版本');
      return false;
    }
    if (isAnyBackfillRunning) {
      shell.showNotice('史官补抽中，暂不能切换回复版本');
      return false;
    }
    if (isPreviewLoading) {
      shell.showNotice('导演正在准备台本，请稍候再切换回复版本');
      return false;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍候');
      return false;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍候');
      return false;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      return false;
    }
    final targetId = nodeId.trim();
    if (targetId.isEmpty || stage.passages.lastOrNull?.id == targetId) {
      return false;
    }
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    _clearInstantCue(notify: false);
    _lastTurnFailure = null;
    _storyError = null;
    _pseudoStreamNodeId = null;
    stopAudio();
    cancelAnnotation();
    _isSwitchingReplyVariant = true;
    _safeNotify();
    try {
      final next = await gateway.selectReplyVariant(sid, targetId);
      if (_disposed ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId) {
        return false;
      }
      _clearDirectorPreview(notify: false, discardRemote: true);
      _stageSyncPending = false;
      _applySameSessionSnapshot(
        next,
        toggleEpoch: toggleEpoch,
        refreshBackstage: true,
        preserveBackstage: true,
        refreshVariants: false,
      );
      await _refreshReplyVariants(
        sid,
        epoch,
        branchId: next.activeBranchId,
        lastPassageId: next.passages.lastOrNull?.id,
      );
      _refreshSessionsListInBackground(sid, epoch);
      return true;
    } on ReplyVariantSwitchedReloadFailure catch (reloadFailure) {
      if (_disposed ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId) {
        return false;
      }
      _clearDirectorPreview(notify: false, discardRemote: true);
      try {
        final recovered = await gateway.loadSession(sid);
        if (_disposed ||
            !_ownsSession(sid, epoch) ||
            _activeStage?.activeBranchId != branchId) {
          return false;
        }
        _stageSyncPending = false;
        _applySameSessionSnapshot(
          recovered,
          toggleEpoch: toggleEpoch,
          refreshBackstage: true,
          preserveBackstage: true,
          refreshVariants: false,
        );
        await _refreshReplyVariants(
          sid,
          epoch,
          branchId: recovered.activeBranchId,
          lastPassageId: recovered.passages.lastOrNull?.id,
        );
        _refreshSessionsListInBackground(sid, epoch);
        return true;
      } catch (_) {
        if (!_disposed &&
            _ownsSession(sid, epoch) &&
            _activeStage?.activeBranchId == branchId) {
          _stageSyncPending = true;
          _storyError = _stageSyncPendingStoryError;
          shell.showNotice(
            '已切换回复版本，但刷新舞台失败，请先重新同步后再继续：${formatVelariaError(reloadFailure.cause)}',
          );
        }
        return false;
      }
    } catch (error) {
      if (!_disposed && _ownsSession(sid, epoch)) {
        shell.showNotice('切换回复版本失败：${formatVelariaError(error)}');
      }
      return false;
    } finally {
      if (!_disposed && epoch == _sessionEpoch) {
        _isSwitchingReplyVariant = false;
        _safeNotify();
      }
    }
  }

  /// 按方向步进切换末楼候选版本（`-1` 上一版 / `+1` 下一版）。
  Future<bool> stepReplyVariant(int delta) async {
    if (delta == 0) return false;
    final stage = _activeStage;
    if (_disposed || stage == null || _switchingSession) return false;
    if (_isGenerating) {
      shell.showNotice('正在演绎中，暂不能切换回复版本');
      return false;
    }
    if (isAnyBackfillRunning) {
      shell.showNotice('史官补抽中，暂不能切换回复版本');
      return false;
    }
    if (isPreviewLoading) {
      shell.showNotice('导演正在准备台本，请稍候再切换回复版本');
      return false;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍候');
      return false;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍候');
      return false;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      return false;
    }
    final variants = _replyVariants;
    final lastId = stage.passages.lastOrNull?.id;
    if (lastId == null ||
        variants.activeNodeId != lastId ||
        variants.variants.length <= 1) {
      return false;
    }
    final nextIndex = variants.safeActiveIndex + delta;
    if (nextIndex < 0 || nextIndex >= variants.variants.length) {
      return false;
    }
    return selectReplyVariant(variants.variants[nextIndex].nodeId);
  }

  /// 同会话异步返回完整 `StageStateVm` 时的视角代次守卫：
  /// 若期间发生过视角切换且返回快照视角与当前不符，绝不翻回旧视角，保留当前视角与幕后数据并按需以最新配置重拉。
  void _applySameSessionSnapshot(
    StageStateVm next, {
    required int toggleEpoch,
    bool refreshBackstage = true,
    bool preserveBackstage = false,
    bool? refreshVariants,
  }) {
    final cur = _activeStage;
    if (cur != null &&
        cur.session.id == next.session.id &&
        (toggleEpoch != _toggleEpoch || _pendingToggleUpdates > 0) &&
        next.epistemicStrict != cur.epistemicStrict) {
      final guarded = next.copyWith(
        epistemicStrict: cur.epistemicStrict,
        entities: cur.entities,
        claims: cur.claims,
        threads: cur.threads,
        starMap: cur.starMap,
        recallXRay: cur.recallXRay,
      );
      _setActiveStage(
        guarded,
        resetBridge: false,
        refreshBackstage: refreshBackstage,
        preserveBackstage: true,
        refreshVariants: refreshVariants,
      );
      if (_pendingToggleUpdates == 0) {
        unawaited(refreshActiveStageIfOpen());
      }
      return;
    }
    _setActiveStage(
      next,
      resetBridge: false,
      refreshBackstage: refreshBackstage,
      preserveBackstage: preserveBackstage,
      refreshVariants: refreshVariants,
    );
  }

  Future<void> refreshActiveStageIfOpen() async {
    final stage = _activeStage;
    if (stage == null || _pendingToggleUpdates > 0) return;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final snapshotVersion = _stageSnapshotVersion;
    try {
      final fresh = await gateway.loadSession(sid);
      if (!_ownsSession(sid, epoch) ||
          _pendingToggleUpdates > 0 ||
          snapshotVersion != _stageSnapshotVersion) {
        return;
      }
      _stageSyncPending = false;
      if (_storyError == _stageSyncPendingStoryError) {
        _storyError = null;
      }
      _setActiveStage(fresh, resetBridge: false, preserveBackstage: true);
      _safeNotify();
    } catch (_) {}
  }

  Future<SendMessageOutcome> _runGeneration({
    required String taskDetail,
    required DirectorPreviewActionKind action,
    required StageTurnFailureOrigin failureOrigin,
    String? pendingUserMessage,
    String? retryOutcomeBrief,
    String? retryGuidance,
    bool retryPendingUser = false,
    bool isRegenerating = false,
    bool skipReply = false,
    bool hasPreStateMutation = false,
    bool hasScenarioKvPatch = false,
    Completer<void>? onAccepted,
    String? revertedNotice,
    required Future<StageStateVm> Function(
      String sessionId,
      StageStreamCallback onStream,
    )
    invoke,
  }) async {
    final stage = _activeStage;
    if (isAnyBackfillRunning) {
      shell.showNotice('史官补抽中，请稍后再发送');
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('史官补抽中，请稍后再发送'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍候');
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('正在切换回复版本，请稍候'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍候');
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('正在更新正文，请稍候'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('回复版本已切换但舞台尚未同步，请稍候'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (stage == null || _isGenerating || isSwitchingSession) {
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(
          StateError(
            _isGenerating
                ? '正在演绎中，请稍候'
                : (isSwitchingSession ? '正在切换会话' : '暂无活跃会话'),
          ),
        );
      }
      return SendMessageOutcome.cancelledOrStale;
    }

    final sessionId = stage.session.id;
    final branchId = stage.activeBranchId;
    final queueKey = _queueKey!;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    final snapshotVersionAtStart = _stageSnapshotVersion;
    final token = ++_generationToken;
    _stoppedByUserToken = null;
    if (hasScenarioKvPatch) {
      _beginLocalScenarioKvWrite();
    }

    _stopLock?.cancel();
    if (pendingUserMessage != null) {
      _stopLock = Timer(const Duration(milliseconds: 700), _safeNotify);
    }
    _pseudoStreamNodeId = null;
    _storyError = null;
    _lastTurnFailure = null;
    _isGenerating = true;
    _isRegenerating = isRegenerating;
    _pendingUserMessage = pendingUserMessage;
    _streamingContent = '';
    _streamingThinking = '';
    _streamingToolStatus = null;
    shell.upsertTask(
      VelaRailTaskItem(
        id: 'task_stage_gen',
        sessionId: sessionId,
        title: '正在演绎…',
        kind: VelaIslandKind.generating,
        detail: taskDetail,
      ),
    );
    _safeNotify();

    var outcome = SendMessageOutcome.cancelledOrStale;
    var receivedAnyToken = false;
    var streamUserReverted = false;
    var didAccept = false;
    var skipReplyRefreshFailed = false;
    String? finishedPseudoNode;
    FinishReasonKind? reason;

    void markAccepted() {
      if (didAccept) return;
      didAccept = true;
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.complete();
      }
      if (!_ownsSession(sessionId, epoch)) return;
      if (hasScenarioKvPatch) {
        _scenarioKvRevision += 1;
      }
      if (!skipReply && (hasPreStateMutation || hasScenarioKvPatch)) {
        unawaited(
          _refreshWorldStateLightweight(
            sessionId,
            epoch,
            expectedSnapshotVersion: snapshotVersionAtStart,
            fallbackSyncMicro: hasScenarioKvPatch,
          ),
        );
      }
    }

    try {
      final next = await invoke(sessionId, ({
        String? pseudoStreamNodeId,
        String? delta,
        bool resetDraft = false,
        String? thinkingDelta,
        String? toolStatus,
        FinishReasonKind? finishReason,
        bool userReverted = false,
        bool accepted = false,
      }) {
        if (accepted) {
          markAccepted();
        }
        if (userReverted) {
          streamUserReverted = true;
        }
        if (token != _generationToken || !_ownsSession(sessionId, epoch)) {
          return;
        }
        if (resetDraft) {
          _cardBridge.story?.resetDraft();
          _pacer.reset();
          _streamingContent = '';
          _streamingThinking = '';
          _streamingToolStatus = null;
          reason = null;
        }
        finishedPseudoNode = pseudoStreamNodeId ?? finishedPseudoNode;
        reason = finishReason ?? reason;
        if (delta != null && delta.isNotEmpty) {
          if (shell.appearance.reduceMotion) {
            _pacer.flush();
            _streamingContent += delta;
          } else {
            _pacer.add(delta);
          }
          receivedAnyToken = true;
        }
        if (thinkingDelta != null && thinkingDelta.isNotEmpty) {
          _streamingThinking += thinkingDelta;
          receivedAnyToken = true;
        }
        if (toolStatus != null && toolStatus.isNotEmpty) {
          _streamingToolStatus = toolStatus;
        }
        _safeNotify();
      });
      markAccepted();
      if (isRegenerating && onAccepted != null) {
        // 同步返回的网关也须先交付受理回执，随后替换末楼会取消旧时间线的请求。
        await Future<void>.delayed(Duration.zero);
      }

      final stoppedByUser = _stoppedByUserToken == token;
      if (streamUserReverted &&
          pendingUserMessage != null &&
          (token == _generationToken || stoppedByUser) &&
          _ownsSession(sessionId, epoch)) {
        if (stoppedByUser) _stoppedByUserToken = null;
        _pendingUserMessage = null;
        _missingChatModelHint = false;
        _pacer.reset();
        _streamingContent = '';
        _streamingThinking = '';
        _streamingToolStatus = null;
        _applySameSessionSnapshot(
          next,
          toggleEpoch: toggleEpoch,
          preserveBackstage: true,
        );
        if (revertedNotice != null) {
          shell.showNotice(revertedNotice);
        }
        outcome = SendMessageOutcome.reverted;
        _safeNotify();
        return outcome;
      }

      if (token != _generationToken || !_ownsSession(sessionId, epoch)) {
        return SendMessageOutcome.cancelledOrStale;
      }
      _pacer.flush();
      _pendingUserMessage = null;
      _missingChatModelHint = false;
      _pacer.reset();
      _streamingContent = '';
      _streamingThinking = '';
      _streamingToolStatus = null;
      if (finishedPseudoNode != null &&
          next.passages.lastOrNull?.id == finishedPseudoNode) {
        _pseudoStreamNodeId = finishedPseudoNode;
      }
      _clearInstantCue(notify: false);
      _applySameSessionSnapshot(
        next,
        toggleEpoch: toggleEpoch,
        preserveBackstage: true,
        refreshVariants: false,
      );
      if (_pseudoStreamNodeId != null) _safeNotify();
      outcome = reason == null || reason == FinishReasonKind.stop
          ? SendMessageOutcome.sent
          : SendMessageOutcome.cancelledOrStale;
      final lastPassage = next.passages.lastOrNull;
      if (lastPassage == null || lastPassage.isUser) {
        _replyVariantsRequestToken += 1;
        _replyVariants = ReplyVariantsVm.empty;
      } else {
        await _refreshReplyVariants(
          sessionId,
          epoch,
          branchId: next.activeBranchId,
          lastPassageId: lastPassage.id,
        );
      }
      try {
        final listToken = ++_sessionsRequestToken;
        final refreshed = await gateway.listSessions();
        if (_ownsSession(sessionId, epoch) &&
            token == _generationToken &&
            listToken == _sessionsRequestToken) {
          _sessions = refreshed;
        }
      } catch (_) {}
    } catch (error) {
      if (!didAccept && error is! AcceptedMessageFailure) {
        if (hasScenarioKvPatch) {
          _cancelLocalScenarioKvWrite(sessionId, epoch);
        }
        if (onAccepted != null && !onAccepted.isCompleted) {
          onAccepted.completeError(error);
        }
      } else {
        markAccepted();
      }
      final isReverted =
          streamUserReverted ||
          (error is AcceptedMessageFailure && error.userReverted);
      final stoppedByUser = _stoppedByUserToken == token;
      final apiErr = extractApiError(error);
      final formattedError = formatVelariaError(error);
      final isCancelledError =
          stoppedByUser || apiErr?.code == 'job.cancelled';
      final isPreviewStale =
          apiErr?.code == 'director.preview_stale' ||
          error.toString().contains('director.preview_stale');
      final isModelMissing =
          apiErr?.code == 'model.missing' ||
          error.toString().contains('model.missing');

      void recordFailure({required bool reverted}) {
        if (isCancelledError || isPreviewStale) return;
        if (isModelMissing) {
          _missingChatModelHint = true;
        }
        _lastTurnFailure = StageTurnFailure(
          sessionId: sessionId,
          branchId: _activeStage?.activeBranchId ?? branchId,
          summary: formattedError,
          action: action,
          origin: failureOrigin,
          apiError: apiErr,
          content: pendingUserMessage,
          outcomeBrief: retryOutcomeBrief,
          guidance: retryGuidance,
          retryPendingUser: retryPendingUser,
          userReverted: reverted,
        );
      }

      if (isReverted &&
          pendingUserMessage != null &&
          (token == _generationToken || stoppedByUser) &&
          _ownsSession(sessionId, epoch)) {
        await refreshActiveStageIfOpen();
        if ((token != _generationToken && _stoppedByUserToken != token) ||
            !_ownsSession(sessionId, epoch)) {
          return SendMessageOutcome.cancelledOrStale;
        }
        if (stoppedByUser) _stoppedByUserToken = null;
        recordFailure(reverted: true);
        if (revertedNotice != null) {
          shell.showNotice(revertedNotice);
        }
        outcome = SendMessageOutcome.reverted;
        return outcome;
      }
      if (token == _generationToken && _ownsSession(sessionId, epoch)) {
        if (skipReply && error is AcceptedMessageFailure) {
          skipReplyRefreshFailed = true;
          outcome = SendMessageOutcome.sent;
          shell.showNotice('行动已提交，请刷新视图');
          return outcome;
        }
        if (error is AcceptedMessageFailure || receivedAnyToken) {
          await refreshActiveStageIfOpen();
          if (token != _generationToken || !_ownsSession(sessionId, epoch)) {
            return SendMessageOutcome.cancelledOrStale;
          }
          if (pendingUserMessage != null) {
            recordFailure(reverted: false);
            shell.showNotice('消息已保存，回复失败 · $formattedError');
            return SendMessageOutcome.replyFailed;
          }
        }
        outcome = receivedAnyToken
            ? SendMessageOutcome.cancelledOrStale
            : SendMessageOutcome.failed;
        if (isPreviewStale) {
          _clearDirectorPreview(notify: true);
          shell.showNotice('导演预审已过期，请重新试戏或直接开拍');
        } else if (isModelMissing) {
          _missingChatModelHint = true;
          final msg = apiErr?.message.trim() ?? '';
          shell.showNotice(msg.isEmpty ? '尚未配置对话模型，请先前往设置配置。' : msg);
        } else if (apiErr?.code == 'provider.content_filter') {
          recordFailure(reverted: false);
          final msg = apiErr!.message.trim();
          shell.showNotice(msg.isEmpty ? '服务商的内容策略拦截了本次回应，未返回正文。' : msg);
        } else {
          recordFailure(reverted: false);
          shell.showNotice('生成未能完成：$formattedError');
        }
      }
    } finally {
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('行动提交已取消'));
      }
      if (token == _generationToken && !_disposed) {
        _isGenerating = false;
        _isRegenerating = false;
        _pendingUserMessage = null;
        _pacer.reset();
        _streamingContent = '';
        _streamingThinking = '';
        _streamingToolStatus = null;
        final succeeded = outcome == SendMessageOutcome.sent;
        if ((outcome == SendMessageOutcome.failed ||
                outcome == SendMessageOutcome.replyFailed ||
                outcome == SendMessageOutcome.reverted) &&
            _storyError == null) {
          _storyError = outcome == SendMessageOutcome.reverted
              ? '回复未完成，本次发送已撤销'
              : '生成未能完成，请稍后重试';
        }
        if (!succeeded) _holdQueue(queueKey);
        shell.completeTask(
          'task_stage_gen',
          completionMessage: (succeeded && !skipReplyRefreshFailed)
              ? '演绎已完成'
              : null,
          silent: !succeeded || skipReplyRefreshFailed,
        );
        if (succeeded && queued?.held == false) {
          unawaited(_deliverQueue(queueKey, epoch));
        }
        _safeNotify();
      }
    }
    return outcome;
  }

  Future<bool>? _clearDirectorPreview({
    bool notify = false,
    bool discardRemote = false,
    String? notice,
  }) {
    final prev = _pendingDirectorPreview;
    _directorPreviewToken += 1;
    _pendingDirectorPreview = null;
    if (prev != null &&
        prev.source == DirectorPreviewSource.queue &&
        prev.content != null) {
      _restoreQueuedItem(
        (prev.sessionId, prev.branchId),
        prev.content!,
        prev.outcomeBrief,
      );
    }
    Future<bool>? pendingDiscard;
    if (prev != null && discardRemote) {
      // 加载中（含「换一版」在途）传 previewId: null 按会话取消在途请求，避免拿旧 previewId 匹配失败。
      pendingDiscard = gateway
          .discardDirectorPreview(
            prev.sessionId,
            previewId: prev.isLoading ? null : prev.result?.previewId,
          )
          .catchError((_) => false);
      unawaited(pendingDiscard);
    }
    if (prev != null && notice != null && !_disposed) {
      shell.showNotice(notice);
    }
    if (prev != null && notify) {
      _safeNotify();
    }
    return pendingDiscard;
  }

  Future<void> requestDirectorPreview({
    required DirectorPreviewActionKind action,
    String? content,
    String? outcomeBrief,
    String? guidance,
    sdk.CognitivePatch? prePatch,
    bool retryPendingUser = false,
    String? avoidSummary,
    DirectorPreviewSource source = DirectorPreviewSource.externalAction,
    bool preservePreviousQueue = false,
    bool preserveResultOnFailure = false,
  }) async {
    final stage = _activeStage;
    if (isAnyBackfillRunning) {
      shell.showNotice('史官补抽中，请稍后再发送');
      return;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍候');
      return;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍候');
      return;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      return;
    }
    if (stage == null ||
        _switchingSession ||
        _isGenerating ||
        isPreviewLoading) {
      return;
    }
    final prev = _pendingDirectorPreview;
    final keptResult = preserveResultOnFailure ? prev?.result : null;
    if (prev != null) {
      if (!preserveResultOnFailure && prev.result != null) {
        unawaited(
          gateway
              .discardDirectorPreview(
                prev.sessionId,
                previewId: prev.result!.previewId,
              )
              .catchError((_) => false),
        );
      }
      if (!preservePreviousQueue &&
          prev.source == DirectorPreviewSource.queue &&
          prev.content != null) {
        _restoreQueuedItem(
          (prev.sessionId, prev.branchId),
          prev.content!,
          prev.outcomeBrief,
        );
      }
    }
    _lastTurnFailure = null;
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final epoch = _sessionEpoch;
    final token = ++_directorPreviewToken;
    final trimmedContent = content?.trim();
    final trimmedBrief = outcomeBrief?.trim();
    final trimmedGuidance = guidance?.trim();
    final normalizedContent =
        trimmedContent == null || trimmedContent.isEmpty
        ? null
        : trimmedContent;
    final normalizedBrief =
        trimmedBrief == null || trimmedBrief.isEmpty ? null : trimmedBrief;
    final normalizedGuidance =
        trimmedGuidance != null && trimmedGuidance.isNotEmpty
        ? trimmedGuidance
        : (action == DirectorPreviewActionKind.sendMessage
              ? normalizedBrief
              : null);
    _pendingDirectorPreview = PendingDirectorPreview(
      sessionId: sid,
      branchId: branchId,
      action: action,
      source: source,
      content: normalizedContent,
      outcomeBrief: normalizedBrief,
      guidance: normalizedGuidance,
      prePatch: prePatch,
      retryPendingUser: retryPendingUser,
      isLoading: true,
      result: keptResult,
      lastAvoidSummary: avoidSummary,
      previewInvalidated: keptResult != null
          ? (prev?.previewInvalidated ?? false)
          : false,
    );
    _safeNotify();
    try {
      final result = await gateway.previewDirector(
        sid,
        content: normalizedContent,
        guidance: normalizedGuidance,
        regenerate: action == DirectorPreviewActionKind.regenerateLast,
        retryPendingUser: retryPendingUser,
        avoidSummary: avoidSummary,
      );
      if (_disposed ||
          token != _directorPreviewToken ||
          !_ownsSession(sid, epoch) ||
          !isDirectorPreviewEnabled ||
          _activeStage?.activeBranchId != branchId) {
        unawaited(
          gateway
              .discardDirectorPreview(sid, previewId: result.previewId)
              .catchError((_) => false),
        );
        return;
      }
      _pendingDirectorPreview = _pendingDirectorPreview?.copyWith(
        isLoading: false,
        result: result,
        clearError: true,
        previewInvalidated: false,
      );
      _safeNotify();
    } catch (error) {
      if (_disposed ||
          token != _directorPreviewToken ||
          !_ownsSession(sid, epoch)) {
        return;
      }
      final formatted = formatVelariaError(error);
      final current = _pendingDirectorPreview;
      if (current != null) {
        _pendingDirectorPreview = current.copyWith(
          isLoading: false,
          errorMessage: formatted,
          lastAvoidSummary: avoidSummary ?? current.lastAvoidSummary,
          previewInvalidated: current.result != null,
        );
      }
      shell.showNotice('导演试戏预审失败：$formatted');
      _safeNotify();
    }
  }

  Future<void> rerollDirectorPreview({
    String? avoidSummary,
    String? contentOverride,
    String? outcomeBriefOverride,
    bool clearOutcomeBrief = false,
  }) async {
    final pending = _pendingDirectorPreview;
    if (pending == null || pending.isLoading) return;
    final effectiveContent = contentOverride ?? pending.content;
    final effectiveBrief = clearOutcomeBrief
        ? null
        : (outcomeBriefOverride ?? pending.outcomeBrief);
    final effectiveGuidance = clearOutcomeBrief
        ? (pending.action == DirectorPreviewActionKind.sendMessage
              ? null
              : pending.guidance)
        : (outcomeBriefOverride != null &&
                  pending.action == DirectorPreviewActionKind.sendMessage
              ? outcomeBriefOverride
              : pending.guidance);
    await requestDirectorPreview(
      action: pending.action,
      content: effectiveContent,
      outcomeBrief: effectiveBrief,
      guidance: effectiveGuidance,
      prePatch: pending.prePatch,
      retryPendingUser: pending.retryPendingUser,
      avoidSummary: avoidSummary,
      source: pending.source,
      preservePreviousQueue: true,
      preserveResultOnFailure: pending.result != null,
    );
  }

  Future<void> retryDirectorPreview() async {
    final pending = _pendingDirectorPreview;
    if (pending == null || pending.isLoading) return;
    await requestDirectorPreview(
      action: pending.action,
      content: pending.content,
      outcomeBrief: pending.outcomeBrief,
      guidance: pending.guidance,
      prePatch: pending.prePatch,
      retryPendingUser: pending.retryPendingUser,
      avoidSummary: pending.lastAvoidSummary,
      source: pending.source,
      preservePreviousQueue: true,
      preserveResultOnFailure: pending.result != null,
    );
  }

  Future<SendMessageOutcome> confirmDirectorPreview({
    sdk.DirectorBriefPatch? override,
  }) async {
    final pending = _pendingDirectorPreview;
    if (pending == null || pending.isLoading || pending.result == null) {
      return SendMessageOutcome.cancelledOrStale;
    }
    if (isAnyBackfillRunning) {
      shell.showNotice('史官补抽中，请稍后再发送');
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍候');
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍候');
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      return SendMessageOutcome.cancelledOrStale;
    }
    final stage = _activeStage;
    if (stage == null ||
        stage.session.id != pending.sessionId ||
        stage.activeBranchId != pending.branchId) {
      _clearDirectorPreview(
        notify: true,
        discardRemote: true,
        notice: '会话状态已变更，原导演预审已清除',
      );
      return SendMessageOutcome.cancelledOrStale;
    }
    final previewId = pending.previewInvalidated
        ? null
        : pending.result!.previewId;
    final effectiveOverride =
        override ??
        (pending.previewInvalidated
            ? sdk.DirectorBriefPatch(
                dramaticFocus: stage.directorMode == sdk.DirectorMode.stagehand
                    ? null
                    : pending.result!.brief.dramaticFocus,
                adjudication: pending.result!.brief.adjudication,
              )
            : null);
    _directorPreviewToken += 1;
    _pendingDirectorPreview = null;
    _safeNotify();
    final outcome = await switch (pending.action) {
      DirectorPreviewActionKind.sendMessage => _executeSendMessage(
        pending.content ?? '',
        outcomeBrief: pending.outcomeBrief,
        prePatch: pending.prePatch,
        directorPreviewId: previewId,
        directorBriefOverride: effectiveOverride,
        source: pending.source,
      ),
      DirectorPreviewActionKind.nextTurn => _executeNextTurn(
        directorPreviewId: previewId,
        directorBriefOverride: effectiveOverride,
        retryPendingUser: pending.retryPendingUser,
      ),
      DirectorPreviewActionKind.regenerateLast => _executeRegenerateLast(
        guidance: pending.guidance,
        directorPreviewId: previewId,
        directorBriefOverride: effectiveOverride,
      ),
    };
    if ((outcome == SendMessageOutcome.failed ||
            outcome == SendMessageOutcome.reverted) &&
        pending.action == DirectorPreviewActionKind.sendMessage &&
        pending.source == DirectorPreviewSource.queue &&
        pending.content != null &&
        !_disposed) {
      _restoreQueuedItem(
        (pending.sessionId, pending.branchId),
        pending.content!,
        pending.outcomeBrief,
      );
      _safeNotify();
    }
    return outcome;
  }

  Future<SendMessageOutcome> skipDirectorPreviewAndExecute({
    String? contentOverride,
    String? outcomeBriefOverride,
    bool clearOutcomeBrief = false,
  }) async {
    final pending = _pendingDirectorPreview;
    if (pending == null || pending.isLoading) {
      return SendMessageOutcome.cancelledOrStale;
    }
    if (isAnyBackfillRunning) {
      shell.showNotice('史官补抽中，请稍后再发送');
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍候');
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍候');
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      return SendMessageOutcome.cancelledOrStale;
    }
    final stage = _activeStage;
    if (stage == null ||
        stage.session.id != pending.sessionId ||
        stage.activeBranchId != pending.branchId) {
      _clearDirectorPreview(
        notify: true,
        discardRemote: true,
        notice: '会话状态已变更，原导演预审已清除',
      );
      return SendMessageOutcome.cancelledOrStale;
    }
    _directorPreviewToken += 1;
    _pendingDirectorPreview = null;
    _safeNotify();
    final effectiveContent = contentOverride ?? pending.content ?? '';
    final effectiveBrief = clearOutcomeBrief
        ? null
        : (outcomeBriefOverride ?? pending.outcomeBrief);
    final outcome = await switch (pending.action) {
      DirectorPreviewActionKind.sendMessage => _executeSendMessage(
        effectiveContent,
        outcomeBrief: effectiveBrief,
        prePatch: pending.prePatch,
        source: pending.source,
      ),
      DirectorPreviewActionKind.nextTurn => _executeNextTurn(
        retryPendingUser: pending.retryPendingUser,
      ),
      DirectorPreviewActionKind.regenerateLast => _executeRegenerateLast(
        guidance: pending.guidance,
      ),
    };
    if ((outcome == SendMessageOutcome.failed ||
            outcome == SendMessageOutcome.reverted) &&
        pending.action == DirectorPreviewActionKind.sendMessage &&
        pending.source == DirectorPreviewSource.queue &&
        pending.content != null &&
        !_disposed) {
      _restoreQueuedItem(
        (pending.sessionId, pending.branchId),
        pending.content!,
        pending.outcomeBrief,
      );
      _safeNotify();
    }
    return outcome;
  }

  Future<void> discardDirectorPreview() async {
    final pendingDiscard = _clearDirectorPreview(
      notify: true,
      discardRemote: true,
    );
    if (pendingDiscard != null) {
      await pendingDiscard;
    }
  }

  void _clearInstantCue({bool notify = true}) {
    _instantCueToken += 1;
    final changed =
        _instantCue != null || _rollingInstantCue || _instantCueError != null;
    _instantCue = null;
    _rollingInstantCue = false;
    _instantCueError = null;
    if (notify && changed) _safeNotify();
  }

  void _invalidateDirectorContext({
    bool loading = false,
    bool notify = false,
  }) {
    _directorContextEpoch += 1;
    _directorStateRequestToken += 1;
    _refreshCuesToken += 1;
    _instantCueToken += 1;
    _conferToken += 1;
    final pendingOptimistic = _pendingConferOptimisticMsg;
    var removedPendingOptimistic = false;
    if (pendingOptimistic != null) {
      final list = _directorChatByContext[pendingOptimistic.contextKey];
      if (list != null) {
        final before = list.length;
        list.removeWhere((m) => m.id == pendingOptimistic.messageId);
        removedPendingOptimistic = list.length != before;
      }
      _pendingConferOptimisticMsg = null;
    }
    final changed =
        removedPendingOptimistic ||
        _directorState != null ||
        _directorStateLoading != loading ||
        _directorStateError != null ||
        _refreshingDirectorCues ||
        _instantCue != null ||
        _rollingInstantCue ||
        _instantCueError != null ||
        _lastInstantCueFocusHint != null ||
        _conferLoading ||
        _updatingDirectorBackstage ||
        _directorConsultError != null ||
        _lastFailedConferMessage != null ||
        _lastConferFailureWasReroll;
    _directorState = null;
    _directorStateLoading = loading;
    _directorStateError = null;
    _refreshingDirectorCues = false;
    _instantCue = null;
    _rollingInstantCue = false;
    _instantCueError = null;
    _lastInstantCueFocusHint = null;
    _conferLoading = false;
    _updatingDirectorBackstage = false;
    _directorConsultError = null;
    _lastFailedConferMessage = null;
    _lastConferFailureWasReroll = false;
    if (notify && changed) _safeNotify();
  }

  void _resetDirectorDeskRuntime({bool notify = false}) {
    _invalidateDirectorContext(loading: false, notify: notify);
  }

  Future<void> refreshDirectorState({bool silent = false}) async {
    final stage = _activeStage;
    if (_disposed || stage == null || !isDirectorDeskVisible) return;
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final epoch = _sessionEpoch;
    final directorEpoch = _directorContextEpoch;
    final token = ++_directorStateRequestToken;
    if (!silent) {
      _directorStateLoading = true;
      _directorStateError = null;
      _safeNotify();
    }
    try {
      final view = await gateway.directorState(sid);
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          token != _directorStateRequestToken ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId ||
          !isDirectorDeskVisible) {
        return;
      }
      _directorState = view;
      _directorStateLoading = false;
      _directorStateError = null;
      _safeNotify();
    } catch (error) {
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          token != _directorStateRequestToken ||
          !_ownsSession(sid, epoch)) {
        return;
      }
      _directorStateLoading = false;
      final formatted = formatVelariaError(error);
      _directorStateError = formatted;
      if (!silent) {
        shell.showNotice('读取导演席状态失败：$formatted');
      }
      _safeNotify();
    }
  }

  Future<bool> refreshDirectorCues() async {
    final stage = _activeStage;
    if (_disposed ||
        stage == null ||
        !isDirectorDeskVisible ||
        stage.directorMode == sdk.DirectorMode.stagehand ||
        isDirectorContextTransitioning ||
        isDirectorBackstageBusy) {
      return false;
    }
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final epoch = _sessionEpoch;
    final directorEpoch = _directorContextEpoch;
    final token = ++_refreshCuesToken;
    _refreshingDirectorCues = true;
    _directorStateError = null;
    _safeNotify();
    try {
      final view = await gateway.refreshDirectorCues(sid);
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          token != _refreshCuesToken ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId ||
          !isDirectorDeskVisible) {
        return false;
      }
      _directorStateRequestToken += 1;
      _directorState = view;
      _directorStateLoading = false;
      _directorStateError = null;
      _refreshingDirectorCues = false;
      _safeNotify();
      return true;
    } catch (error) {
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          token != _refreshCuesToken ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId) {
        return false;
      }
      _refreshingDirectorCues = false;
      final errorCode = error is sdk.ApiFailure
          ? error.error.code.trim().toLowerCase()
          : '';
      final formatted = formatVelariaError(error);
      final lowerFormatted = formatted.trim().toLowerCase();
      final isCancelled =
          errorCode == 'job.cancelled' ||
          errorCode == 'cancelled' ||
          lowerFormatted == 'cancelled';
      final isBusy = errorCode == 'director.backstage_busy';
      final isStale = errorCode == 'generation.stale';
      final isTransientNonError = isCancelled || isBusy || isStale;
      try {
        final synced = await gateway.directorState(sid);
        if (!_disposed &&
            directorEpoch == _directorContextEpoch &&
            token == _refreshCuesToken &&
            _ownsSession(sid, epoch) &&
            _activeStage?.activeBranchId == branchId &&
            isDirectorDeskVisible) {
          _directorStateRequestToken += 1;
          _directorState = synced;
          _directorStateLoading = false;
          _directorStateError = null;
        }
      } catch (_) {
        if (!_disposed &&
            directorEpoch == _directorContextEpoch &&
            token == _refreshCuesToken &&
            _ownsSession(sid, epoch) &&
            _activeStage?.activeBranchId == branchId &&
            !isTransientNonError) {
          final prev = _directorState;
          if (prev != null) {
            _directorState = sdk.DirectorStateView(
              backstage: prev.backstage,
              backstageRunning: false,
              backstageError: formatted,
              clockThreads: prev.clockThreads,
            );
          } else {
            _directorStateError = formatted;
          }
        }
      }
      if (!_disposed &&
          directorEpoch == _directorContextEpoch &&
          token == _refreshCuesToken &&
          _ownsSession(sid, epoch)) {
        if (isCancelled) {
          shell.showNotice('已取消刷新待命切口');
        } else if (isBusy) {
          shell.showNotice('幕后编剧正在准备中，请稍候');
        } else if (isStale) {
          shell.showNotice('剧情已更新，本次切口刷新已自动跳过');
        } else {
          shell.showNotice('刷新待命切口失败：$formatted');
        }
        _safeNotify();
      }
      return false;
    }
  }

  Future<bool> sendDirectorConfer(String message) async {
    final trimmed = message.trim();
    final stage = _activeStage;
    if (trimmed.isEmpty ||
        stage == null ||
        isDirectorConsulting ||
        isDirectorContextTransitioning ||
        !isDirectorDeskVisible) {
      return false;
    }
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final contextKey = _directorContextKeyFor(stage);
    final epoch = _sessionEpoch;
    final directorEpoch = _directorContextEpoch;
    final token = ++_conferToken;
    final list = _directorChatByContext.putIfAbsent(
      contextKey,
      () => <DirectorConferMessageVm>[],
    );
    final history = list
        .skip(list.length > 16 ? list.length - 16 : 0)
        .map((m) => m.toSdkTurn())
        .toList(growable: false);
    final userMsgId = 'dc_${++_directorChatSeq}';
    list.add(
      DirectorConferMessageVm(
        id: userMsgId,
        role: 'user',
        content: trimmed,
      ),
    );
    _pendingConferOptimisticMsg = (
      contextKey: contextKey,
      messageId: userMsgId,
    );
    _directorConsultError = null;
    _conferLoading = true;
    _safeNotify();
    try {
      final res = await gateway.conferDirector(
        sid,
        message: trimmed,
        history: history,
      );
      if (_pendingConferOptimisticMsg?.messageId == userMsgId) {
        _pendingConferOptimisticMsg = null;
      }
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          token != _conferToken ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId ||
          !isDirectorDeskVisible) {
        _directorChatByContext[contextKey]?.removeWhere(
          (m) => m.id == userMsgId,
        );
        return false;
      }
      _directorChatByContext
          .putIfAbsent(contextKey, () => <DirectorConferMessageVm>[])
          .add(
            DirectorConferMessageVm(
              id: 'dc_${++_directorChatSeq}',
              role: 'assistant',
              content: res.reply,
              proposal: res.proposal,
            ),
          );
      _lastFailedConferMessage = null;
      _lastConferFailureWasReroll = false;
      _conferLoading = false;
      _safeNotify();
      return true;
    } catch (error) {
      if (_pendingConferOptimisticMsg?.messageId == userMsgId) {
        _pendingConferOptimisticMsg = null;
      }
      _directorChatByContext[contextKey]?.removeWhere((m) => m.id == userMsgId);
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          token != _conferToken ||
          !_ownsSession(sid, epoch)) {
        return false;
      }
      _conferLoading = false;
      _lastFailedConferMessage = trimmed;
      _lastConferFailureWasReroll = false;
      final formatted = formatVelariaError(error);
      _directorConsultError = '导演耳麦回复失败：$formatted';
      shell.showNotice(_directorConsultError!);
      _safeNotify();
      return false;
    }
  }

  /// 重 roll 耳麦对话列表中的最后一条导演回复：取前一条玩家提问及此前历史重发，
  /// 成功后原地替换；失败时保留原有导演建议卡不销毁，仅展示错误并允许再试。
  Future<bool> rerollLastDirectorConfer() async {
    final stage = _activeStage;
    if (stage == null ||
        isDirectorConsulting ||
        isDirectorContextTransitioning ||
        !isDirectorDeskVisible) {
      return false;
    }
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final contextKey = _directorContextKeyFor(stage);
    final list = _directorChatByContext[contextKey];
    if (list == null || list.length < 2) return false;
    var targetIdx = -1;
    for (var i = list.length - 1; i >= 1; i--) {
      if (list[i].role == 'assistant' && list[i - 1].role == 'user') {
        targetIdx = i;
        break;
      }
    }
    if (targetIdx < 1) return false;
    final targetId = list[targetIdx].id;
    final prompt = list[targetIdx - 1].content.trim();
    if (prompt.isEmpty) return false;
    final priorStart = (targetIdx - 1) > 16 ? (targetIdx - 1) - 16 : 0;
    final history = list
        .sublist(priorStart, targetIdx - 1)
        .map((m) => m.toSdkTurn())
        .toList(growable: false);

    final epoch = _sessionEpoch;
    final directorEpoch = _directorContextEpoch;
    final token = ++_conferToken;
    _directorConsultError = null;
    _conferLoading = true;
    _safeNotify();
    try {
      final res = await gateway.conferDirector(
        sid,
        message: prompt,
        history: history,
      );
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          token != _conferToken ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId ||
          !isDirectorDeskVisible) {
        return false;
      }
      final currentList = _directorChatByContext[contextKey];
      if (currentList == null) {
        _conferLoading = false;
        _safeNotify();
        return false;
      }
      final replaceIdx = currentList.indexWhere((m) => m.id == targetId);
      if (replaceIdx < 0) {
        _conferLoading = false;
        _safeNotify();
        return false;
      }
      currentList[replaceIdx] = DirectorConferMessageVm(
        id: 'dc_${++_directorChatSeq}',
        role: 'assistant',
        content: res.reply,
        proposal: res.proposal,
      );
      _lastFailedConferMessage = null;
      _lastConferFailureWasReroll = false;
      _conferLoading = false;
      _safeNotify();
      return true;
    } catch (error) {
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          token != _conferToken ||
          !_ownsSession(sid, epoch)) {
        return false;
      }
      _conferLoading = false;
      _lastConferFailureWasReroll = true;
      final formatted = formatVelariaError(error);
      _directorConsultError = '重 roll 导演建议失败：$formatted';
      shell.showNotice(_directorConsultError!);
      _safeNotify();
      return false;
    }
  }

  /// 清空当前上下文的耳麦讨论记录（仅清理本地聊天缓存，绝不取消已锁定的定向戏条）。
  void clearDirectorChat() {
    final key = directorContextKey;
    if (key == null) return;
    _conferToken += 1;
    _conferLoading = false;
    _directorConsultError = null;
    _lastFailedConferMessage = null;
    _lastConferFailureWasReroll = false;
    if (_pendingConferOptimisticMsg?.contextKey == key) {
      _pendingConferOptimisticMsg = null;
    }
    _directorChatByContext.remove(key);
    _safeNotify();
  }

  Future<bool> applyDirectedTrack(
    sdk.DirectedTrack? track, {
    String? sourceMessageId,
  }) async {
    final stage = _activeStage;
    if (stage == null ||
        _updatingDirectorBackstage ||
        _isRegenerating ||
        isDirectorContextTransitioning ||
        !isDirectorDeskVisible) {
      return false;
    }
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final contextKey = _directorContextKeyFor(stage);
    final epoch = _sessionEpoch;
    final directorEpoch = _directorContextEpoch;
    _updatingDirectorBackstage = true;
    _safeNotify();
    try {
      final view = await gateway.applyDirectedTrack(sid, track: track);
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId ||
          !isDirectorDeskVisible) {
        return false;
      }
      _directorStateRequestToken += 1;
      _directorState = view;
      _directorStateLoading = false;
      _directorStateError = null;
      _clearDirectorPreview(notify: false, discardRemote: false);
      if (sourceMessageId != null) {
        final history = _directorChatByContext[contextKey];
        if (history != null) {
          final idx = history.indexWhere((m) => m.id == sourceMessageId);
          if (idx >= 0) {
            history[idx] = history[idx].copyWith(applied: true);
          }
        }
      }
      final isStagehand =
          _activeStage?.directorMode == sdk.DirectorMode.stagehand;
      shell.showNotice(
        track == null
            ? '已取消当前轻轨道'
            : (isStagehand
                  ? '已保存走位，切至微澜/变奏/命轨后生效'
                  : (track.steps.length <= 1 ? '已递给下场戏' : '已启用轻轨道')),
      );
      return true;
    } catch (error) {
      if (!_disposed &&
          directorEpoch == _directorContextEpoch &&
          _ownsSession(sid, epoch)) {
        shell.showNotice('更新导演轨道失败：${formatVelariaError(error)}');
      }
      return false;
    } finally {
      if (!_disposed && directorEpoch == _directorContextEpoch) {
        _updatingDirectorBackstage = false;
        _safeNotify();
      }
    }
  }

  Future<void> rollInstantCue({String? focusHint}) async {
    final stage = _activeStage;
    if (stage == null ||
        isDirectorConsulting ||
        isDirectorContextTransitioning ||
        !isDirectorDeskVisible) {
      return;
    }
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final epoch = _sessionEpoch;
    final directorEpoch = _directorContextEpoch;
    final token = ++_instantCueToken;
    final cleanedHint = focusHint?.trim();
    final effectiveHint = (cleanedHint == null || cleanedHint.isEmpty)
        ? null
        : cleanedHint;
    _lastInstantCueFocusHint = effectiveHint;
    _instantCueError = null;
    _rollingInstantCue = true;
    _safeNotify();
    try {
      final cue = await gateway.rollInstantCue(
        sid,
        focusHint: effectiveHint,
      );
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          token != _instantCueToken ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId ||
          !isDirectorDeskVisible) {
        return;
      }
      _instantCue = cue;
      _instantCueError = null;
      _rollingInstantCue = false;
      _safeNotify();
    } catch (error) {
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          token != _instantCueToken ||
          !_ownsSession(sid, epoch)) {
        return;
      }
      _rollingInstantCue = false;
      final formatted = formatVelariaError(error);
      _instantCueError = '摇取贴脸变数失败：$formatted';
      shell.showNotice(_instantCueError!);
      _safeNotify();
    }
  }

  Future<void> retryRollInstantCue() =>
      rollInstantCue(focusHint: _lastInstantCueFocusHint);

  void dismissInstantCue() {
    _clearInstantCue(notify: true);
  }

  Future<bool> updateDirectorArc({
    String? activateCueId,
    sdk.StoryCue? customCue,
    bool abandonActiveArc = false,
  }) async {
    final stage = _activeStage;
    if (stage == null ||
        _updatingDirectorBackstage ||
        _isRegenerating ||
        isDirectorContextTransitioning ||
        !isDirectorDeskVisible) {
      return false;
    }
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final epoch = _sessionEpoch;
    final directorEpoch = _directorContextEpoch;
    _updatingDirectorBackstage = true;
    _safeNotify();
    try {
      final view = await gateway.updateDirectorArc(
        sid,
        activateCueId: activateCueId,
        customCue: customCue,
        abandonActiveArc: abandonActiveArc,
      );
      if (_disposed ||
          directorEpoch != _directorContextEpoch ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId ||
          !isDirectorDeskVisible) {
        return false;
      }
      _directorStateRequestToken += 1;
      _directorState = view;
      _directorStateLoading = false;
      _directorStateError = null;
      _clearDirectorPreview(notify: false, discardRemote: false);
      if (customCue != null && _instantCue?.id == customCue.id) {
        _instantCue = null;
      }
      shell.showNotice(
        abandonActiveArc ? '已提前结束当前事件弧' : '已激活事件弧，下轮生效',
      );
      return true;
    } catch (error) {
      if (!_disposed &&
          directorEpoch == _directorContextEpoch &&
          _ownsSession(sid, epoch)) {
        shell.showNotice('更新事件弧失败：${formatVelariaError(error)}');
      }
      return false;
    } finally {
      if (!_disposed && directorEpoch == _directorContextEpoch) {
        _updatingDirectorBackstage = false;
        _safeNotify();
      }
    }
  }

  Future<SendMessageOutcome> _executeSendMessage(
    String trimmed, {
    String? outcomeBrief,
    sdk.CognitivePatch? prePatch,
    List<KvPatchItem> scenarioKvPatch = const <KvPatchItem>[],
    bool skipReply = false,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    DirectorPreviewSource source = DirectorPreviewSource.externalAction,
    Completer<void>? onAccepted,
  }) async {
    if (trimmed.isEmpty) {
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('行动内容不能为空'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    final revertedNotice = switch (source) {
      DirectorPreviewSource.composer => null,
      DirectorPreviewSource.queue => '回复未完成，原内容已放回待发队列',
      DirectorPreviewSource.externalAction => '回复未完成，本次发送已撤销',
    };
    final hasScenarioMutation =
        prePatch != null || scenarioKvPatch.isNotEmpty || skipReply;
    final failureOrigin = hasScenarioMutation
        ? StageTurnFailureOrigin.scenarioAction
        : (source == DirectorPreviewSource.composer
              ? StageTurnFailureOrigin.composerSend
              : StageTurnFailureOrigin.externalSend);
    return _runGeneration(
      taskDetail: '推演下一段剧情与世界变化',
      action: DirectorPreviewActionKind.sendMessage,
      failureOrigin: failureOrigin,
      pendingUserMessage: trimmed,
      retryOutcomeBrief: outcomeBrief,
      skipReply: skipReply,
      hasPreStateMutation: prePatch != null,
      hasScenarioKvPatch: scenarioKvPatch.isNotEmpty,
      onAccepted: onAccepted,
      revertedNotice: revertedNotice,
      invoke: (sid, onStream) => gateway.sendMessage(
        sid,
        trimmed,
        onStream: onStream,
        prePatch: prePatch,
        scenarioKvPatch: scenarioKvPatch,
        outcomeBrief: outcomeBrief,
        skipReply: skipReply,
        directorPreviewId: directorPreviewId,
        directorBriefOverride: directorBriefOverride,
      ),
    );
  }

  Future<SendMessageOutcome> _executeNextTurn({
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    bool retryPendingUser = false,
  }) async {
    return _runGeneration(
      taskDetail: retryPendingUser ? '重试回复上一条消息' : '自然续演下一轮剧情',
      action: DirectorPreviewActionKind.nextTurn,
      failureOrigin: retryPendingUser
          ? StageTurnFailureOrigin.retryPendingUser
          : StageTurnFailureOrigin.nextTurn,
      retryPendingUser: retryPendingUser,
      invoke: (sid, onStream) => gateway.nextTurn(
        sid,
        onStream: onStream,
        directorPreviewId: directorPreviewId,
        directorBriefOverride: directorBriefOverride,
        retryPendingUser: retryPendingUser,
      ),
    );
  }

  Future<SendMessageOutcome> _executeRegenerateLast({
    Completer<void>? onAccepted,
    String? guidance,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
  }) async {
    return _runGeneration(
      taskDetail: '重新演绎末段剧情',
      action: DirectorPreviewActionKind.regenerateLast,
      failureOrigin: StageTurnFailureOrigin.regenerateLast,
      retryGuidance: guidance,
      isRegenerating: true,
      onAccepted: onAccepted,
      invoke: (sid, onStream) => gateway.regenerateLast(
        sid,
        onStream: onStream,
        guidance: guidance,
        directorPreviewId: directorPreviewId,
        directorBriefOverride: directorBriefOverride,
      ),
    );
  }

  Future<SendMessageOutcome> sendMessage(
    String text, {
    String? outcomeBrief,
    sdk.CognitivePatch? prePatch,
    List<KvPatchItem> scenarioKvPatch = const <KvPatchItem>[],
    bool skipReply = false,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    DirectorPreviewSource previewSource = DirectorPreviewSource.externalAction,
    Completer<void>? onAccepted,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('行动内容不能为空'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (isAnyBackfillRunning) {
      shell.showNotice('史官补抽中，请稍后再发送');
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('史官补抽中，请稍后再发送'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍候');
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('正在切换回复版本，请稍候'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍候');
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('正在更新正文，请稍候'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('回复版本已切换但舞台尚未同步，请稍候'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (!skipReply &&
        prePatch == null &&
        scenarioKvPatch.isEmpty &&
        directorPreviewId == null &&
        isDirectorPreviewEnabled) {
      if (_activeStage == null ||
          _switchingSession ||
          _isGenerating ||
          isPreviewLoading) {
        if (onAccepted != null && !onAccepted.isCompleted) {
          onAccepted.completeError(StateError('当前无法发送行动，请稍后重试'));
        }
        return SendMessageOutcome.cancelledOrStale;
      }
      await requestDirectorPreview(
        action: DirectorPreviewActionKind.sendMessage,
        content: trimmed,
        outcomeBrief: outcomeBrief,
        guidance: outcomeBrief,
        prePatch: prePatch,
        source: previewSource,
      );
      if (onAccepted != null && !onAccepted.isCompleted) {
        if (_pendingDirectorPreview != null &&
            !_pendingDirectorPreview!.hasError) {
          onAccepted.complete();
        } else {
          onAccepted.completeError(StateError('导演试戏未能就绪，请稍后重试'));
        }
      }
      return SendMessageOutcome.previewing;
    }
    return _executeSendMessage(
      trimmed,
      outcomeBrief: outcomeBrief,
      prePatch: prePatch,
      scenarioKvPatch: scenarioKvPatch,
      skipReply: skipReply,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      source: previewSource,
      onAccepted: onAccepted,
    );
  }

  Future<SendMessageOutcome> nextTurn({
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
    bool retryPendingUser = false,
  }) async {
    if (isAnyBackfillRunning) {
      shell.showNotice('史官补抽中，请稍后再发送');
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍候');
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍候');
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      return SendMessageOutcome.cancelledOrStale;
    }
    if (directorPreviewId == null && isDirectorPreviewEnabled) {
      if (_activeStage == null ||
          _switchingSession ||
          _isGenerating ||
          isPreviewLoading) {
        return SendMessageOutcome.cancelledOrStale;
      }
      await requestDirectorPreview(
        action: DirectorPreviewActionKind.nextTurn,
        retryPendingUser: retryPendingUser,
      );
      return SendMessageOutcome.previewing;
    }
    return _executeNextTurn(
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
      retryPendingUser: retryPendingUser,
    );
  }

  Future<SendMessageOutcome> regenerateLast({
    Completer<void>? onAccepted,
    String? guidance,
    String? directorPreviewId,
    sdk.DirectorBriefPatch? directorBriefOverride,
  }) async {
    if (isAnyBackfillRunning) {
      shell.showNotice('史官补抽中，请稍后再发送');
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('史官补抽中，请稍后再发送'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍候');
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('正在切换回复版本，请稍候'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍候');
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('正在更新正文，请稍候'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      if (onAccepted != null && !onAccepted.isCompleted) {
        onAccepted.completeError(StateError('回复版本已切换但舞台尚未同步，请稍候'));
      }
      return SendMessageOutcome.cancelledOrStale;
    }
    if (directorPreviewId == null && isDirectorPreviewEnabled) {
      if (_activeStage == null ||
          _switchingSession ||
          _isGenerating ||
          isPreviewLoading) {
        onAccepted?.completeError(StateError('当前无法重新演绎'));
        return SendMessageOutcome.cancelledOrStale;
      }
      await requestDirectorPreview(
        action: DirectorPreviewActionKind.regenerateLast,
        guidance: guidance,
      );
      if (_pendingDirectorPreview != null &&
          !_pendingDirectorPreview!.hasError) {
        onAccepted?.complete();
      } else {
        onAccepted?.completeError(StateError('导演试戏未能就绪'));
      }
      return SendMessageOutcome.previewing;
    }
    return _executeRegenerateLast(
      onAccepted: onAccepted,
      guidance: guidance,
      directorPreviewId: directorPreviewId,
      directorBriefOverride: directorBriefOverride,
    );
  }

  Future<bool>? _stopping;
  int? _stoppedByUserToken;
  Future<bool> stopGenerating() {
    if (_stopping != null) return _stopping!;
    final sid = _activeStage?.session.id;
    if (sid == null ||
        (!_isGenerating &&
            !shell.activeTasks.any(
              (task) => task.kind == TaskKind.chat && task.sessionId == sid,
            ))) {
      return Future.value(true);
    }
    final epoch = _sessionEpoch;
    _holdQueue(_queueKey!);
    _pacer.reset();
    _stoppedByUserToken = _generationToken;
    _generationToken += 1;
    _isGenerating = false;
    _isRegenerating = false;
    _pendingUserMessage = null;
    _streamingContent = '';
    _streamingThinking = '';
    _streamingToolStatus = null;
    final stopping = gateway
        .stopGeneration(sid)
        .then<bool>((_) async {
          if (_ownsSession(sid, epoch) && !_switchingSession) {
            await refreshActiveStageIfOpen();
          }
          return true;
        })
        .catchError((Object error) {
          if (!_disposed) shell.showNotice('停止失败：$error');
          return false;
        })
        .whenComplete(() {
          _stopping = null;
          _safeNotify();
        });
    _stopping = stopping;
    shell.completeTask('task_stage_gen', silent: true);
    _safeNotify();
    return stopping;
  }

  Future<StyleReviewVm> reviewStyleDrift(
    String sessionId, {
    int turns = 5,
    String? profileId,
  }) => gateway.reviewStyleDrift(sessionId, turns: turns, profileId: profileId);

  Future<void> updateIdentity({
    StyleVm? styleOverride,
    String? styleId,
    String? playerProfileId,
    PlayerOverrideMode? mode,
  }) => _updateCurrent(
    (id) => gateway.updateSession(
      id,
      styleOverride: styleOverride,
      styleId: styleId,
      playerProfileId: playerProfileId,
      playerOverrideMode: mode,
    ),
  );

  Future<void> _updateCurrent(
    Future<StageStateVm> Function(String id) apply,
  ) async {
    final sid = _activeStage?.session.id;
    if (sid == null || _switchingSession) return;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    try {
      final next = await apply(sid);
      if (_ownsSession(sid, epoch)) {
        _applySameSessionSnapshot(
          next,
          toggleEpoch: toggleEpoch,
          refreshBackstage: false,
          preserveBackstage: true,
        );
        _safeNotify();
      }
    } catch (e) {
      if (!_disposed) shell.showNotice('更新失败：$e');
    }
  }

  Future<bool> editPassage(String passageId, String content) async {
    final stage = _activeStage;
    if (_disposed || stage == null || _switchingSession) return false;
    if (_isGenerating) {
      shell.showNotice('正在演绎中，暂不能编辑正文');
      return false;
    }
    if (isPreviewLoading) {
      shell.showNotice('导演正在准备台本，请稍候');
      return false;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍候');
      return false;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍候');
      return false;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      return false;
    }
    _clearDirectorPreview(discardRemote: true);
    _clearInstantCue(notify: false);
    if (_pseudoStreamNodeId != null) {
      _pseudoStreamNodeId = null;
    }
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    _isMutatingPassage = true;
    _safeNotify();
    try {
      final next = await gateway.editPassage(sid, passageId, content);
      if (_disposed ||
          !_ownsSession(sid, epoch) ||
          _activeStage?.activeBranchId != branchId) {
        return false;
      }
      _applySameSessionSnapshot(
        next,
        toggleEpoch: toggleEpoch,
        preserveBackstage: true,
        refreshVariants: false,
      );
      _storyEditRevision++;
      await _refreshReplyVariants(
        sid,
        epoch,
        branchId: next.activeBranchId,
        lastPassageId: next.passages.lastOrNull?.id,
      );
      return true;
    } catch (error) {
      if (!_disposed) shell.showNotice('保存修改失败：$error');
      return false;
    } finally {
      if (!_disposed && epoch == _sessionEpoch) {
        _isMutatingPassage = false;
        _safeNotify();
      }
    }
  }

  Future<bool> deleteFromPassage(String passageId) async {
    final stage = _activeStage;
    if (_disposed || stage == null || _switchingSession) return false;
    if (_isGenerating) {
      shell.showNotice('正在演绎中，暂不能删除楼层');
      return false;
    }
    if (isPreviewLoading) {
      shell.showNotice('导演正在准备台本，请稍候');
      return false;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍候');
      return false;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍候');
      return false;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      return false;
    }
    _clearDirectorPreview(discardRemote: true);
    _clearInstantCue(notify: false);
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    _isMutatingPassage = true;
    _safeNotify();
    try {
      final next = await gateway.deleteFromPassage(sid, passageId);
      if (!_disposed &&
          _ownsSession(sid, epoch) &&
          _activeStage?.activeBranchId == branchId) {
        _applySameSessionSnapshot(
          next,
          toggleEpoch: toggleEpoch,
          refreshVariants: false,
        );
        await _refreshReplyVariants(
          sid,
          epoch,
          branchId: next.activeBranchId,
          lastPassageId: next.passages.lastOrNull?.id,
        );
      }
      final listToken = ++_sessionsRequestToken;
      unawaited(
        gateway
            .listSessions()
            .then((refreshed) {
              if (!_disposed && listToken == _sessionsRequestToken) {
                _sessions = refreshed;
                _safeNotify();
              }
            })
            .catchError((_) {}),
      );
      return true;
    } on PassageDeletedReloadFailure {
      if (!_disposed && _ownsSession(sid, epoch)) {
        shell.showNotice('已删除楼层，但刷新舞台失败，请稍后重试');
      }
      return true;
    } catch (error) {
      if (!_disposed) shell.showNotice('回溯删除失败：$error');
      return false;
    } finally {
      if (!_disposed && epoch == _sessionEpoch) {
        _isMutatingPassage = false;
        _safeNotify();
      }
    }
  }

  Future<void> branchFromPassage(String passageId, String branchName) async {
    final sid = _activeStage?.session.id;
    if (sid == null) return;
    await _switchStage(
      () => gateway.branchFromPassage(sid, passageId, branchName),
      '创建分支失败',
      notice: '已创建并切换至新世界线',
      targetSessionId: sid,
    );
  }

  Future<void> switchBranch(String branchId) async {
    final sid = _activeStage?.session.id;
    if (sid == null) return;
    // 网关根据 ref 类型执行切换分支或恢复书签。
    await _switchStage(
      () => gateway.switchBranch(sid, branchId),
      '切换世界线失败',
      notice: '已切换至',
      targetSessionId: sid,
    );
  }

  Future<void> createBookmark(String name) async {
    final stage = _activeStage;
    if (stage == null) return;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    try {
      final next = await gateway.createBookmark(sid, name);
      if (!_ownsSession(sid, epoch)) return;
      _applySameSessionSnapshot(
        next,
        toggleEpoch: toggleEpoch,
        refreshBackstage: false,
        preserveBackstage: true,
      );
      shell.showNotice('已保存世界线书签');
      _safeNotify();
    } catch (error) {
      if (!_disposed) shell.showNotice('保存书签失败：$error');
    }
  }

  Future<void> deleteBookmark(String bookmarkId) async {
    final stage = _activeStage;
    if (stage == null) return;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    try {
      final next = await gateway.deleteBookmark(sid, bookmarkId);
      if (!_ownsSession(sid, epoch)) return;
      _applySameSessionSnapshot(
        next,
        toggleEpoch: toggleEpoch,
        refreshBackstage: false,
        preserveBackstage: true,
        refreshVariants: true,
      );
      shell.showNotice('已删除世界线书签');
      _safeNotify();
    } catch (error) {
      if (!_disposed) shell.showNotice('删除书签失败：$error');
    }
  }

  void _applySessionModules(sdk.Session saved) {
    final stage = _activeStage;
    if (_disposed || stage == null || stage.session.id != saved.id) return;
    final directorChanged =
        saved.enableDirector != stage.enableDirector ||
        saved.directorMode != stage.directorMode ||
        (saved.epistemicMode == sdk.EpistemicMode.strict) !=
            stage.epistemicStrict;
    if (!saved.enableDirector || !saved.directorPreview || directorChanged) {
      _clearDirectorPreview(discardRemote: true);
    }
    _activeStage = stage.copyWith(
      session: stage.session.copyWith(snapshot: saved),
      autoExtractMemory: saved.autoExtractMemory,
      enableAgentTools: saved.enableAgentTools,
      enableDirector: saved.enableDirector,
      directorMode: saved.directorMode,
      directorPreview: saved.directorPreview,
      directorNotes: List<sdk.DirectorNote>.unmodifiable(saved.directorNotes),
      avoidanceAnchors: List<sdk.AvoidanceAnchor>.unmodifiable(
        saved.avoidanceAnchors,
      ),
    );
    if (!saved.enableDirector || !_policy.enableDirector) {
      _invalidateDirectorContext();
    } else if (directorChanged) {
      _invalidateDirectorContext(loading: true);
      unawaited(refreshDirectorState(silent: false));
    }
    _safeNotify();
  }

  static String? _normalizeViewerEntityId(String? entityId) {
    final trimmed = entityId?.trim();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  Future<void> _refreshStarMapInBackground(
    String sid,
    int epoch, {
    required bool strict,
    int? maxDepth,
    String? viewerEntityId,
    bool force = false,
    bool silent = false,
  }) async {
    final effectiveViewer = strict
        ? null
        : _normalizeViewerEntityId(viewerEntityId);
    final token = ++_starMapRequestToken;
    if (_disposed ||
        (!force && !_policy.enableSilentHistorian) ||
        !_ownsSession(sid, epoch) ||
        _activeStage!.epistemicStrict != strict ||
        _starMapViewerEntityId != effectiveViewer) {
      return;
    }
    if (!silent) {
      _starMapLoading = true;
      _starMapError = null;
      _safeNotify();
    }
    try {
      final map = await gateway.queryStarMap(
        sid,
        strict: strict,
        maxDepth: maxDepth,
        viewerEntityId: effectiveViewer,
      );
      if (_disposed ||
          token != _starMapRequestToken ||
          !_ownsSession(sid, epoch) ||
          _activeStage!.epistemicStrict != strict ||
          _starMapFloorSlice != maxDepth ||
          _starMapViewerEntityId != effectiveViewer ||
          (!force && !_policy.enableSilentHistorian)) {
        return;
      }
      _starMapLoading = false;
      _starMapError = null;
      _committedStarMapFloorSlice = maxDepth;
      final viewerMissing =
          !strict &&
          effectiveViewer != null &&
          !map.viewerLensCandidates.any((c) => c.id == effectiveViewer);
      if (viewerMissing) {
        _starMapViewerEntityId = null;
        _committedStarMapViewerEntityId = null;
      } else {
        _committedStarMapViewerEntityId = effectiveViewer;
      }
      final nextMax = map.maxFloor > 0 ? map.maxFloor : 1;
      if (maxDepth == null) {
        _starMapHeadMaxFloor = nextMax;
      } else if (nextMax > _starMapHeadMaxFloor) {
        _starMapHeadMaxFloor = nextMax;
      }
      _activeStage = _activeStage!.copyWith(starMap: map);
      _pruneSelectedStarNode(map, strict: strict);
      _safeNotify();
    } catch (error) {
      if (_disposed ||
          token != _starMapRequestToken ||
          !_ownsSession(sid, epoch) ||
          _activeStage!.epistemicStrict != strict ||
          _starMapFloorSlice != maxDepth ||
          _starMapViewerEntityId != effectiveViewer) {
        return;
      }
      _starMapLoading = false;
      _starMapError = '$error';
      _starMapFloorSlice = _committedStarMapFloorSlice;
      _starMapViewerEntityId = _committedStarMapViewerEntityId;
      _safeNotify();
    }
  }

  Future<void> _refreshRecallInBackground(
    String sid,
    int epoch, {
    required bool strict,
    bool showErrorNotice = false,
  }) async {
    final token = ++_backstageRefreshToken;
    if (_disposed || !_policy.showRecallXRay || !_ownsSession(sid, epoch)) {
      return;
    }
    final policy = _policy;
    try {
      final ray = await gateway.queryRecallOnly(sid, strict: strict);
      if (_disposed ||
          token != _backstageRefreshToken ||
          !_ownsSession(sid, epoch) ||
          !_policy.showRecallXRay ||
          _activeStage!.epistemicStrict != strict ||
          policy.enableEmbeddingRecall != _policy.enableEmbeddingRecall ||
          policy.enableRerank != _policy.enableRerank) {
        return;
      }
      _activeStage = _activeStage!.copyWith(recallXRay: ray);
      _activeRecallWave = ray.toRecallWave();
      _safeNotify();
    } catch (error) {
      if (showErrorNotice &&
          token == _backstageRefreshToken &&
          _ownsSession(sid, epoch)) {
        shell.showNotice('刷新召回透视失败：$error');
      }
    }
  }

  Future<void> _refreshStarMap(String sid, {bool force = false}) async {
    final stage = _activeStage;
    if (_disposed || stage == null || stage.session.id != sid) return;
    await _refreshStarMapInBackground(
      sid,
      _sessionEpoch,
      strict: stage.epistemicStrict,
      maxDepth: _starMapFloorSlice,
      viewerEntityId: stage.epistemicStrict ? null : _starMapViewerEntityId,
      force: force,
    );
  }

  Future<void> retryStarMap() async {
    final stage = _activeStage;
    if (_disposed || stage == null) return;
    _starMapSliceDebounce?.cancel();
    _starMapSliceDebounce = null;
    await _refreshStarMap(stage.session.id, force: true);
  }

  Future<void> _refreshRecall(
    String sid, {
    bool showErrorNotice = false,
  }) async {
    final stage = _activeStage;
    if (_disposed || stage == null || stage.session.id != sid) return;
    await _refreshRecallInBackground(
      sid,
      _sessionEpoch,
      strict: stage.epistemicStrict,
      showErrorNotice: showErrorNotice,
    );
  }

  Future<void> updateToggles({
    String? activeModelId,
    bool? epistemicStrict,
    bool? autoExtractMemory,
    bool? enableAgentTools,
    bool? enableDirector,
    sdk.DirectorMode? directorMode,
    bool? directorPreview,
    List<sdk.DirectorNote>? directorNotes,
  }) async {
    final stage = _activeStage;
    if (stage == null) return;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final toggleEpoch = ++_toggleEpoch;
    _pendingToggleUpdates += 1;
    _stageSnapshotVersion += 1;
    final shouldClearPreview =
        (epistemicStrict != null && epistemicStrict != stage.epistemicStrict) ||
        enableDirector == false ||
        directorPreview == false ||
        (directorMode != null && directorMode != stage.directorMode) ||
        directorNotes != null;
    if (shouldClearPreview) {
      _clearDirectorPreview(notify: true, discardRemote: true);
    }
    final directorContextChanging =
        (epistemicStrict != null && epistemicStrict != stage.epistemicStrict) ||
        (directorMode != null && directorMode != stage.directorMode) ||
        (enableDirector != null && enableDirector != stage.enableDirector);
    if (directorContextChanging) {
      final willShowDirector =
          _policy.enableDirector && (enableDirector ?? stage.enableDirector);
      _invalidateDirectorContext(loading: willShowDirector, notify: true);
    }
    if (epistemicStrict == true) {
      _starMapViewerEntityId = null;
      _committedStarMapViewerEntityId = null;
      _selectedStarNodeId = null;
      _safeNotify();
    }
    var togglePersisted = false;
    try {
      await gateway.updateStageToggles(
        sid,
        activeModelId: activeModelId,
        epistemicStrict: epistemicStrict,
        autoExtractMemory: autoExtractMemory,
        enableAgentTools: enableAgentTools,
        enableDirector: enableDirector,
        directorMode: directorMode,
        directorPreview: directorPreview,
        directorNotes: directorNotes,
      );
      togglePersisted = true;
      if (!_ownsSession(sid, epoch) || toggleEpoch != _toggleEpoch) {
        return;
      }
      var next = await gateway.loadSession(sid);
      if (!_ownsSession(sid, epoch) || toggleEpoch != _toggleEpoch) {
        return;
      }
      if (activeModelId != null &&
          next.activeModelId == activeModelId &&
          !next.hasModelOverride) {
        next = next.copyWith(hasModelOverride: true);
      }
      _toggleEpoch += 1;
      _setActiveStage(next, resetBridge: false, preserveBackstage: true);
      _safeNotify();
    } catch (error) {
      if (togglePersisted &&
          epistemicStrict != null &&
          _ownsSession(sid, epoch) &&
          toggleEpoch == _toggleEpoch) {
        final cur = _activeStage!;
        if (cur.epistemicStrict != epistemicStrict) {
          final clearedMap = StarMapProjectionVm(
            nodes: const <StarMapNode>[],
            edges: const <StarMapEdge>[],
            minFloor: 1,
            maxFloor: cur.starMap.maxFloor > 0 ? cur.starMap.maxFloor : 1,
            clockLabel: cur.starMap.clockLabel,
          );
          _toggleEpoch += 1;
          _setActiveStage(
            cur.copyWith(
              epistemicStrict: epistemicStrict,
              starMap: clearedMap,
            ),
            resetBridge: false,
            preserveBackstage: false,
          );
          _safeNotify();
        }
      } else if (directorContextChanging &&
          _ownsSession(sid, epoch) &&
          toggleEpoch == _toggleEpoch) {
        _directorStateLoading = false;
        if (isDirectorDeskVisible) {
          unawaited(refreshDirectorState(silent: false));
        }
        _safeNotify();
      }
      if (!_disposed) shell.showNotice('更新剧目配置失败：$error');
    } finally {
      _pendingToggleUpdates -= 1;
    }
  }

  Future<void> updateClaim(
    String claimId, {
    String? value,
    bool? confirmed,
    bool? forget,
  }) async {
    final stage = _activeStage;
    if (stage == null) return;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    try {
      final next = await gateway.updateClaim(
        sid,
        claimId,
        value: value,
        confirmed: confirmed,
        forget: forget,
      );
      if (!_ownsSession(sid, epoch)) return;
      _applySameSessionSnapshot(next, toggleEpoch: toggleEpoch);
      _safeNotify();
    } catch (error) {
      if (!_disposed) shell.showNotice('更新认知事实失败：$error');
    }
  }

  Future<void> advanceOffscreenThread(String threadId) async {
    final stage = _activeStage;
    if (stage == null) return;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    try {
      final next = await gateway.advanceOffscreenThread(sid, threadId);
      if (!_ownsSession(sid, epoch)) return;
      _applySameSessionSnapshot(next, toggleEpoch: toggleEpoch);
      shell.showNotice('已结算离场局势并记录新线索');
      _safeNotify();
    } catch (error) {
      if (!_disposed) shell.showNotice('推进离场局势失败：$error');
    }
  }

  void toggleMicroFrontendExpanded() {
    _microFrontendExpanded = !_microFrontendExpanded;
    _safeNotify();
  }

  // ---- 划词配图 ----
  void enterAnnotationMode(String passageId) {
    _annotatingPassageId = passageId;
    _pendingSelections.clear();
    _activeSelectionId = null;
    _safeNotify();
  }

  void addSelection(String text, StoryTextRange range) {
    if (range.isEmpty) return;
    final id = 'sel_${DateTime.now().microsecondsSinceEpoch}';
    final preview = range.slice(text).trim();
    if (preview.isEmpty) return;
    _pendingSelections.add(
      StoryAnnotationAnchor(
        id: id,
        start: range.start,
        end: range.end,
        isSaved: false,
        preview: preview,
      ),
    );
    _activeSelectionId = id;
    _safeNotify();
  }

  void updateSelection(String selectionId, String text, StoryTextRange range) {
    final idx = _pendingSelections.indexWhere((s) => s.id == selectionId);
    if (idx < 0 || range.isEmpty) return;
    _pendingSelections[idx] = _pendingSelections[idx].copyWith(
      start: range.start,
      end: range.end,
      preview: range.slice(text).trim(),
    );
    _safeNotify();
  }

  void selectPendingChip(String selectionId) {
    _activeSelectionId = selectionId;
    _safeNotify();
  }

  void removePendingSelection(String selectionId) {
    _pendingSelections.removeWhere((s) => s.id == selectionId);
    if (_activeSelectionId == selectionId) {
      _activeSelectionId = _pendingSelections.isEmpty
          ? null
          : _pendingSelections.last.id;
    }
    _safeNotify();
  }

  void clearPendingSelections() {
    _pendingSelections.clear();
    _activeSelectionId = null;
    _safeNotify();
  }

  void setAnnotationIntent(StoryGenerationIntent intent) {
    _annotationIntent = intent;
    _safeNotify();
  }

  void setAnnotationModel(String modelId) {
    _annotationModelId = modelId;
    _annotationModelUserPicked = true;
    _safeNotify();
  }

  void cancelAnnotation() {
    if (_annotatingPassageId == null && _pendingSelections.isEmpty) return;
    _annotatingPassageId = null;
    _pendingSelections.clear();
    _activeSelectionId = null;
    _safeNotify();
  }

  Future<void> confirmIllustration({bool autoPick = false}) async {
    final stage = _activeStage;
    final pid = _annotatingPassageId;
    if (stage == null || pid == null) return;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    final picks = autoPick
        ? const <StoryAnnotationAnchor>[]
        : List<StoryAnnotationAnchor>.from(_pendingSelections);
    cancelAnnotation();

    final taskId = 'task_illus_$pid';
    shell.upsertTask(
      VelaRailTaskItem(
        id: taskId,
        sessionId: sid,
        title: '绘制插画中…',
        kind: VelaIslandKind.image,
        detail: _annotationModelId,
      ),
    );
    var succeeded = false;
    try {
      final next = await gateway.generateIllustration(
        sid,
        passageId: pid,
        anchors: picks,
        intent: _annotationIntent,
        modelId: _annotationModelId,
      );
      succeeded = true;
      if (_ownsSession(sid, epoch)) {
        _applySameSessionSnapshot(
          next,
          toggleEpoch: toggleEpoch,
          refreshBackstage: false,
          preserveBackstage: true,
        );
        shell.showNotice(
          _policy.enableIllustrations ? '插画已落位到正文下方' : '插画已保存至媒体库',
        );
        _safeNotify();
      }
      onMediaChanged?.call();
    } catch (error) {
      if (!_disposed) shell.showNotice('生成插画失败：$error');
    } finally {
      if (!_disposed) {
        shell.completeTask(
          taskId,
          completionMessage: _policy.enableIllustrations
              ? '插画已就绪'
              : '插画已保存至媒体库',
          silent: !succeeded,
        );
      }
    }
  }

  Future<bool> refineIllustration({
    required String illustrationId,
    required String parentCandidateId,
    required String promptDraft,
    required String modelName,
    required String styleName,
    required bool hasMask,
    Uint8List? maskPngBytes,
    String? referenceAssetId,
  }) async {
    final stage = _activeStage;
    if (stage == null) return false;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    const taskId = 'task_refine';

    shell.upsertTask(
      VelaRailTaskItem(
        id: taskId,
        kind: VelaIslandKind.image,
        sessionId: sid,
        title: hasMask ? '局部重绘中…' : '润色插画中…',
        detail: '$modelName · $styleName',
      ),
    );
    var succeeded = false;
    try {
      final next = await gateway.refineIllustration(
        sid,
        illustrationId: illustrationId,
        parentCandidateId: parentCandidateId,
        promptDraft: promptDraft,
        modelName: modelName,
        styleName: styleName,
        hasMask: hasMask,
        maskPngBytes: maskPngBytes,
        referenceAssetId: referenceAssetId,
      );
      succeeded = true;
      if (_ownsSession(sid, epoch)) {
        _applySameSessionSnapshot(
          next,
          toggleEpoch: toggleEpoch,
          refreshBackstage: false,
          preserveBackstage: true,
        );
        shell.showNotice(hasMask ? '已生成局部重绘新候选并保留血缘' : '已生成润色新候选并保留血缘');
        _safeNotify();
      }
      onMediaChanged?.call();
    } catch (error) {
      if (!_disposed) shell.showNotice('修图失败：$error');
    } finally {
      if (!_disposed) {
        shell.completeTask(
          taskId,
          completionMessage: succeeded ? '插画已就绪' : null,
          silent: !succeeded,
        );
      }
    }
    return succeeded;
  }

  Future<void> selectIllustrationCandidate(String candidateId) async {
    final stage = _activeStage;
    if (stage == null) return;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    try {
      final next = await gateway.selectIllustrationCandidate(sid, candidateId);
      if (_ownsSession(sid, epoch)) {
        _applySameSessionSnapshot(
          next,
          toggleEpoch: toggleEpoch,
          refreshBackstage: false,
          preserveBackstage: true,
        );
        _safeNotify();
      }
    } catch (_) {}
  }

  Future<void> toggleIllustrationFavorite(String candidateId) async {
    final stage = _activeStage;
    if (stage == null) return;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    try {
      final next = await gateway.toggleIllustrationFavorite(sid, candidateId);
      if (_ownsSession(sid, epoch)) {
        _applySameSessionSnapshot(
          next,
          toggleEpoch: toggleEpoch,
          refreshBackstage: false,
          preserveBackstage: true,
        );
        _safeNotify();
      }
      onMediaChanged?.call();
    } catch (error) {
      if (!_disposed) shell.showNotice('更新收藏失败：$error');
    }
  }

  // ---- 原位 60fps 扫光朗读 + 真实音频 + 跨句/跨楼连播 ----

  void toggleSpeakPassage(String passageId) {
    if (_speakingPassageId == passageId) {
      stopAudio();
      return;
    }
    unawaited(_startSpeakingPassage(passageId));
  }

  Future<void> _startSpeakingPassage(
    String passageId, {
    bool forceRegenerate = false,
    String? ttsProfileId,
    String? voice,
  }) async {
    final stage = _activeStage;
    if (stage == null) return;
    final passage = stage.passages.where((p) => p.id == passageId).firstOrNull;
    if (passage == null) return;

    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    _pauseTimer?.cancel();
    _audioWindow?.close();
    _audioWindow = null;
    karaokeClock.reset();
    final token = ++_audioToken;

    await _audioPlayer.stop();
    if (_disposed || token != _audioToken || !_ownsSession(sid, epoch)) return;

    _speakingPassageId = passage.id;
    _speakingSegments = passage.audioSegments.isNotEmpty
        ? List.of(passage.audioSegments)
        : <AudioLineVm>[
            passage.audioLine ??
                AudioLineVm(
                  id: 'aud_${passage.id}',
                  passageId: passage.id,
                  speakerName: passage.speakerName ?? '旁白',
                  voiceName: '默认声线',
                  duration: Duration(
                    seconds: (passage.content.length / 5).ceil().clamp(3, 25),
                  ),
                  text: passage.content,
                ),
          ];
    _speakingSegmentIndex = 0;

    final initialSeg = _speakingSegments.first;
    // 若已有就绪音频字节则立刻播放；否则先启动扫光时钟并尝试后台合成真实音频
    if (!forceRegenerate && _speakingSegments.every((s) => s.assetId != null)) {
      await _playActiveSegment(token: token, sessionId: sid, epoch: epoch);
      return;
    }

    karaokeClock.syncAudioPosition(
      Duration.zero,
      initialSeg.duration,
      playing: false,
      playbackRate: _playbackRate,
    );
    _audioLoading = true;
    _safeNotify();

    final previousTaskId = _activeAudioTaskId;
    if (previousTaskId != null) {
      _activeAudioTaskId = null;
      shell.completeTask(previousTaskId, silent: true);
    }
    final audioTaskId = 'task_audio_${passage.id}_$token';
    _activeAudioTaskId = audioTaskId;
    shell.upsertTask(
      VelaRailTaskItem(
        id: audioTaskId,
        sessionId: sid,
        title: '合成语音中…',
        kind: VelaIslandKind.audio,
        detail: passage.speakerName ?? '旁白',
      ),
    );
    var audioSynthesized = false;
    try {
      final prepared = await gateway.prepareAndSynthesizeAudio(
        sid,
        passage.id,
        force: forceRegenerate,
        ttsProfileId: ttsProfileId,
        voice: voice,
      );
      if (_disposed || token != _audioToken || !_ownsSession(sid, epoch)) {
        return;
      }
      if (prepared.isNotEmpty) {
        audioSynthesized = true;
        _speakingSegments = List.of(prepared);
        _audioWindow = AudioLookahead(_speakingSegments);
        _speakingSegmentIndex = 0;
        await _playActiveSegment(token: token, sessionId: sid, epoch: epoch);
      } else {
        stopAudio();
        shell.showNotice('暂无可朗读的台词');
      }
    } catch (error) {
      if (_disposed || token != _audioToken) return;
      stopAudio();
      shell.showNotice('语音未就绪：$error');
    } finally {
      if (_activeAudioTaskId == audioTaskId) {
        _activeAudioTaskId = null;
      }
      if (!_disposed) {
        shell.completeTask(
          audioTaskId,
          completionMessage: audioSynthesized ? '语音已就绪' : null,
          silent: !audioSynthesized,
        );
      }
    }
  }

  Future<void> _playActiveSegment({
    required int token,
    required String sessionId,
    required int epoch,
  }) async {
    if (_disposed || token != _audioToken || !_ownsSession(sessionId, epoch)) {
      return;
    }
    if (_speakingSegmentIndex >= _speakingSegments.length) return;
    final index = _speakingSegmentIndex;
    final window = _audioWindow;
    var seg = _speakingSegments[index];
    if (window != null) {
      try {
        seg = await window.ready(index);
      } catch (error) {
        if (token == _audioToken && !_disposed) {
          stopAudio();
          shell.showNotice('配音中断：$error');
        }
        return;
      }
      if (token != _audioToken ||
          _disposed ||
          !_ownsSession(sessionId, epoch)) {
        return;
      }
    }
    _audioLoading = false;

    final assetId = seg.assetId;
    if (window != null && index == 0 && assetId != null && assetId.isNotEmpty) {
      // 未完成的预取属于本次播放，不能把合成回调带入下次播放。
      final complete = _speakingSegments.every(
        (s) => s.assetId?.isNotEmpty == true,
      );
      final stage = _activeStage!;
      _activeStage = stage.copyWith(
        passages: [
          for (final p in stage.passages)
            if (p.id == seg.passageId)
              p.copyWith(
                clearAudioLine: !complete,
                audioLine: complete ? _speakingSegments.first : null,
                audioSegments: complete ? List.of(_speakingSegments) : const [],
              )
            else
              p,
        ],
      );
    }
    if (assetId != null && assetId.isNotEmpty) {
      final bytes = await gateway.readAssetBytes(assetId);
      if (_disposed ||
          token != _audioToken ||
          !_ownsSession(sessionId, epoch)) {
        return;
      }
      if (bytes != null && bytes.isNotEmpty) {
        final startedReal = await _audioPlayer.playBytes(
          bytes,
          mimeType: seg.mimeType,
          playbackRate: _playbackRate,
        );
        if (_disposed || token != _audioToken) return;
        if (startedReal) {
          window?.prefetch(index);
          karaokeClock.syncAudioPosition(
            Duration.zero,
            seg.duration,
            playing: true,
            playbackRate: _playbackRate,
          );
          _safeNotify();
          return;
        }
      }
    }

    window?.prefetch(index);
    // 演示或无音频插件回退：由舞台级常驻 Ticker 精确推进扫光并在句末自动连播
    karaokeClock.syncAudioPosition(
      Duration.zero,
      seg.duration > Duration.zero ? seg.duration : const Duration(seconds: 7),
      playing: true,
      playbackRate: _playbackRate,
    );
    _safeNotify();
  }

  void _onKaraokeClockCompleted() {
    if (_disposed || _speakingPassageId == null) return;
    // 若真实音频播放器仍在播放，由真实音频完成事件驱动翻页，避免提前切句
    if (_audioPlayer.hasActiveRealAudio) return;
    _advanceToNextAudio();
  }

  void _onRealAudioCompleted() {
    if (_disposed || _speakingPassageId == null) return;
    _advanceToNextAudio();
  }

  void _advanceToNextAudio() {
    if (_pauseTimer?.isActive == true) return;
    karaokeClock.pause();
    _pauseTimer = Timer(const Duration(milliseconds: 160), _afterAudioPause);
  }

  void _afterAudioPause() {
    if (_disposed) return;
    final stage = _activeStage;
    final pid = _speakingPassageId;
    if (stage == null || pid == null) return;

    // 1. 先续播本楼下一句
    if (_speakingSegmentIndex + 1 < _speakingSegments.length) {
      _speakingSegmentIndex += 1;
      _audioLoading = true;
      karaokeClock.reset();
      _safeNotify();
      unawaited(
        _playActiveSegment(
          token: _audioToken,
          sessionId: stage.session.id,
          epoch: _sessionEpoch,
        ),
      );
      return;
    }

    // 2. 开启连播时自动顺延下一楼
    if (_continuousPlay) {
      final idx = stage.passages.indexWhere((p) => p.id == pid);
      if (idx >= 0 && idx + 1 < stage.passages.length) {
        final nextPassage = stage.passages[idx + 1];
        unawaited(_startSpeakingPassage(nextPassage.id));
        return;
      }
    }

    // 3. 全部播完安静停表
    stopAudio();
  }

  void togglePlayPauseAudio() {
    if (_speakingPassageId == null || _audioLoading) return;
    if (karaokeClock.isPlaying) {
      karaokeClock.pause();
      unawaited(_audioPlayer.pause());
    } else {
      karaokeClock.resume();
      unawaited(_audioPlayer.resume());
    }
    _safeNotify();
  }

  void toggleContinuousPlay() {
    _continuousPlay = !_continuousPlay;
    _safeNotify();
  }

  void regenerateCurrentVoice() {
    final pid = _speakingPassageId;
    if (pid == null) return;
    shell.showNotice('正在重新合成当前句语音');
    unawaited(_startSpeakingPassage(pid, forceRegenerate: true));
  }

  Future<void> resynthesizeCurrentWithProfile(
    TtsProfileVm profile, {
    String? sessionId,
    String? passageId,
    int? expectedAudioToken,
  }) async {
    final activeSid = _activeStage?.session.id;
    final pid = passageId ?? _speakingPassageId;
    if (pid == null || activeSid == null) return;
    if (sessionId != null && activeSid != sessionId) return;
    if (expectedAudioToken != null &&
        (_audioToken != expectedAudioToken || _speakingPassageId != pid)) {
      return;
    }
    await _startSpeakingPassage(
      pid,
      forceRegenerate: true,
      ttsProfileId: profile.id,
      voice: profile.voiceId.trim().isNotEmpty
          ? profile.voiceId.trim()
          : profile.name,
    );
  }

  Future<void> updateCurrentAudioLine({
    String? expressiveText,
    String? emotion,
    String? direction,
    bool resynthesize = false,
  }) async {
    final stageAtStart = _activeStage;
    final current = activeAudioLine;
    final pid = _speakingPassageId;
    if (stageAtStart == null || current == null || pid == null) return;
    final sid = stageAtStart.session.id;
    final epoch = _sessionEpoch;
    final token = _audioToken;
    final targetId = current.annotationId ?? current.id;
    try {
      final updated = await gateway.updateAudioLine(
        targetId,
        expressiveText: expressiveText,
        emotion: emotion,
        direction: direction,
      );
      if (_disposed || !_ownsSession(sid, epoch)) return;
      final merged = (updated ?? current).copyWith(
        spokenText: current.spokenText,
        expressiveText: expressiveText ?? updated?.expressiveText,
        emotion: emotion ?? updated?.emotion ?? current.emotion,
        direction: direction ?? updated?.direction ?? current.direction,
        voiceName: current.voiceName,
        speakerName: current.speakerName,
        duration: current.duration,
        assetId: current.assetId,
        annotationId: targetId,
      );

      bool matchesTarget(AudioLineVm line) =>
          (line.annotationId != null && line.annotationId == targetId) ||
          line.id == targetId ||
          line.id == current.id;

      // 严格校验活跃播放令牌与目标 annotationId，仅更新匹配句段，绝不覆盖切句/切段后的当前索引
      final stillSamePlayback =
          token == _audioToken && _speakingPassageId == pid;
      if (stillSamePlayback && _speakingSegments.isNotEmpty) {
        final matchIdx = _speakingSegments.indexWhere(matchesTarget);
        if (matchIdx >= 0) {
          _speakingSegments[matchIdx] = merged;
        }
      }

      final stage = _activeStage;
      if (stage != null && stage.session.id == sid) {
        final nextPassages = stage.passages
            .map((p) {
              if (p.id != pid) return p;
              final nextSegments = p.audioSegments.isEmpty
                  ? p.audioSegments
                  : p.audioSegments
                        .map((seg) => matchesTarget(seg) ? merged : seg)
                        .toList(growable: false);
              final nextLine =
                  (p.audioLine != null && matchesTarget(p.audioLine!))
                  ? merged
                  : p.audioLine;
              return p.copyWith(
                audioLine: nextLine,
                audioSegments: nextSegments,
              );
            })
            .toList(growable: false);
        _activeStage = stage.copyWith(passages: nextPassages);
      }

      shell.showNotice('已保存表现台词标注');
      _safeNotify();
      final currentActive = activeAudioLine;
      final currentActiveId = currentActive == null
          ? null
          : (currentActive.annotationId ?? currentActive.id);
      if (resynthesize && stillSamePlayback && currentActiveId == targetId) {
        unawaited(_startSpeakingPassage(pid, forceRegenerate: true));
      }
    } catch (error) {
      if (!_disposed && _ownsSession(sid, epoch)) {
        shell.showNotice('更新表现台词失败：$error');
      }
    }
  }

  void stopAudio() {
    _pauseTimer?.cancel();
    _audioWindow?.close();
    _audioWindow = null;
    _audioToken += 1;
    unawaited(_audioPlayer.stop());
    final activeTaskId = _activeAudioTaskId;
    _activeAudioTaskId = null;
    if (activeTaskId != null) {
      shell.completeTask(activeTaskId, silent: true);
    }
    if (_speakingPassageId == null && !_audioLoading) return;
    _speakingPassageId = null;
    _speakingSegments = const <AudioLineVm>[];
    _speakingSegmentIndex = 0;
    _audioLoading = false;
    karaokeClock.reset();
    _safeNotify();
  }

  // ---- 幕后抽屉与记忆星图 ----
  void setBackstageTab(int index) {
    _backstageTabIndex = index.clamp(0, 4);
    if (_backstageTabIndex == 4 && isDirectorDeskVisible) {
      unawaited(refreshDirectorState(silent: _directorState != null));
    }
    _safeNotify();
  }

  void setStarMapFloorSlice(int? floor) {
    final stage = _activeStage;
    if (stage == null) return;
    final normalized = (floor != null && floor >= _starMapHeadMaxFloor)
        ? null
        : floor;
    if (normalized == _starMapFloorSlice && _starMapError == null) return;
    _selectedStarNodeId = null;
    _starMapFloorSlice = normalized;
    _starMapSliceDebounce?.cancel();
    _starMapRequestToken += 1;
    _starMapError = null;
    _starMapLoading = true;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final strict = stage.epistemicStrict;
    final targetFloor = normalized;
    final viewerId = strict ? null : _starMapViewerEntityId;
    _safeNotify();
    _starMapSliceDebounce = Timer(const Duration(milliseconds: 100), () {
      _starMapSliceDebounce = null;
      if (_disposed ||
          !_ownsSession(sid, epoch) ||
          _activeStage!.epistemicStrict != strict ||
          _starMapFloorSlice != targetFloor ||
          _starMapViewerEntityId != viewerId) {
        return;
      }
      unawaited(
        _refreshStarMapInBackground(
          sid,
          epoch,
          strict: strict,
          maxDepth: targetFloor,
          viewerEntityId: viewerId,
          force: true,
        ),
      );
    });
  }

  void setStarMapViewerEntityId(String? entityId) {
    final stage = _activeStage;
    if (_disposed || stage == null) return;
    if (stage.epistemicStrict) {
      if (_starMapViewerEntityId != null ||
          _committedStarMapViewerEntityId != null) {
        _starMapViewerEntityId = null;
        _committedStarMapViewerEntityId = null;
        _selectedStarNodeId = null;
        _safeNotify();
      }
      return;
    }
    final normalized = _normalizeViewerEntityId(entityId);
    if (normalized == _starMapViewerEntityId && _starMapError == null) return;
    _selectedStarNodeId = null;
    _starMapViewerEntityId = normalized;
    _starMapSliceDebounce?.cancel();
    _starMapSliceDebounce = null;
    _safeNotify();
    unawaited(
      _refreshStarMapInBackground(
        stage.session.id,
        _sessionEpoch,
        strict: false,
        maxDepth: _starMapFloorSlice,
        viewerEntityId: normalized,
        force: true,
      ),
    );
  }

  Future<void> _mutateEntityBelief({
    required String entityId,
    required Future<void> Function(String sid) invoke,
  }) async {
    final stage = _activeStage;
    if (_disposed ||
        stage == null ||
        _switchingSession ||
        stage.epistemicStrict ||
        _revisingBelief ||
        _starMapViewerEntityId == null ||
        _starMapViewerEntityId != entityId ||
        isStarMapLensPending ||
        _starMapLoading ||
        _starMapError != null ||
        _starMapFloorSlice != null ||
        _committedStarMapFloorSlice != null) {
      return;
    }
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final toggleEpoch = _toggleEpoch;
    final viewerId = _starMapViewerEntityId;
    _revisingBelief = true;
    _safeNotify();
    try {
      await invoke(sid);
      if (_disposed ||
          !_ownsSession(sid, epoch) ||
          _activeStage!.epistemicStrict ||
          _pendingToggleUpdates > 0 ||
          toggleEpoch != _toggleEpoch) {
        return;
      }
      if (_policy.enableSilentHistorian &&
          _starMapViewerEntityId == viewerId &&
          _starMapFloorSlice == null) {
        await _refreshStarMapInBackground(
          sid,
          epoch,
          strict: false,
          maxDepth: null,
          viewerEntityId: viewerId,
          force: true,
          silent: true,
        );
      }
    } catch (error) {
      if (!_disposed &&
          _ownsSession(sid, epoch) &&
          !_activeStage!.epistemicStrict &&
          _pendingToggleUpdates == 0 &&
          toggleEpoch == _toggleEpoch &&
          _starMapViewerEntityId == viewerId &&
          _starMapFloorSlice == null) {
        shell.showNotice('调整角色认知失败：$error');
      }
    } finally {
      if (epoch == _sessionEpoch) {
        _revisingBelief = false;
        _safeNotify();
      }
    }
  }

  Future<void> forgetClaimForEntity(String entityId, String claimId) =>
      _mutateEntityBelief(
        entityId: entityId,
        invoke: (sid) => gateway.forgetClaimForEntity(sid, entityId, claimId),
      );

  Future<void> reviseEntityBelief(
    String entityId,
    String claimId, {
    required sdk.Attitude attitude,
    String? believedValue,
  }) => _mutateEntityBelief(
    entityId: entityId,
    invoke: (sid) => gateway.reviseEntityBelief(
      sid,
      entityId,
      claimId,
      attitude: attitude,
      believedValue: believedValue,
    ),
  );

  void selectStarNode(String? nodeId) {
    final stage = _activeStage;
    if (stage != null && stage.epistemicStrict && nodeId != null) {
      final match = stage.starMap.nodes
          .where((n) => n.id == nodeId)
          .firstOrNull;
      if (match != null && !match.isKnownToActor) return;
    }
    _selectedStarNodeId = nodeId;
    _safeNotify();
  }

  void _refreshAfterBackfill(String sid, int epoch, int snapshotVersion) {
    if (_disposed ||
        !_ownsSession(sid, epoch) ||
        _pendingToggleUpdates > 0 ||
        snapshotVersion != _stageSnapshotVersion) {
      return;
    }
    if (_policy.enableSilentHistorian) {
      unawaited(_refreshStarMap(sid));
    }
    if (_isGenerating) return;
    unawaited(
      gateway
          .loadSession(sid)
          .then((fresh) {
            if (_disposed ||
                !_ownsSession(sid, epoch) ||
                _isGenerating ||
                _pendingToggleUpdates > 0 ||
                snapshotVersion != _stageSnapshotVersion ||
                fresh.epistemicStrict != _activeStage!.epistemicStrict) {
              return;
            }
            final cur = _activeStage!;
            final syncedHead = fresh.resolvedHeadCommitId;
            final syncedMicro = _microStateWithKvRevision(
              cur.copyWith(
                headCommitId: syncedHead,
                microFrontendState: fresh.microFrontendState,
              ),
            );
            _activeStage = cur.copyWith(
              session: cur.session.copyWith(
                clockLabel: fresh.session.clockLabel,
              ),
              trackers: fresh.trackers,
              inventory: fresh.inventory,
              entities: fresh.entities,
              claims: fresh.claims,
              threads: fresh.threads,
              headCommitId: syncedHead,
              microFrontendState: syncedMicro,
            );
            _cardBridge.updateState(syncedMicro);
            _safeNotify();
          })
          .catchError((_) {}),
    );
  }

  Future<({bool ok, String? errorCode, bool cancelled})> _runSingleBackfill(
    String nodeId, {
    required bool force,
    required bool refreshAfter,
  }) async {
    final stage = _activeStage;
    if (_disposed || stage == null || _switchingSession) {
      return (ok: false, errorCode: null, cancelled: true);
    }
    if (isNodeEvolving(nodeId)) {
      return (ok: false, errorCode: 'chronicle.busy', cancelled: false);
    }
    _backfillingNodeIds.add(nodeId);
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final snapshotVersion = _stageSnapshotVersion;
    _safeNotify();
    try {
      final meta = await gateway.backfillChronicle(sid, nodeId, force: force);
      if (_disposed || !_ownsSession(sid, epoch)) {
        return (ok: false, errorCode: null, cancelled: true);
      }
      _recentBackfillCompleted['$sid|$nodeId'] = DateTime.now();

      // 期间若发生正文编辑、切分支、切视角等快照推进，绝不以过期结果覆盖新舞台
      if (_pendingToggleUpdates == 0 &&
          snapshotVersion == _stageSnapshotVersion) {
        final mappedEvo = NativeVelariaGateway.mapNodeMeta(meta);
        final mappedStatus = NativeVelariaGateway.normalizeChronicleStatus(
          meta.chronicleStatus,
        );
        final current = _activeStage!;
        final nextPassages = current.passages
            .map(
              (p) => p.id == nodeId
                  ? p.copyWith(
                      evolution: mappedEvo,
                      clearEvolution: mappedEvo == null,
                      chronicleStatus: mappedStatus,
                      clearChronicleStatus: mappedStatus == null,
                    )
                  : p,
            )
            .toList(growable: false);
        _activeStage = current.copyWith(passages: nextPassages);
        _safeNotify();

        if (refreshAfter) {
          _refreshAfterBackfill(sid, epoch, snapshotVersion);
          shell.flashIslandCompletion(
            kind: VelaIslandKind.memory,
            message: force ? '已完成重新抽取' : '已完成记忆补抽',
          );
        }
      }
      return (ok: true, errorCode: null, cancelled: false);
    } catch (error) {
      final apiErr = extractApiError(error);
      final errorCode = apiErr?.code;
      final formatted = formatVelariaError(error);
      final isCancelled =
          errorCode == 'job.cancelled' ||
          errorCode == 'cancelled' ||
          apiErr?.message.trim().toLowerCase() == 'cancelled' ||
          formatted.trim().toLowerCase() == 'cancelled';
      if (_ownsSession(sid, epoch)) {
        _recentBackfillCompleted['$sid|$nodeId'] = DateTime.now();
        if (!isCancelled &&
            errorCode != 'generation.stale' &&
            _pendingToggleUpdates == 0 &&
            snapshotVersion == _stageSnapshotVersion) {
          final cur = _activeStage!;
          final nextPassages = cur.passages
              .map((p) {
                if (p.id != nodeId) return p;
                final prevStatus = p.effectiveChronicleStatus;
                final nextStatus = prevStatus ?? 'failed';
                final nextEvo = (p.evolution ?? const EvolutionSummaryVm())
                    .copyWith(
                      chronicleStatus: nextStatus,
                      chronicleError: formatted,
                    );
                return p.copyWith(
                  chronicleStatus: nextStatus,
                  evolution: nextEvo,
                );
              })
              .toList(growable: false);
          _activeStage = cur.copyWith(passages: nextPassages);
        }
        if (refreshAfter && !isCancelled) {
          shell.showNotice('${force ? '重新抽取' : '补抽记忆'}失败：$formatted');
        }
      }
      return (ok: false, errorCode: errorCode, cancelled: isCancelled);
    } finally {
      if (!_disposed && _sessionEpoch == epoch) {
        _backfillingNodeIds.remove(nodeId);
        _evolvingNodeIds.remove(nodeId);
        _safeNotify();
      }
    }
  }

  Future<bool> backfillChronicle(String nodeId, {bool force = false}) async {
    final stage = _activeStage;
    if (_disposed || stage == null || _switchingSession) return false;
    if (_isGenerating) {
      shell.showNotice('正文生成中，请稍后补抽');
      return false;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍后补抽');
      return false;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍后补抽');
      return false;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      return false;
    }
    if (isNodeEvolving(nodeId)) return false;
    if (isAnyBackfillRunning) {
      shell.showNotice('已有补抽进行中，请稍候');
      return false;
    }
    final result = await _runSingleBackfill(
      nodeId,
      force: force,
      refreshAfter: true,
    );
    return result.ok;
  }

  Future<void> backfillAllPendingChronicles() async {
    final stage = _activeStage;
    if (_disposed || stage == null || _switchingSession) return;
    if (_isGenerating) {
      shell.showNotice('正文生成中，请稍后补抽');
      return;
    }
    if (_isSwitchingReplyVariant) {
      shell.showNotice('正在切换回复版本，请稍后补抽');
      return;
    }
    if (_isMutatingPassage) {
      shell.showNotice('正在更新正文，请稍后补抽');
      return;
    }
    if (_stageSyncPending) {
      shell.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(resyncActiveStage());
      return;
    }
    if (_isBatchBackfilling) return;
    if (_backfillingNodeIds.isNotEmpty) {
      shell.showNotice('已有补抽进行中，请稍候');
      return;
    }
    final targets = pendingBackfillPassages
        .map((p) => p.id)
        .toList(growable: false);
    if (targets.isEmpty) return;
    final sid = stage.session.id;
    final epoch = _sessionEpoch;
    final batchSnapshotVersion = _stageSnapshotVersion;
    _isBatchBackfilling = true;
    _batchBackfillDone = 0;
    _batchBackfillTotal = targets.length;
    _safeNotify();
    var succeededCount = 0;
    var processedCount = 0;
    String? abortReason;
    try {
      for (final nodeId in targets) {
        if (_disposed || !_ownsSession(sid, epoch)) break;
        if (_isGenerating) {
          final remaining = targets.length - processedCount;
          abortReason = '正文生成中，请稍后补抽（剩余 $remaining 层）';
          break;
        }
        final res = await _runSingleBackfill(
          nodeId,
          force: false,
          refreshAfter: false,
        );
        if (_disposed || !_ownsSession(sid, epoch)) break;
        processedCount += 1;
        if (res.ok) {
          succeededCount += 1;
        }
        _batchBackfillDone = processedCount;
        _safeNotify();
        final shouldAbort =
            res.cancelled ||
            res.errorCode == 'generation.stale' ||
            res.errorCode == 'provider.auth' ||
            res.errorCode == 'provider.quota' ||
            res.errorCode == 'model.missing';
        if (shouldAbort) {
          final remaining = targets.length - processedCount;
          if (res.cancelled) {
            abortReason = remaining > 0
                ? '补抽已取消，剩余 $remaining 层未补抽'
                : '补抽已取消';
          } else if (res.errorCode == 'generation.stale') {
            abortReason = remaining > 0
                ? '分支状态已变化，已中止剩余 $remaining 层补抽'
                : '分支状态已变化，补抽已中止';
          } else if (res.errorCode == 'provider.auth') {
            abortReason = remaining > 0
                ? '鉴权失败，已中止剩余 $remaining 层补抽'
                : '鉴权失败，补抽已中止';
          } else if (res.errorCode == 'provider.quota') {
            abortReason = remaining > 0
                ? '额度不足，已中止剩余 $remaining 层补抽'
                : '额度不足，补抽已中止';
          } else if (res.errorCode == 'model.missing') {
            abortReason = remaining > 0
                ? '尚未配置可用模型，已中止剩余 $remaining 层补抽'
                : '尚未配置可用模型，补抽已中止';
          }
          break;
        }
      }
    } finally {
      if (!_disposed && _sessionEpoch == epoch) {
        _isBatchBackfilling = false;
        _batchBackfillDone = 0;
        _batchBackfillTotal = 0;
        _safeNotify();
        if (_ownsSession(sid, epoch)) {
          if (processedCount > 0) {
            _refreshAfterBackfill(sid, epoch, batchSnapshotVersion);
          }
          if (abortReason != null) {
            shell.showNotice(abortReason);
          } else if (succeededCount == targets.length) {
            shell.flashIslandCompletion(
              kind: VelaIslandKind.memory,
              message: '已完成全部记忆补抽',
            );
          } else if (succeededCount > 0) {
            final failedCount = targets.length - succeededCount;
            shell.showNotice('已完成 $succeededCount 层补抽，$failedCount 层失败');
          } else {
            shell.showNotice('批量补抽未完成，请检查模型配置后重试');
          }
        }
      }
    }
  }

  void triggerRecallRipple(
    RecallCandidateVm candidate, {
    bool focusStarMap = false,
  }) {
    final stage = _activeStage;
    if (stage == null) return;
    // 严格视角迷雾项不可跳转泄露真实星图节点
    if (stage.epistemicStrict && !candidate.knownToActor) return;
    final matchedNode = stage.starMap.nodes
        .where((n) => n.id == candidate.nodeId)
        .firstOrNull;
    if (matchedNode == null ||
        (stage.epistemicStrict && !matchedNode.isKnownToActor)) {
      return;
    }
    _rippleCounter += 1;
    _selectedStarNodeId = matchedNode.id;
    _activeRecallWave = stage.recallXRay.toRecallWave(
      overrideRecallId: 'ripple_$_rippleCounter',
      focusSeed: <String>{matchedNode.id},
    );
    if (focusStarMap) {
      _backstageTabIndex = 1;
    }
    _safeNotify();
  }

  @override
  void dispose() {
    stopGenerating();
    _closeSandbox();
    _disposed = true;
    _starMapSliceDebounce?.cancel();
    _starMapSliceDebounce = null;
    _backfillingNodeIds.clear();
    _evolvingNodeIds.clear();
    _recentBackfillCompleted.clear();
    _isBatchBackfilling = false;
    _batchBackfillDone = 0;
    _batchBackfillTotal = 0;
    _lastTurnFailure = null;
    _pauseTimer?.cancel();
    _audioWindow?.close();
    _stopLock?.cancel();
    _pacer.reset();
    _bgSub?.cancel();
    _kvSub?.cancel();
    shell.removeListener(_onShellChanged);
    karaokeClock.onCompleted = null;
    karaokeClock.dispose();
    unawaited(_audioPlayer.dispose());
    _cardBridge.dispose();
    super.dispose();
  }
}

/// 域 2 · 资源库控制器：
/// - 统一收口角色、世界、风格与技艺、图片与音频；
/// - 批量移组撤销严格按移动 ID 仅恢复旧 `group`，绝不覆盖同期编辑的其他对象或其他字段；
/// - 筛选条件变更自动清理隐藏多选，防止误删不可见项；
/// - 支持 `Ctrl+K` 跨筛选自动复位直达。
class LibraryController extends ChangeNotifier {
  LibraryController({
    required this.gateway,
    required this.shell,
    this.onDataChanged,
    this.onMediaDeleted,
  });

  final VelariaGateway gateway;
  final AppShellController shell;
  VoidCallback? onDataChanged;
  VoidCallback? onMediaDeleted;

  bool _disposed = false;
  bool _isDeletingMedia = false;
  LibrarySection _section = LibrarySection.scenarios;
  String _selectedGroup = '全部';
  String _searchQuery = '';
  bool _batchMode = false;
  final Set<String> _selectedIds = <String>{};
  MediaFilterKind _mediaFilter = MediaFilterKind.all;

  List<CharacterVm> _characters = <CharacterVm>[];
  List<WorldVm> _worlds = <WorldVm>[];
  List<StyleVm> _styles = <StyleVm>[];
  List<SkillVm> _skills = <SkillVm>[];
  List<MediaItemVm> _media = <MediaItemVm>[];

  String? _activeCharacterId;
  String? _activeWorldId;
  String? _activeStyleId;
  String? _activeSkillId;
  bool _stylesTabIsSkill = false;
  bool Function()? workspaceDirty;
  Future<void> Function()? finishRehearsal;
  Future<bool> Function()? _confirmLeaveEditor;

  bool Function()? _editorDirty;
  bool get editorDirty => _editorDirty?.call() ?? false;

  // 列表按同步结果刷新。已删除项只留在有未保存改动的编辑器中。
  Object? _editorItem;
  T? resolveEditorItem<T extends Object>(T? selected, T? fallback) {
    final previous = _editorItem;
    if (selected == null && previous is T && editorDirty) return previous;
    final item = selected ?? fallback;
    _editorItem = item;
    return item;
  }

  void registerEditorGuard(
    Future<bool> Function() guard, {
    required bool Function() isDirty,
  }) {
    _editorDirty = isDirty;
    _confirmLeaveEditor = guard;
  }

  void unregisterEditorGuard(Future<bool> Function() guard) {
    if (_confirmLeaveEditor == guard) {
      _confirmLeaveEditor = null;
      _editorDirty = null;
    }
  }

  Future<bool> confirmLeaveEditor() async {
    final guard = _confirmLeaveEditor;
    if (guard == null) return true;
    return guard();
  }

  LibrarySection get section => _section;
  bool get isDeletingMedia => _isDeletingMedia;
  String get selectedGroup => _selectedGroup;
  String get searchQuery => _searchQuery;
  bool get batchMode => _batchMode;
  Set<String> get selectedIds => Set<String>.unmodifiable(_selectedIds);
  MediaFilterKind get mediaFilter => _mediaFilter;

  List<CharacterVm> get characters =>
      List<CharacterVm>.unmodifiable(_characters);
  List<WorldVm> get worlds => List<WorldVm>.unmodifiable(_worlds);
  List<StyleVm> get styles => List<StyleVm>.unmodifiable(_styles);
  List<SkillVm> get skills => List<SkillVm>.unmodifiable(_skills);
  List<MediaItemVm> get media => List<MediaItemVm>.unmodifiable(_media);

  String? get activeCharacterId => _activeCharacterId;
  String? get activeWorldId => _activeWorldId;
  String? get activeStyleId => _activeStyleId;
  String? get activeSkillId => _activeSkillId;
  bool get stylesTabIsSkill => _stylesTabIsSkill;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  List<String> get availableGroups {
    final set = <String>{};
    switch (_section) {
      case LibrarySection.profiles:
      case LibrarySection.trash:
        break;
      case LibrarySection.scenarios:
        for (final entry in scenarios) {
          final group = entry.group?.trim() ?? '';
          set.add(group.isEmpty ? '未分组' : group);
        }
      case LibrarySection.characters:
        for (final c in _characters) {
          set.add(c.group.trim().isEmpty ? '未分组' : c.group.trim());
        }
      case LibrarySection.worlds:
        for (final w in _worlds) {
          set.add(w.group.trim().isEmpty ? '未分组' : w.group.trim());
        }
      case LibrarySection.stylesAndSkills:
        for (final s in _styles) {
          set.add(s.group.trim().isEmpty ? '未分组' : s.group.trim());
        }
        for (final k in _skills) {
          set.add(k.group.trim().isEmpty ? '未分组' : k.group.trim());
        }
      case LibrarySection.media:
        for (final m in _media) {
          set.add(m.group.trim().isEmpty ? '未分组' : m.group.trim());
        }
    }
    return <String>['全部', ...set];
  }

  List<Scenario> get filteredScenarios => scenarios
      .where(
        (s) =>
            _matchesGroup(s.group ?? '') &&
            _matchesQuery(
              '${s.title} ${s.author} ${s.summary} ${s.tags.join(' ')}',
            ),
      )
      .toList();

  List<CharacterVm> get filteredCharacters => _characters
      .where((c) {
        if (!_matchesGroup(c.group)) return false;
        return _matchesQuery('${c.name} ${c.subtitle} ${c.profileMarkdown}');
      })
      .toList(growable: false);

  List<WorldVm> get filteredWorlds => _worlds
      .where((w) {
        if (!_matchesGroup(w.group)) return false;
        return _matchesQuery('${w.name} ${w.subtitle} ${w.premise}');
      })
      .toList(growable: false);

  List<StyleVm> get filteredStyles => _styles
      .where((s) {
        if (!_matchesGroup(s.group)) return false;
        return _matchesQuery('${s.name} ${s.summary} ${s.instructions}');
      })
      .toList(growable: false);

  List<SkillVm> get filteredSkills => _skills
      .where((k) {
        if (!_matchesGroup(k.group)) return false;
        return _matchesQuery('${k.name} ${k.triggerHint} ${k.instructions}');
      })
      .toList(growable: false);

  List<MediaItemVm> get filteredMedia => _media
      .where((m) {
        if (!_matchesGroup(m.group)) return false;
        if (!_matchesQuery('${m.title} ${m.subtitle} ${m.quote ?? ''}')) {
          return false;
        }
        return switch (_mediaFilter) {
          MediaFilterKind.all => true,
          MediaFilterKind.image => m.kind == MediaItemKind.image,
          MediaFilterKind.audio => m.kind == MediaItemKind.audio,
          MediaFilterKind.starred => m.isStarred,
          MediaFilterKind.nsfw => m.isNsfw,
        };
      })
      .toList(growable: false);

  Set<String> _currentVisibleIds() {
    return switch (_section) {
      LibrarySection.profiles || LibrarySection.trash => <String>{},
      LibrarySection.scenarios => filteredScenarios.map((e) => e.id).toSet(),
      LibrarySection.characters => filteredCharacters.map((e) => e.id).toSet(),
      LibrarySection.worlds => filteredWorlds.map((e) => e.id).toSet(),
      LibrarySection.stylesAndSkills =>
        _stylesTabIsSkill
            ? filteredSkills.map((e) => e.id).toSet()
            : filteredStyles.map((e) => e.id).toSet(),
      LibrarySection.media => filteredMedia.map((e) => e.id).toSet(),
    };
  }

  /// 切换分组或搜索筛选后自动清除不在当前可见集中的勾选，防止误删隐藏项。
  void _pruneHiddenSelections() {
    if (_selectedIds.isEmpty) return;
    final visible = _currentVisibleIds();
    _selectedIds.removeWhere((id) => !visible.contains(id));
  }

  bool _matchesGroup(String rawGroup) {
    if (_selectedGroup == '全部') return true;
    final normalized = rawGroup.trim().isEmpty ? '未分组' : rawGroup.trim();
    return normalized == _selectedGroup;
  }

  bool _matchesQuery(String haystack) {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    return haystack.toLowerCase().contains(q);
  }

  Future<void> loadAll() async {
    await refreshScenarios();
    _characters = await gateway.listCharacters();
    _worlds = await gateway.listWorlds();
    _styles = await gateway.listStyles();
    _skills = await gateway.listSkills();
    _media = await gateway.listMedia();

    _activeCharacterId ??= _characters.isEmpty ? null : _characters.first.id;
    _activeWorldId ??= _worlds.isEmpty ? null : _worlds.first.id;
    _activeStyleId ??= _styles.isEmpty ? null : _styles.first.id;
    _activeSkillId ??= _skills.isEmpty ? null : _skills.first.id;
    _safeNotify();
  }

  Future<void> refreshMedia() async {
    _media = await gateway.listMedia();
    _pruneHiddenSelections();
    _safeNotify();
  }

  Future<void> refreshResource(sdk.ResourceKind kind) async {
    switch (kind) {
      case sdk.ResourceKind.scenario:
        scenarios = await gateway.listScenarios();
      case sdk.ResourceKind.playerProfile:
        playerProfiles = await gateway.listPlayerProfiles();
      case sdk.ResourceKind.character:
        _characters = await gateway.listCharacters();
      case sdk.ResourceKind.world:
        _worlds = await gateway.listWorlds();
      case sdk.ResourceKind.narrativeStyle:
        _styles = await gateway.listStyles();
      case sdk.ResourceKind.skill:
        _skills = await gateway.listSkills();
      default:
        return;
    }
    _pruneHiddenSelections();
    _safeNotify();
  }

  Future<void> refreshCharacters() async {
    _characters = await gateway.listCharacters();
    _pruneHiddenSelections();
    _safeNotify();
  }

  void setSection(LibrarySection next) {
    if (_section == next) return;
    _section = next;
    _searchQuery = '';
    _selectedGroup = '全部';
    _batchMode = false;
    _selectedIds.clear();
    _safeNotify();
  }

  void setGroup(String group) {
    _selectedGroup = group;
    _pruneHiddenSelections();
    _safeNotify();
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    _pruneHiddenSelections();
    _safeNotify();
  }

  void setMediaFilter(MediaFilterKind filter) {
    _mediaFilter = filter;
    _pruneHiddenSelections();
    _safeNotify();
  }

  void setStylesTabIsSkill(bool isSkill) {
    _stylesTabIsSkill = isSkill;
    _selectedIds.clear();
    _safeNotify();
  }

  void toggleBatchMode() {
    _batchMode = !_batchMode;
    _selectedIds.clear();
    _safeNotify();
  }

  void toggleSelectItem(String id) {
    if (!_selectedIds.remove(id)) {
      _selectedIds.add(id);
    }
    _safeNotify();
  }

  void selectCharacter(String? id) {
    _activeCharacterId = id;
    _safeNotify();
  }

  void selectWorld(String? id) {
    _activeWorldId = id;
    _safeNotify();
  }

  void selectStyle(String? id) {
    _activeStyleId = id;
    _safeNotify();
  }

  void selectSkill(String? id) {
    _activeSkillId = id;
    _safeNotify();
  }

  /// `Ctrl+K` 跨筛选直达：目标被当前分组或搜索隐藏时自动复位筛选，确保立即定位。
  void jumpToCharacter(String id) {
    _section = LibrarySection.characters;
    _batchMode = false;
    _selectedIds.clear();
    if (!filteredCharacters.any((c) => c.id == id)) {
      _selectedGroup = '全部';
      _searchQuery = '';
    }
    _activeCharacterId = id;
    _safeNotify();
  }

  void jumpToWorld(String id) {
    _section = LibrarySection.worlds;
    _batchMode = false;
    _selectedIds.clear();
    if (!filteredWorlds.any((w) => w.id == id)) {
      _selectedGroup = '全部';
      _searchQuery = '';
    }
    _activeWorldId = id;
    _safeNotify();
  }

  void jumpToSkill(String id) {
    _section = LibrarySection.stylesAndSkills;
    _stylesTabIsSkill = true;
    _batchMode = false;
    _selectedIds.clear();
    if (!filteredSkills.any((k) => k.id == id)) {
      _selectedGroup = '全部';
      _searchQuery = '';
    }
    _activeSkillId = id;
    _safeNotify();
  }

  void jumpToStyle(String id) {
    _section = LibrarySection.stylesAndSkills;
    _stylesTabIsSkill = false;
    _batchMode = false;
    _selectedIds.clear();
    if (!filteredStyles.any((s) => s.id == id)) {
      _selectedGroup = '全部';
      _searchQuery = '';
    }
    _activeStyleId = id;
    _safeNotify();
  }

  Future<void> saveCharacter(
    CharacterVm character, {
    bool select = true,
  }) async {
    final saved = await gateway.saveCharacter(character);
    _characters = await gateway.listCharacters();
    if (select) _activeCharacterId = saved.id;
    shell.showNotice('已保存演员「${saved.name}」');
    onDataChanged?.call();
    _safeNotify();
  }

  Future<void> createNewCharacter() async {
    final id = 'char_${DateTime.now().millisecondsSinceEpoch}';
    final created = CharacterVm(
      id: id,
      name: '未命名演员',
      subtitle: '新演员',
      group: _selectedGroup == '全部' ? '未分组' : _selectedGroup,
      profileMarkdown: '## 人物小传\n写下演员的核心性格与来历。',
      appearance: '清朗自然，细节待补充。',
      outfits: const <String, String>{'晨间': '素净常服', '雨夜': '深色外衣', '正装': '典雅礼服'},
      voiceName: '自然叙事音',
    );
    await saveCharacter(created);
    if (_searchQuery.trim().isNotEmpty &&
        !filteredCharacters.any((c) => c.id == _activeCharacterId)) {
      _searchQuery = '';
      _pruneHiddenSelections();
      _safeNotify();
    }
  }

  Future<void> saveWorld(WorldVm world, {bool select = true}) async {
    final saved = await gateway.saveWorld(world);
    _worlds = await gateway.listWorlds();
    if (select) _activeWorldId = saved.id;
    shell.showNotice('已保存世界「${saved.name}」');
    onDataChanged?.call();
    _safeNotify();
  }

  Future<void> createNewWorld() async {
    final id = 'world_${DateTime.now().millisecondsSinceEpoch}';
    final created = WorldVm(
      World(
        id: id,
        name: '未命名世界',
        group: _selectedGroup == '全部' ? '未分组' : _selectedGroup,
        premise: '写下这座城邦或时代的核心运行法则与氛围。',
      ),
    );
    await saveWorld(created);
    if (_searchQuery.trim().isNotEmpty &&
        !filteredWorlds.any((w) => w.id == _activeWorldId)) {
      _searchQuery = '';
      _pruneHiddenSelections();
      _safeNotify();
    }
  }

  Future<StyleCatalogVm> getStyleCatalog() => gateway.getStyleCatalog();
  Future<String> exportNarrativeStyle(String id) =>
      gateway.exportNarrativeStyle(id);
  Future<StyleVm> extractStyleFromSample(
    String sampleText, {
    String? name,
    String? profileId,
  }) => gateway.extractStyleFromSample(
    sampleText,
    name: name,
    profileId: profileId,
  );

  Future<void> importNarrativeStyle(String json) async {
    final saved = await gateway.importNarrativeStyle(json);
    _styles = await gateway.listStyles();
    jumpToStyle(saved.id);
    shell.showNotice('已导入「${saved.name}」');
  }

  Future<void> saveStyle(StyleVm style) async {
    final saved = await gateway.saveStyle(style);
    _styles = await gateway.listStyles();
    shell.showNotice('已保存叙事风格「${saved.name}」');
    if (style.id.isEmpty) {
      jumpToStyle(saved.id);
    } else {
      _activeStyleId = saved.id;
      _safeNotify();
    }
  }

  Future<void> saveSkill(SkillVm skill) async {
    final saved = await gateway.saveSkill(skill);
    _skills = await gateway.listSkills();
    _activeSkillId = saved.id;
    shell.showNotice('已保存 Agent 技艺「${saved.name}」');
    _safeNotify();
  }

  Future<void> createNewSkill() async {
    final id = 'skill_${DateTime.now().millisecondsSinceEpoch}';
    final created = SkillVm(
      id: id,
      name: '新 Agent 技艺',
      group: _selectedGroup == '全部' ? '未分组' : _selectedGroup,
      triggerHint: '何时按需读取本技艺的一句话提示',
      instructions: '# 规则要点\n- ',
    );
    await saveSkill(created);
    if (_searchQuery.trim().isNotEmpty &&
        !filteredSkills.any((k) => k.id == _activeSkillId)) {
      _searchQuery = '';
      _pruneHiddenSelections();
      _safeNotify();
    }
  }

  Future<void> toggleMediaFavorite(String mediaId) async {
    await gateway.toggleMediaFavorite(mediaId);
    _media = await gateway.listMedia();
    onDataChanged?.call();
    _safeNotify();
  }

  Future<void> setMediaNsfw(String mediaId, bool nsfw) async {
    await gateway.setMediaNsfw(mediaId, nsfw);
    _media = await gateway.listMedia();
    onDataChanged?.call();
    _safeNotify();
  }

  Future<void> assignMediaToCharacter({
    required String characterId,
    required String assetId,
    required bool asAvatar,
  }) async {
    await gateway.assignCharacterMedia(
      characterId: characterId,
      assetId: assetId,
      asAvatar: asAvatar,
    );
    _characters = await gateway.listCharacters();
    _media = await gateway.listMedia();
    final targetName = _characters
        .where((c) => c.id == characterId)
        .firstOrNull
        ?.name;
    shell.showNotice(
      asAvatar
          ? '已设为「${targetName ?? '角色'}」头像'
          : '已加入「${targetName ?? '角色'}」参考图',
    );
    onDataChanged?.call();
    _safeNotify();
  }

  Future<String> runAiCoCreator({
    required String kind,
    required String instruction,
    required String currentDraft,
  }) {
    return gateway.assistAuthoring(
      kind: kind,
      instruction: instruction,
      currentDraft: currentDraft,
    );
  }

  Future<ScenarioPackagePreview> inspectScenarioPackage(String path) =>
      gateway.inspectScenarioPackage(path);

  Future<PackageExportResult> exportScenarioPackage({
    required String outputPath,
    String? scenarioId,
    Scenario? scenario,
  }) => gateway.exportScenarioPackage(
    outputPath: outputPath,
    scenarioId: scenarioId,
    scenario: scenario,
  );

  Future<Scenario> importScenarioPackage(
    String path, {
    ScenarioImportMode mode = ScenarioImportMode.copy,
    String? targetScenarioId,
  }) async {
    final result = await gateway.importScenarioPackage(
      path,
      mode: mode,
      targetScenarioId: targetScenarioId,
    );
    await refreshScenarios();
    return result;
  }

  Future<void> removeScenarios(List<String> ids) async {
    try {
      await gateway.deleteScenarios(ids);
      shell.showUndo(
        message: '已移入回收站',
        onUndo: () async {
          for (final id in ids) {
            await gateway.restoreTrash(TrashKind.scenario, id);
          }
          await refreshScenarios();
        },
      );
    } finally {
      await refreshScenarios();
    }
  }

  List<Scenario> scenarios = const [];
  List<PlayerProfile> playerProfiles = const [];
  Future<void> refreshScenarios() async {
    final (scripts, profiles) = await (
      gateway.listScenarios(),
      gateway.listPlayerProfiles(),
    ).wait;
    scenarios = scripts;
    _pruneHiddenSelections();
    playerProfiles = profiles;
    _safeNotify();
  }

  Future<void> _restoreGroupsByIds(
    String resourceKind,
    Map<String, String> prevGroups,
  ) async {
    // 按原分组归类批量恢复，仅更新 `group` 字段，绝不覆盖任何其他对象或其他已编辑字段
    final byGroup = <String, List<String>>{};
    for (final entry in prevGroups.entries) {
      byGroup.putIfAbsent(entry.value, () => <String>[]).add(entry.key);
    }
    for (final entry in byGroup.entries) {
      await gateway.bulkUpdateResourceGroup(
        resourceKind: resourceKind,
        ids: entry.value,
        group: entry.key,
      );
    }
  }

  /// 批量移动到目标分组（严格按移动 ID 仅记录旧 `group` 并精准恢复）。
  Future<void> batchMoveToGroup(String targetGroup) async {
    final visible = _currentVisibleIds();
    final ids = _selectedIds.where(visible.contains).toList(growable: false);
    if (ids.isEmpty) return;
    final cleanGroup = targetGroup.trim().isEmpty ? '未分组' : targetGroup.trim();

    switch (_section) {
      case LibrarySection.profiles:
      case LibrarySection.trash:
        return;
      case LibrarySection.scenarios:
        final previous = {
          for (final s in scenarios.where((e) => ids.contains(e.id)))
            s.id: s.group ?? '',
        };
        await gateway.bulkUpdateResourceGroup(
          resourceKind: 'scenario',
          ids: ids,
          group: cleanGroup,
        );
        await refreshScenarios();
        shell.showUndo(
          message: '已移动 ${ids.length} 部剧本',
          onUndo: () async {
            await _restoreGroupsByIds('scenario', previous);
            await refreshScenarios();
          },
        );
      case LibrarySection.characters:
        final prevGroups = <String, String>{
          for (final c in _characters.where((e) => ids.contains(e.id)))
            c.id: c.group,
        };
        await gateway.bulkUpdateResourceGroup(
          resourceKind: 'character',
          ids: ids,
          group: cleanGroup,
        );
        _characters = await gateway.listCharacters();
        shell.showUndo(
          message: '已将 ${ids.length} 位角色移至「$cleanGroup」',
          onUndo: () async {
            await _restoreGroupsByIds('character', prevGroups);
            _characters = await gateway.listCharacters();
            _safeNotify();
          },
        );
      case LibrarySection.worlds:
        final prevGroups = <String, String>{
          for (final w in _worlds.where((e) => ids.contains(e.id)))
            w.id: w.group,
        };
        await gateway.bulkUpdateResourceGroup(
          resourceKind: 'world',
          ids: ids,
          group: cleanGroup,
        );
        _worlds = await gateway.listWorlds();
        shell.showUndo(
          message: '已将 ${ids.length} 个世界移至「$cleanGroup」',
          onUndo: () async {
            await _restoreGroupsByIds('world', prevGroups);
            _worlds = await gateway.listWorlds();
            _safeNotify();
          },
        );
      case LibrarySection.stylesAndSkills:
        if (_stylesTabIsSkill) {
          final prevGroups = <String, String>{
            for (final k in _skills.where((e) => ids.contains(e.id)))
              k.id: k.group,
          };
          await gateway.bulkUpdateResourceGroup(
            resourceKind: 'skill',
            ids: ids,
            group: cleanGroup,
          );
          _skills = await gateway.listSkills();
          shell.showUndo(
            message: '已将 ${ids.length} 项技艺移至「$cleanGroup」',
            onUndo: () async {
              await _restoreGroupsByIds('skill', prevGroups);
              _skills = await gateway.listSkills();
              _safeNotify();
            },
          );
        } else {
          final prevGroups = <String, String>{
            for (final s in _styles.where((e) => ids.contains(e.id)))
              s.id: s.group,
          };
          await gateway.bulkUpdateResourceGroup(
            resourceKind: 'style',
            ids: ids,
            group: cleanGroup,
          );
          _styles = await gateway.listStyles();
          shell.showUndo(
            message: '已将 ${ids.length} 项风格移至「$cleanGroup」',
            onUndo: () async {
              await _restoreGroupsByIds('style', prevGroups);
              _styles = await gateway.listStyles();
              _safeNotify();
            },
          );
        }
      case LibrarySection.media:
        final prevGroups = <String, String>{
          for (final m in _media.where((e) => ids.contains(e.id)))
            m.id: m.group,
        };
        await gateway.bulkUpdateResourceGroup(
          resourceKind: 'media',
          ids: ids,
          group: cleanGroup,
        );
        _media = await gateway.listMedia();
        shell.showUndo(
          message: '已将 ${ids.length} 项媒体移至「$cleanGroup」',
          onUndo: () async {
            await _restoreGroupsByIds('media', prevGroups);
            _media = await gateway.listMedia();
            _safeNotify();
          },
        );
    }

    _selectedIds.clear();
    _batchMode = false;
    _safeNotify();
  }

  /// 批量安全删除（解绑模板不毁历史故事，媒体仅移卡片不伤共享资产，附带 5 秒撤销条）。
  Future<void> batchSafeDelete() async {
    final visible = _currentVisibleIds();
    final ids = _selectedIds.where(visible.contains).toList(growable: false);
    if (ids.isEmpty) return;

    switch (_section) {
      case LibrarySection.profiles:
      case LibrarySection.trash:
        return;
      case LibrarySection.scenarios:
        await removeScenarios(ids);
      case LibrarySection.characters:
        final removed = _characters
            .where((c) => ids.contains(c.id))
            .toList(growable: false);
        await gateway.deleteCharacters(ids);
        _characters = await gateway.listCharacters();
        if (!_characters.any((c) => c.id == _activeCharacterId)) {
          _activeCharacterId = _characters.isEmpty
              ? null
              : _characters.first.id;
        }
        shell.showUndo(
          message: '已安全移除 ${removed.length} 位角色（历史剧目不受影响）',
          onUndo: () async {
            await gateway.restoreCharacters(removed);
            _characters = await gateway.listCharacters();
            _activeCharacterId ??= _characters.firstOrNull?.id;
            _safeNotify();
          },
        );
      case LibrarySection.worlds:
        final removed = _worlds
            .where((w) => ids.contains(w.id))
            .toList(growable: false);
        final removedIds = removed.map((w) => w.id).toSet();
        final prevCharWorlds = <String, String>{
          for (final c in _characters)
            if (c.defaultWorldId != null &&
                removedIds.contains(c.defaultWorldId))
              c.id: c.defaultWorldId!,
        };
        await gateway.deleteWorlds(ids);
        _worlds = await gateway.listWorlds();
        _characters = await gateway.listCharacters();
        if (!_worlds.any((w) => w.id == _activeWorldId)) {
          _activeWorldId = _worlds.isEmpty ? null : _worlds.first.id;
        }
        shell.showUndo(
          message: '已安全移除 ${removed.length} 个世界蓝本',
          onUndo: () async {
            await gateway.restoreWorlds(
              removed,
              previousCharacterWorldIds: prevCharWorlds,
            );
            _worlds = await gateway.listWorlds();
            _activeWorldId ??= _worlds.firstOrNull?.id;
            _characters = await gateway.listCharacters();
            onDataChanged?.call();
            _safeNotify();
          },
        );
      case LibrarySection.stylesAndSkills:
        if (_stylesTabIsSkill) {
          final removed = _skills
              .where((k) => ids.contains(k.id))
              .toList(growable: false);
          await gateway.deleteSkills(ids);
          _skills = await gateway.listSkills();
          shell.showUndo(
            message: '已移除 ${removed.length} 项 Agent 技艺',
            onUndo: () async {
              await gateway.restoreSkills(removed);
              _skills = await gateway.listSkills();
              _safeNotify();
            },
          );
        } else {
          final removed = _styles
              .where((s) => ids.contains(s.id))
              .toList(growable: false);
          await gateway.deleteStyles(ids);
          _styles = await gateway.listStyles();
          shell.showUndo(
            message: '已移除 ${removed.length} 项叙事风格',
            onUndo: () async {
              await gateway.restoreStyles(removed);
              _styles = await gateway.listStyles();
              _safeNotify();
            },
          );
        }
      case LibrarySection.media:
        if (_isDeletingMedia) return;
        final removed = _media
            .where((m) => ids.contains(m.id))
            .toList(growable: false);
        _isDeletingMedia = true;
        _safeNotify();
        const taskId = 'task_media_delete';
        shell.upsertTask(
          VelaRailTaskItem(
            id: taskId,
            title: '删除媒体中…',
            detail: '共 ${removed.length} 项媒体记录',
          ),
        );
        var succeeded = false;
        try {
          await gateway.deleteMediaCards(ids);
          if (_disposed) return;
          succeeded = true;
          _selectedIds.clear();
          _batchMode = false;
          shell.showNotice('已删除 ${removed.length} 项媒体记录');
        } catch (error) {
          if (!_disposed) {
            shell.showNotice('删除媒体记录失败：$error');
          }
        } finally {
          if (!_disposed) {
            try {
              final fresh = await gateway.listMedia();
              if (!_disposed) {
                _media = fresh;
                final liveIds = _media.map((m) => m.id).toSet();
                _selectedIds.removeWhere((id) => !liveIds.contains(id));
              }
            } catch (_) {}
          }
          _isDeletingMedia = false;
          if (!_disposed) {
            onDataChanged?.call();
            onMediaDeleted?.call();
            shell.completeTask(
              taskId,
              completionMessage: succeeded ? '已删除 ${removed.length} 项媒体' : null,
              silent: !succeeded,
            );
            _safeNotify();
          }
        }
        return;
    }

    _selectedIds.clear();
    _batchMode = false;
    onDataChanged?.call();
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 域 3 · 设置工坊控制器。
class SettingsController extends ChangeNotifier {
  SettingsController({
    required this.gateway,
    required this.shell,
    this.stageController,
    this.onDataRestored,
    this.onDataMerged,
    this.onResourceChanged,
    this.onMediaSettingsChanged,
    this.onImageProfilesChanged,
    this.onProvidersChanged,
    this.onProviderDeleted,
    this.onStorageCleaned,
  }) {
    _safetyEvents = gateway.backgroundEvents.listen((event) {
      if (event.kind == 'lan_sync_finished') {
        lastSync = event.syncSummary;
        shell.showNotice(event.errorMessage ?? '局域网同步完成');
        unawaited(getLanSyncStatus());
        _safeNotify();
      }
      if (event.kind == 'synced') unawaited(_afterMerge());
      if (event.kind == 'settings_changed' || event.kind == 'restored') {
        unawaited(_reloadPolicy());
      }
    });
  }

  late final StreamSubscription<GatewayBackgroundEvent> _safetyEvents;

  final VelariaGateway gateway;
  final AppShellController shell;
  final StageSessionController? stageController;
  VoidCallback? onDataRestored;
  final Future<void> Function()? onDataMerged;
  final Future<void> Function(sdk.ResourceKind)? onResourceChanged;
  ValueChanged<MediaSettingsVm>? onMediaSettingsChanged;
  ValueChanged<List<ImageProfileVm>>? onImageProfilesChanged;
  ValueChanged<List<ProviderVm>>? onProvidersChanged;
  Future<void> Function()? onProviderDeleted;
  VoidCallback? onStorageCleaned;

  bool _disposed = false;
  bool _providersLoaded = false;
  bool _isRunningGc = false;
  SettingsSection _section = SettingsSection.modelsAndMedia;
  bool _mobileInDetail = false;
  final List<Future<bool> Function()> _inlineEditorGuards =
      <Future<bool> Function()>[];

  void registerInlineEditorGuard(Future<bool> Function() guard) {
    if (!_inlineEditorGuards.contains(guard)) {
      _inlineEditorGuards.add(guard);
    }
  }

  void unregisterInlineEditorGuard(Future<bool> Function() guard) {
    _inlineEditorGuards.remove(guard);
  }

  Future<bool> confirmLeaveInlineEditor() async {
    for (final guard in List<Future<bool> Function()>.of(_inlineEditorGuards)) {
      if (!await guard()) return false;
    }
    return true;
  }

  List<ProviderVm> _providers = <ProviderVm>[];
  List<ImageConnectionVm> _imageConnections = <ImageConnectionVm>[];
  List<ImagePromptPresetVm> _imagePromptPresets = <ImagePromptPresetVm>[];
  List<ImageStylePresetVm> _imageStyles = <ImageStylePresetVm>[];
  List<ImageProfileVm> _imageProfiles = <ImageProfileVm>[];
  List<TtsProfileVm> _ttsProfiles = <TtsProfileVm>[];
  List<PluginGroup> _plugins = const [];
  List<ChangeLog> _changeLogs = const [];
  String? _changeLogsError;
  List<ExtensionPackVm> _extensions = const [];
  List<LifecycleHookVm> _lifecycleHooks = <LifecycleHookVm>[];
  MediaSettingsVm _mediaSettings = const MediaSettingsVm();
  NarrativePolicyVm _policy = const NarrativePolicyVm();
  StorageStatsVm _storage = const StorageStatsVm(
    storyKnowledgeBytes: 0,
    imageBytes: 0,
    audioBytes: 0,
    reclaimableCacheBytes: 0,
    mediaCount: 0,
    unreferencedAssetCount: 0,
  );
  RemoteMediaCacheStats? _remoteMediaCache;
  bool _remoteMediaCacheUnavailable = false;
  Future<void>? _remoteMediaCacheLoad;
  bool _isClearingRemoteMediaCache = false;
  WebDavConfigVm _webDav = const WebDavConfigVm(
    enabled: false,
    serverUrl: '',
    username: '',
    remotePath: '/VelariaBackups',
  );
  String? _lastBackupResult;
  String? _lastWebDavRestore;
  String? _duplicatingProfileId;
  bool _checkingAppUpdate = false;
  AppUpdateInfoVm? _appUpdateInfo;
  String? _appUpdateError;

  SettingsSection get section => _section;
  bool get mobileInDetail => _mobileInDetail;
  bool get providersLoaded => _providersLoaded;
  bool get isRunningGc => _isRunningGc;
  bool get isClearingRemoteMediaCache => _isClearingRemoteMediaCache;
  RemoteMediaCacheStats? get remoteMediaCache => _remoteMediaCache;
  bool get remoteMediaCacheUnavailable => _remoteMediaCacheUnavailable;
  bool isDuplicatingProfile(String profileId) =>
      _duplicatingProfileId == profileId;
  bool get checkingAppUpdate => _checkingAppUpdate;
  AppUpdateInfoVm? get appUpdateInfo => _appUpdateInfo;
  String? get appUpdateError => _appUpdateError;
  List<ProviderVm> get providers => List<ProviderVm>.unmodifiable(_providers);
  List<ImageConnectionVm> get imageConnections =>
      List<ImageConnectionVm>.unmodifiable(_imageConnections);
  List<ImagePromptPresetVm> get imagePromptPresets =>
      List<ImagePromptPresetVm>.unmodifiable(_imagePromptPresets);
  List<ImageStylePresetVm> get imageStyles =>
      List<ImageStylePresetVm>.unmodifiable(_imageStyles);
  List<ImageProfileVm> get imageProfiles =>
      List<ImageProfileVm>.unmodifiable(_imageProfiles);
  List<TtsProfileVm> get ttsProfiles =>
      List<TtsProfileVm>.unmodifiable(_ttsProfiles);
  List<PluginGroup> get plugins => _plugins;
  bool _extensionSheetWide = false;
  bool get extensionSheetWide => _extensionSheetWide;
  void setExtensionSheetWide(bool value) {
    if (_extensionSheetWide == value) return;
    _extensionSheetWide = value;
    _safeNotify();
  }

  void openExtensionsAndScriptsSettings() {
    setSection(SettingsSection.extensionsAndScripts);
    shell.selectDestination(VelaDestination.settings);
  }
  List<ChangeLog> get changeLogs => _changeLogs;
  String? get changeLogsError => _changeLogsError;
  List<ExtensionPackVm> get extensions => _extensions;
  List<QuickPhraseVm> get quickPhrases => gateway.quickPhrases;
  Future<void> saveQuickPhrases(List<QuickPhraseVm> phrases) async {
    await gateway.saveQuickPhrases(phrases);
    _safeNotify();
  }

  bool get safeMode => gateway.safeMode;
  bool savingSafety = false;
  Future<void> setSafeMode(bool value) async {
    if (savingSafety) return;
    savingSafety = true;
    _safeNotify();
    try {
      await gateway.setSafeMode(value);
      stageController?.syncStageSafety();
      stageController?._clearDirectorPreview(notify: true, discardRemote: true);
    } catch (e) {
      shell.showNotice('安全模式切换失败：$e');
    } finally {
      savingSafety = false;
      _safeNotify();
    }
  }

  List<ExtensionPackVm> get enabledSidebarExtensions => _extensions
      .where(
        (e) => !safeMode && e.enabled && e.slot == ExtensionSlotVm.sidebarPage,
      )
      .toList(growable: false);
  List<ExtensionPackVm> get enabledStageExtensions => _extensions
      .where(
        (e) => !safeMode && e.enabled && e.slot == ExtensionSlotVm.stagePanel,
      )
      .toList(growable: false);
  bool get hasFrozenSidebarExtensions =>
      safeMode &&
      _extensions.any(
        (e) => e.enabled && e.slot == ExtensionSlotVm.sidebarPage,
      );
  bool get hasFrozenStageExtensions =>
      safeMode &&
      _extensions.any(
        (e) => e.enabled && e.slot == ExtensionSlotVm.stagePanel,
      );
  List<LifecycleHookVm> get lifecycleHooks =>
      List<LifecycleHookVm>.unmodifiable(_lifecycleHooks);
  MediaSettingsVm get mediaSettings => _mediaSettings;
  NarrativePolicyVm get policy => _policy;
  StorageStatsVm get storage => _storage;
  WebDavConfigVm get webDav => _webDav;
  String? get lastBackupResult => _lastBackupResult;
  String? get lastWebDavRestore => _lastWebDavRestore;

  List<ProviderVm> providersOf(ProviderKind kind) =>
      _providers.where((p) => p.kind == kind).toList(growable: false);

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _loadWebDav({required bool remote}) async {
    final next = await gateway.loadWebDavConfig(includeSnapshots: remote);
    final sameFolder =
        next.serverUrl == _webDav.serverUrl &&
        next.username == _webDav.username &&
        next.remotePath == _webDav.remotePath;
    _webDav = !remote && sameFolder
        ? next.copyWith(
            snapshots: _webDav.snapshots,
            lastBackupLabel: _webDav.lastBackupLabel,
          )
        : next;
  }

  Future<void> loadAll({bool remote = true}) async {
    _providers = await gateway.listProviders();
    _providersLoaded = true;
    _imageConnections = await gateway.listImageConnections();
    _imagePromptPresets = await gateway.listImagePromptPresets();
    _imageStyles = await gateway.listImageStyles();
    _imageProfiles = await gateway.listImageProfiles();
    _ttsProfiles = await gateway.listTtsProfiles();
    await _loadPlugins();
    _mediaSettings = await gateway.loadMediaSettings();
    final previousPolicy = _policy;
    final nextPolicy = await gateway.loadNarrativePolicy();
    _applyPolicy(nextPolicy);
    _refreshRecallIfChanged(
      previousPolicy,
      nextPolicy,
      stageController?.activeStage?.session.id,
    );
    _storage = await gateway.loadStorageStats();
    await _loadWebDav(remote: remote);
    onProvidersChanged?.call(_providers);
    onMediaSettingsChanged?.call(_mediaSettings);
    onImageProfilesChanged?.call(_imageProfiles);
    _safeNotify();
  }

  void setSection(SettingsSection next, {bool enterMobileDetail = true}) {
    final changed = _section != next || _mobileInDetail != enterMobileDetail;
    if (changed) {
      _section = next;
      _mobileInDetail = enterMobileDetail;
      _safeNotify();
    }
    if (next == SettingsSection.backupAndStorage) {
      unawaited(refreshStorageStats(includeRemoteMediaCache: true));
    }
  }

  Future<void> refreshRemoteMediaCacheStats() {
    if (_isClearingRemoteMediaCache) return Future<void>.value();
    final inFlight = _remoteMediaCacheLoad;
    if (inFlight != null) return inFlight;
    final task = () async {
      try {
        final stats = await gateway.loadRemoteMediaCacheStats();
        if (_disposed || _isClearingRemoteMediaCache) return;
        _remoteMediaCache = stats;
        _remoteMediaCacheUnavailable = false;
        _safeNotify();
      } catch (_) {
        if (_disposed || _isClearingRemoteMediaCache) return;
        _remoteMediaCache = null;
        _remoteMediaCacheUnavailable = true;
        _safeNotify();
      } finally {
        _remoteMediaCacheLoad = null;
      }
    }();
    _remoteMediaCacheLoad = task;
    return task;
  }

  Future<StorageStatsVm?> refreshStorageStats({
    bool includeRemoteMediaCache = false,
  }) async {
    if (includeRemoteMediaCache) {
      unawaited(refreshRemoteMediaCacheStats());
    }
    try {
      final latest = await gateway.loadStorageStats();
      if (_disposed) return null;
      _storage = latest;
      _safeNotify();
      return _storage;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearRemoteMediaCache() async {
    if (_isClearingRemoteMediaCache) return;
    _isClearingRemoteMediaCache = true;
    _safeNotify();
    try {
      final cleared = await gateway.clearRemoteMediaCache();
      if (_disposed) return;
      _remoteMediaCache = const RemoteMediaCacheStats(
        fileCount: 0,
        totalBytes: 0,
      );
      _remoteMediaCacheUnavailable = false;
      shell.showNotice(
        cleared.fileCount > 0 || cleared.totalBytes > 0
            ? '已清理 ${cleared.fileCount} 项（释放 ${StorageStatsVm.formatBytes(cleared.totalBytes)}）'
            : '已清理远程图床缓存',
      );
      _safeNotify();
      try {
        final remaining = await gateway.loadRemoteMediaCacheStats();
        if (_disposed) return;
        _remoteMediaCache = remaining;
        _remoteMediaCacheUnavailable = false;
      } catch (_) {
        if (_disposed) return;
        _remoteMediaCache = null;
        _remoteMediaCacheUnavailable = true;
      }
    } catch (error) {
      if (!_disposed) {
        shell.showNotice('清理远程图床缓存失败：$error');
      }
    } finally {
      _isClearingRemoteMediaCache = false;
      _safeNotify();
    }
  }

  void exitMobileDetail() {
    if (!_mobileInDetail) return;
    _mobileInDetail = false;
    _safeNotify();
  }

  Future<String?> saveProvider(
    ProviderVm provider, {
    String? apiKeyPlaintext,
  }) async {
    try {
      await gateway.saveProvider(provider, apiKeyPlaintext: apiKeyPlaintext);
      _providers = await gateway.listProviders();
      _providersLoaded = true;
      onProvidersChanged?.call(_providers);
      shell.showNotice('已保存「${provider.name}」');
      _safeNotify();
      return null;
    } catch (error) {
      final msg = error is FormatException ? error.message : '$error';
      shell.showNotice('保存服务方案失败：$msg');
      return msg;
    }
  }

  Future<bool> deleteProvider(String id) async {
    try {
      await gateway.deleteProvider(id);
      _providers = await gateway.listProviders();
      _providersLoaded = true;
      onProvidersChanged?.call(_providers);
      await _reloadPolicy();
      await onProviderDeleted?.call();
      shell.showNotice('已删除服务方案');
      _safeNotify();
      return true;
    } catch (error) {
      shell.showNotice('删除服务方案失败：$error');
      return false;
    }
  }

  Future<void> setDefaultLlm(String providerId) async {
    final target = _providers
        .where((p) => p.kind == ProviderKind.llm && p.id == providerId)
        .firstOrNull;
    if (target == null || target.isDefault) return;
    await saveProvider(target.copyWith(isDefault: true));
  }

  Map<String, String> get modelBindings => _policy.modelBindings;

  Future<void> setModelBinding(String slotKey, String? profileId) {
    final cleaned = profileId?.trim() ?? '';
    final nextBindings = Map<String, String>.from(_policy.modelBindings);
    if (cleaned.isEmpty) {
      nextBindings.remove(slotKey);
    } else {
      nextBindings[slotKey] = cleaned;
    }
    final optimistic = Map<String, String>.unmodifiable(nextBindings);
    _applyPolicy(_policy.copyWith(modelBindings: optimistic));
    _safeNotify();

    late final Future<void> job;
    job = _policyWrite.then((_) async {
      try {
        final saved = await gateway.setModelBinding(
          slotKey,
          cleaned.isEmpty ? null : cleaned,
        );
        if (!_disposed && identical(_policyWrite, job)) {
          if (_policyWriteHadError) {
            await _reloadPolicy();
          } else {
            _applyPolicy(_policy.copyWith(modelBindings: saved));
            _safeNotify();
          }
        }
      } catch (error) {
        if (!_disposed) {
          _policyWriteHadError = true;
          if (identical(_policyWrite, job)) {
            await _reloadPolicy();
          }
          shell.showNotice('保存模型绑定失败：$error');
        }
      }
    });
    return _policyWrite = job;
  }

  static String _formatError(Object error) => formatVelariaError(error);

  Future<ProviderVm?> duplicateModelProfile(
    String profileId, {
    String? name,
  }) async {
    if (_duplicatingProfileId != null) return null;
    _duplicatingProfileId = profileId;
    _safeNotify();
    try {
      final copy = await gateway.duplicateModelProfile(profileId, name: name);
      if (_disposed) return null;
      _providers = await gateway.listProviders();
      _providersLoaded = true;
      onProvidersChanged?.call(_providers);
      final latest = _providers.where((p) => p.id == copy.id).firstOrNull ?? copy;
      shell.showNotice('已复制「${latest.name}」');
      _safeNotify();
      return latest;
    } catch (error) {
      if (!_disposed) {
        shell.showNotice('复制模型方案失败：${_formatError(error)}');
      }
      return null;
    } finally {
      _duplicatingProfileId = null;
      _safeNotify();
    }
  }

  Future<List<ProviderModelOptionVm>> listProviderModels({
    required LlmBackendKindVm backend,
    required String baseUrl,
    String? profileId,
    String? apiKey,
    Map<String, String> extraHeaders = const <String, String>{},
  }) => gateway.listProviderModels(
    backend: backend,
    baseUrl: baseUrl,
    profileId: profileId,
    apiKey: apiKey,
    extraHeaders: extraHeaders,
  );

  Future<AppUpdateInfoVm?> checkAppUpdate() async {
    if (_checkingAppUpdate) return _appUpdateInfo;
    _checkingAppUpdate = true;
    _appUpdateError = null;
    _safeNotify();
    try {
      final info = await gateway.checkAppUpdate();
      if (_disposed) return null;
      _appUpdateInfo = info;
      _appUpdateError = null;
      return info;
    } catch (error) {
      if (!_disposed) {
        _appUpdateError = _formatError(error);
      }
      return null;
    } finally {
      _checkingAppUpdate = false;
      _safeNotify();
    }
  }

  Future<ImageConnectionVm?> saveImageConnection(
    ImageConnectionVm connection, {
    String? secretPlaintext,
  }) async {
    try {
      final saved = await gateway.saveImageConnection(
        connection,
        secretPlaintext: secretPlaintext,
      );
      _imageConnections = await gateway.listImageConnections();
      shell.showNotice('已保存生图连接「${saved.name}」');
      _safeNotify();
      return saved;
    } catch (error) {
      shell.showNotice('保存生图连接失败：$error');
      return null;
    }
  }

  Future<bool> deleteImageConnection(String id) async {
    try {
      await gateway.deleteImageConnection(id);
      _imageConnections = await gateway.listImageConnections();
      shell.showNotice('已删除生图连接');
      _safeNotify();
      return true;
    } catch (error) {
      shell.showNotice('删除生图连接失败：$error');
      return false;
    }
  }

  Future<ImagePromptPresetVm?> saveImagePromptPreset(
    ImagePromptPresetVm preset,
  ) async {
    try {
      final saved = await gateway.saveImagePromptPreset(preset);
      _imagePromptPresets = await gateway.listImagePromptPresets();
      shell.showNotice('已保存提示词预设「${saved.name}」');
      _safeNotify();
      return saved;
    } catch (error) {
      shell.showNotice('保存提示词预设失败：$error');
      return null;
    }
  }

  Future<bool> deleteImagePromptPreset(String id) async {
    try {
      await gateway.deleteImagePromptPreset(id);
      _imagePromptPresets = await gateway.listImagePromptPresets();
      shell.showNotice('已删除提示词预设');
      _safeNotify();
      return true;
    } catch (error) {
      shell.showNotice('删除提示词预设失败：$error');
      return false;
    }
  }

  Future<ImageStylePresetVm?> saveImageStyle(ImageStylePresetVm preset) async {
    try {
      final saved = await gateway.saveImageStyle(preset);
      _imageStyles = await gateway.listImageStyles();
      shell.showNotice('已保存画风预设「${saved.name}」');
      _safeNotify();
      return saved;
    } catch (error) {
      shell.showNotice('保存画风预设失败：$error');
      return null;
    }
  }

  Future<void> addImageStyle(ImageStylePresetVm preset) =>
      saveImageStyle(preset);

  Future<bool> deleteImageStyle(String id) async {
    try {
      await gateway.deleteImageStyle(id);
      _imageStyles = await gateway.listImageStyles();
      shell.showNotice('已删除画风预设');
      _safeNotify();
      return true;
    } catch (error) {
      shell.showNotice('删除画风预设失败：$error');
      return false;
    }
  }

  Future<ImageStylePresetVm> importStylePresetJson(String json) async {
    final imported = await gateway.importStylePresetJson(json);
    _imageStyles = await gateway.listImageStyles();
    shell.showNotice('已导入画风预设「${imported.name}」');
    _safeNotify();
    return imported;
  }

  Future<ImageProfileVm?> saveImageProfile(
    ImageProfileVm profile, {
    String? secretPlaintext,
  }) async {
    try {
      final saved = await gateway.saveImageProfile(
        profile,
        secretPlaintext: secretPlaintext,
      );
      _imageProfiles = await gateway.listImageProfiles();
      _providers = await gateway.listProviders();
      onImageProfilesChanged?.call(_imageProfiles);
      shell.showNotice('已保存模型方案「${saved.name}」');
      _safeNotify();
      return saved;
    } catch (error) {
      shell.showNotice('保存模型方案失败：$error');
      return null;
    }
  }

  Future<bool> deleteImageProfile(String id) async {
    try {
      await gateway.deleteImageProfile(id);
      _imageProfiles = await gateway.listImageProfiles();
      _providers = await gateway.listProviders();
      onImageProfilesChanged?.call(_imageProfiles);
      shell.showNotice('已删除模型方案');
      _safeNotify();
      return true;
    } catch (error) {
      shell.showNotice('删除模型方案失败：$error');
      return false;
    }
  }

  Future<ImageProfileVm?> bindAssetToProfileCover({
    required String assetId,
    required String profileId,
  }) async {
    try {
      final updated = await gateway.bindAssetToProfileCover(
        assetId: assetId,
        profileId: profileId,
      );
      _imageProfiles = await gateway.listImageProfiles();
      onImageProfilesChanged?.call(_imageProfiles);
      shell.showNotice('已设为「${updated.name}」方案封面');
      _safeNotify();
      return updated;
    } catch (error) {
      shell.showNotice('绑定方案封面失败：$error');
      return null;
    }
  }

  Future<TtsProfileVm?> saveTtsProfile(
    TtsProfileVm profile, {
    String? secretPlaintext,
  }) async {
    try {
      final saved = await gateway.saveTtsProfile(
        profile,
        secretPlaintext: secretPlaintext,
      );
      _ttsProfiles = await gateway.listTtsProfiles();
      _providers = await gateway.listProviders();
      shell.showNotice('已保存语音方案「${saved.name}」');
      _safeNotify();
      return saved;
    } catch (error) {
      shell.showNotice('保存语音方案失败：$error');
      return null;
    }
  }

  Future<bool> deleteTtsProfile(String id) async {
    try {
      await gateway.deleteTtsProfile(id);
      _ttsProfiles = await gateway.listTtsProfiles();
      _providers = await gateway.listProviders();
      shell.showNotice('已删除语音方案');
      _safeNotify();
      return true;
    } catch (error) {
      shell.showNotice('删除语音方案失败：$error');
      return false;
    }
  }

  Future<void> updateMediaSettings(MediaSettingsVm next) async {
    try {
      _mediaSettings = await gateway.saveMediaSettings(next);
      onMediaSettingsChanged?.call(_mediaSettings);
      shell.showNotice('已保存生图与语音行为设置');
      _safeNotify();
    } catch (error) {
      shell.showNotice('保存行为设置失败：$error');
    }
  }

  Future<void> _policyWrite = Future.value();
  bool _policyWriteHadError = false;

  void _applyPolicy(NarrativePolicyVm next) {
    _policy = next;
    stageController?.syncNarrativePolicy(next);
  }

  void _refreshRecallIfChanged(
    NarrativePolicyVm previous,
    NarrativePolicyVm next,
    String? targetSessionId,
  ) {
    final stage = stageController;
    if (_disposed || stage == null || targetSessionId == null) return;
    if (next.enableSilentHistorian && !previous.enableSilentHistorian) {
      unawaited(stage._refreshStarMap(targetSessionId));
    }
    if (next.showRecallXRay &&
        (previous.showRecallXRay != next.showRecallXRay ||
            previous.enableEmbeddingRecall != next.enableEmbeddingRecall ||
            previous.enableRerank != next.enableRerank)) {
      unawaited(stage._refreshRecall(targetSessionId));
    }
  }

  Future<void> _reloadPolicy() async {
    try {
      final write = _policyWrite;
      final actual = await gateway.loadNarrativePolicy();
      if (_disposed || write != _policyWrite) return;
      _policyWriteHadError = false;
      final previous = _policy;
      _applyPolicy(actual);
      _safeNotify();
      _refreshRecallIfChanged(
        previous,
        actual,
        stageController?.activeStage?.session.id,
      );
    } catch (error) {
      if (!_disposed) shell.showNotice('刷新模块设置失败：$error');
    }
  }

  Future<void> updatePolicy(NarrativePolicyVm next) {
    final previous = _policy;
    final effectiveNext = next.copyWith(modelBindings: _policy.modelBindings);
    final stage = stageController;
    final targetSessionId = stage?.activeStage?.session.id;
    _applyPolicy(effectiveNext);
    _safeNotify();

    // 写队列只等持久化。单局写入始终指向点击时的会话，透视查询不占用队列。
    late final Future<void> job;
    job = _policyWrite.then((_) async {
      try {
        final saved = await gateway.saveNarrativePolicy(effectiveNext);
        if (!_disposed && identical(_policyWrite, job)) {
          _applyPolicy(saved);
          _safeNotify();
          if (_policyWriteHadError) {
            await _reloadPolicy();
          }
        }
      } catch (error) {
        if (!_disposed) {
          _policyWriteHadError = true;
          if (identical(_policyWrite, job)) {
            if (identical(_policy, effectiveNext)) {
              _applyPolicy(
                previous.copyWith(modelBindings: _policy.modelBindings),
              );
              _safeNotify();
            }
            await _reloadPolicy();
          }
          shell.showNotice('保存模块设置失败：$error');
        }
        return;
      }
      if (stage == null || targetSessionId == null) return;
      final historian =
          previous.enableSilentHistorian != effectiveNext.enableSilentHistorian;
      final director = previous.enableDirector != effectiveNext.enableDirector;
      final tools = previous.enableAgentTools != effectiveNext.enableAgentTools;
      if (historian || director || tools) {
        try {
          final session = await gateway.updateStageToggles(
            targetSessionId,
            autoExtractMemory: historian
                ? effectiveNext.enableSilentHistorian
                : null,
            enableDirector: director ? effectiveNext.enableDirector : null,
            enableAgentTools: tools ? effectiveNext.enableAgentTools : null,
          );
          if (!_disposed && session != null) {
            stage._applySessionModules(session);
          }
        } catch (error) {
          if (!_disposed) shell.showNotice('全局设置已保存，单局开关同步失败：$error');
        }
      }
      _refreshRecallIfChanged(previous, effectiveNext, targetSessionId);
    });
    return _policyWrite = job;
  }

  Future<void> runSafeGc() async {
    if (_isRunningGc) return;
    _isRunningGc = true;
    _safeNotify();
    const taskId = 'task_sys_gc';
    shell.upsertTask(
      const VelaRailTaskItem(id: taskId, title: '清理无用缓存…', detail: '扫描未引用资产'),
    );
    var succeeded = false;
    String? doneMsg;
    try {
      final before = _storage;
      final after = await gateway.runSafeGc();
      if (_disposed) return;
      _storage = after;
      succeeded = true;
      final delta = before.reclaimableCacheBytes - after.reclaimableCacheBytes;
      final freed = delta > 0 ? delta : 0;
      doneMsg = freed > 0
          ? '已释放 ${StorageStatsVm.formatBytes(freed)}'
          : '空间已洁净';
      shell.showNotice(
        freed > 0
            ? '安全清理完成，释放 ${StorageStatsVm.formatBytes(freed)}'
            : '已完成扫描，没有可释放的冗余缓存',
      );
      onStorageCleaned?.call();
    } catch (error) {
      if (!_disposed) {
        shell.showNotice('安全清理失败：$error');
      }
    } finally {
      _isRunningGc = false;
      if (!_disposed) {
        shell.completeTask(
          taskId,
          completionMessage: succeeded ? (doneMsg ?? '缓存已清理') : null,
          silent: !succeeded,
        );
        _safeNotify();
      }
    }
  }

  Future<String> createLocalBackup({
    required bool encrypted,
    String? passphrase,
    String? outputPath,
  }) async {
    const taskId = 'task_sys_backup';
    shell.upsertTask(
      VelaRailTaskItem(
        id: taskId,
        title: encrypted ? '加密备份中…' : '本地备份中…',
        detail: encrypted ? '端到端加密全量归档' : '打包剧情与资产',
      ),
    );
    var succeeded = false;
    try {
      final filename = await gateway.createLocalBackup(
        encrypted: encrypted,
        passphrase: passphrase,
        outputPath: outputPath,
      );
      succeeded = true;
      _lastWebDavRestore = null;
      _lastBackupResult = encrypted
          ? '已导出端到端加密全量包（含密钥）：$filename'
          : '已导出本地普通备份：$filename';
      shell.showNotice(_lastBackupResult!);
      _safeNotify();
      return filename;
    } finally {
      if (!_disposed) {
        shell.completeTask(
          taskId,
          completionMessage: succeeded ? '备份已完成' : null,
          silent: !succeeded,
        );
      }
    }
  }

  Future<void> restoreLocalBackup(String path, {String? passphrase}) async {
    const taskId = 'task_sys_restore';
    shell.upsertTask(
      const VelaRailTaskItem(id: taskId, title: '恢复备份中…', detail: '校验并载入本地快照'),
    );
    var succeeded = false;
    try {
      await gateway.restoreLocalBackup(path, passphrase: passphrase);
      await loadAll();
      onDataRestored?.call();
      succeeded = true;
      _lastWebDavRestore = null;
      _lastBackupResult = '已从备份恢复：$path';
      shell.showNotice(_lastBackupResult!);
      _safeNotify();
    } finally {
      if (!_disposed) {
        shell.completeTask(
          taskId,
          completionMessage: succeeded ? '备份已恢复' : null,
          silent: !succeeded,
        );
      }
    }
  }

  Future<void> saveWebDav(
    WebDavConfigVm config, {
    String? passwordPlaintext,
  }) async {
    try {
      _webDav = await gateway.saveWebDavConfig(
        config,
        passwordPlaintext: passwordPlaintext,
      );
      shell.showNotice('已保存 WebDAV 云端备份配置');
      _safeNotify();
    } catch (error) {
      shell.showNotice('保存 WebDAV 配置失败：$error');
    }
  }

  Future<bool> testWebDav() async {
    try {
      final ok = await gateway.testWebDav();
      shell.showNotice(ok ? 'WebDAV 连接测试通过' : 'WebDAV 连接失败，请检查地址与凭据');
      return ok;
    } catch (error) {
      shell.showNotice('WebDAV 测试失败：$error');
      return false;
    }
  }

  Future<void> uploadWebDavSnapshot({
    required bool encrypted,
    String? passphrase,
  }) async {
    const taskId = 'task_sys_webdav';
    shell.upsertTask(
      const VelaRailTaskItem(
        id: taskId,
        title: '上传云端快照…',
        detail: 'WebDAV 加密同步',
      ),
    );
    var succeeded = false;
    try {
      _webDav = await gateway.uploadWebDavSnapshot(
        encrypted: encrypted,
        passphrase: passphrase,
      );
      succeeded = true;
      shell.showNotice('已上传最新 WebDAV 云端快照');
      _safeNotify();
    } catch (error) {
      shell.showNotice('上传云端快照失败：$error');
    } finally {
      if (!_disposed) {
        shell.completeTask(
          taskId,
          completionMessage: succeeded ? '备份已完成' : null,
          silent: !succeeded,
        );
      }
    }
  }

  Future<void> restoreWebDavSnapshot(
    String snapshotId, {
    String? passphrase,
  }) async {
    try {
      final msg = await gateway.restoreWebDavSnapshot(
        snapshotId,
        passphrase: passphrase,
      );
      _lastBackupResult = null;
      _lastWebDavRestore = msg;
      await loadAll();
      onDataRestored?.call();
      shell.showNotice(msg);
      _safeNotify();
    } catch (error) {
      shell.showNotice('恢复云端快照失败：$error');
    }
  }

  Future<void> deleteWebDavSnapshot(String snapshotId) async {
    try {
      _webDav = await gateway.deleteWebDavSnapshot(snapshotId);
      shell.showNotice('已删除云端快照');
      _safeNotify();
    } catch (error) {
      shell.showNotice('删除云端快照失败：$error');
    }
  }

  // ---- 开发者诊断日志环 ----

  Future<List<DevLogEntryVm>> listDevLogs({
    DevLogCategoryVm? category,
    DevLogLevelVm? level,
    String? traceId,
    String? search,
    int? limit,
  }) => gateway.listDevLogs(
    category: category,
    level: level,
    traceId: traceId,
    search: search,
    limit: limit,
  );

  Future<void> clearDevLogs() => gateway.clearDevLogs();

  Future<void> _loadPlugins() async {
    final (plugins, extensions, hooks) = await (
      gateway.listPlugins(),
      gateway.listExtensions(),
      gateway.listLifecycleHooks(),
    ).wait;
    _plugins = List.unmodifiable(plugins);
    _extensions = List.unmodifiable(extensions);
    _lifecycleHooks = hooks;
  }

  Future<void> refreshChangeLogs() async {
    // 记录读取失败不能把已提交的插件操作误报为失败。
    try {
      _changeLogs = List.unmodifiable(await gateway.listChangeLogs(limit: 100));
      _changeLogsError = null;
    } catch (error) {
      _changeLogsError = '读取撤销记录失败，$error';
    }
    _safeNotify();
  }

  Future<void> _refreshPlugins({bool refreshLogs = true}) async {
    stageController?._clearDirectorPreview(notify: true, discardRemote: true);
    await _loadPlugins();
    if (refreshLogs) {
      await _reloadPolicy();
      await refreshChangeLogs();
    } else {
      _safeNotify();
    }
  }

  Future<PluginPackagePreview> inspectPluginPackage(String path) =>
      gateway.inspectPluginPackage(path);

  Future<PluginGroup> importPluginPackage(String path) async {
    final result = await gateway.importPluginPackage(path);
    await _refreshPlugins();
    return result;
  }

  Future<PackageExportResult> exportPluginPackage(
    String pluginId, {
    required String outputPath,
  }) => gateway.exportPluginPackage(pluginId, outputPath: outputPath);

  Future<void> togglePlugin(String pluginId, bool enabled) async {
    if (safeMode) throw StateError(safeModeHint);
    await gateway.togglePlugin(pluginId, enabled);
    await _refreshPlugins(refreshLogs: false);
  }

  Future<void> uninstallPlugin(String pluginId, {bool clearKv = false}) async {
    await gateway.uninstallPlugin(pluginId, clearKv: clearKv);
    await _refreshPlugins();
  }

  Future<PluginUpdatePreview> checkPluginUpdate(String pluginId) async {
    if (safeMode) throw StateError(safeModeHint);
    return gateway.checkPluginUpdate(pluginId);
  }

  Future<PluginGroup> applyPluginUpdate(
    String pluginId,
    String stagedToken,
  ) async {
    if (safeMode) throw StateError(safeModeHint);
    final result = await gateway.applyPluginUpdate(pluginId, stagedToken);
    await _refreshPlugins();
    return result;
  }

  Future<void> cancelPluginUpdate(String pluginId, String stagedToken) =>
      gateway.cancelPluginUpdate(pluginId, stagedToken);

  Future<PluginGroup> reloadPluginFromDir(
    String? pluginId,
    String dir, {
    bool replaceExisting = false,
  }) async {
    if (safeMode) throw StateError(safeModeHint);
    final result = await gateway.reloadPluginFromDir(
      pluginId,
      dir,
      replaceExisting: replaceExisting,
    );
    await _refreshPlugins();
    return result;
  }

  Future<String?> saveExtension(ExtensionPackVm extension) async {
    try {
      if (safeMode && extension.enabled) {
        shell.showNotice(safeModeHint);
        return safeModeHint;
      }
      final saved = await gateway.saveExtension(extension);
      await _refreshPlugins();
      shell.showNotice('已保存扩展「${saved.name}」');
      return null;
    } catch (error) {
      final msg = error is FormatException ? error.message : '$error';
      shell.showNotice('保存扩展失败：$msg');
      return msg;
    }
  }

  Future<void> toggleExtensionEnabled(
    ExtensionPackVm extension,
    bool enabled,
  ) async {
    await saveExtension(extension.copyWith(enabled: enabled));
  }

  Future<void> deleteExtension(String id) async {
    try {
      await gateway.deleteExtension(id);
      await _refreshPlugins();
      shell.showNotice('已删除扩展');
    } catch (error) {
      shell.showNotice('删除扩展失败：$error');
    }
  }

  Future<String?> installSampleExtension() async {
    final existing = _extensions
        .where((e) => e.name == kSampleStoryStatsExtension.name)
        .firstOrNull;
    final target = existing != null
        ? kSampleStoryStatsExtension.copyWith(id: existing.id, enabled: true)
        : kSampleStoryStatsExtension;
    return saveExtension(safeMode ? target.copyWith(enabled: false) : target);
  }

  Future<Object?> dispatchRawRequest(Map<String, Object?> request) async {
    if (safeMode) throw StateError(safeModeHint);
    final result = await gateway.dispatchRawRequest(request);
    if (request case {
      'type': 'command',
      'command': {'type': final String type},
    }) {
      if (const {
        'import_plugin_package',
        'apply_plugin_update',
        'toggle_plugin',
        'uninstall_plugin',
        'reload_plugin_from_dir',
        'put_extension',
        'put_lifecycle_hook',
        'delete_resource',
        'undo_change_log',
      }.contains(type)) {
        await _refreshPlugins(refreshLogs: type != 'toggle_plugin');
      }
    }
    return result;
  }

  Future<void> _afterMerge() async {
    if (_disposed) return;
    try {
      await Future.wait([shell.load(), loadAll(remote: false)]);
      if (!_disposed) await onDataMerged?.call();
    } catch (error) {
      if (!_disposed) shell.showNotice('刷新失败，$error');
    }
  }

  Future<void> undoChangeLog(ChangeLog log, {bool force = false}) async {
    await gateway.undoChangeLog(log.id, force: force);
    if (_disposed) return;
    switch (log.kind) {
      case sdk.ResourceKind.character ||
          sdk.ResourceKind.world ||
          sdk.ResourceKind.scenario ||
          sdk.ResourceKind.playerProfile ||
          sdk.ResourceKind.narrativeStyle ||
          sdk.ResourceKind.skill:
        await onResourceChanged?.call(log.kind);
      case sdk.ResourceKind.settings:
        switch (log.resourceId) {
          case 'app':
            await shell.load();
            _applyPolicy(await gateway.loadNarrativePolicy());
          case 'media':
            _mediaSettings = await gateway.loadMediaSettings();
            onMediaSettingsChanged?.call(_mediaSettings);
          case 'recall':
            _applyPolicy(await gateway.loadNarrativePolicy());
        }
      case sdk.ResourceKind.webDav:
        await _loadWebDav(remote: false);
      case sdk.ResourceKind.plugin ||
          sdk.ResourceKind.lifecycleHook ||
          sdk.ResourceKind.extensionPack:
        stageController?._clearDirectorPreview(
          notify: true,
          discardRemote: true,
        );
        await _loadPlugins();
        await _reloadPolicy();
      case sdk.ResourceKind.imageConnection:
        _imageConnections = await gateway.listImageConnections();
      case sdk.ResourceKind.imagePromptPreset:
        _imagePromptPresets = await gateway.listImagePromptPresets();
      case sdk.ResourceKind.imageStylePreset:
        _imageStyles = await gateway.listImageStyles();
      case sdk.ResourceKind.imageProfile:
        _imageProfiles = await gateway.listImageProfiles();
        onImageProfilesChanged?.call(_imageProfiles);
      case sdk.ResourceKind.ttsProfile:
        _ttsProfiles = await gateway.listTtsProfiles();
      case sdk.ResourceKind.llmProfile ||
          sdk.ResourceKind.searchProfile ||
          sdk.ResourceKind.mcpServer ||
          sdk.ResourceKind.sttProfile:
        _providers = await gateway.listProviders();
        onProvidersChanged?.call(_providers);
        await _reloadPolicy();
    }
    await refreshChangeLogs();
  }

  final lanHost = ValueNotifier<LanSyncHostStatus?>(null);
  Timer? _lanTimer;
  int _lanRequest = 0;
  LanSyncSummary? lastSync;
  bool syncing = false;

  void _setHost(LanSyncHostStatus status) {
    lanHost.value = status;
    _lanTimer?.cancel();
    if (status.active) {
      _lanTimer = Timer(const Duration(seconds: 1), getLanSyncStatus);
    }
  }

  Future<void> getLanSyncStatus() async {
    final request = ++_lanRequest;
    try {
      final current = await gateway.getLanSyncStatus();
      if (!_disposed && request == _lanRequest) _setHost(current);
    } catch (error) {
      if (!_disposed && request == _lanRequest) {
        lanHost.value = null;
        shell.showNotice('读取接收状态失败，$error');
      }
    }
  }

  Future<void> startLanSyncHost() async {
    final request = ++_lanRequest;
    final status = await gateway.startLanSyncHost();
    if (!_disposed && request == _lanRequest) _setHost(status);
  }

  Future<void> stopLanSyncHost() async {
    ++_lanRequest;
    _lanTimer?.cancel();
    try {
      await gateway.stopLanSyncHost();
    } finally {
      if (!_disposed) await getLanSyncStatus();
    }
  }

  Future<List<LanSyncPeer>> discoverLanSyncPeers() =>
      gateway.discoverLanSyncPeers();

  Future<void> runLanSync(
    String address,
    String pairingCode,
    LanSyncDirection direction,
  ) async {
    if (syncing) return;
    syncing = true;
    lastSync = null;
    _safeNotify();
    try {
      lastSync = await gateway.runLanSync(
        address: address,
        pairingCode: pairingCode,
        direction: direction,
      );
    } finally {
      syncing = false;
      _safeNotify();
    }
  }

  Future<String?> saveLifecycleHook(LifecycleHookVm hook) async {
    try {
      if (safeMode && hook.enabled) {
        shell.showNotice(safeModeHint);
        return safeModeHint;
      }
      final saved = await gateway.saveLifecycleHook(hook);
      await _refreshPlugins();
      shell.showNotice('已保存 Hook「${saved.name}」');
      return null;
    } catch (error) {
      final msg = error is FormatException ? error.message : '$error';
      shell.showNotice('保存 Hook 失败：$msg');
      return msg;
    }
  }

  Future<void> toggleLifecycleHookEnabled(
    LifecycleHookVm hook,
    bool enabled,
  ) async {
    await saveLifecycleHook(hook.copyWith(enabled: enabled));
  }

  Future<void> deleteLifecycleHook(String id) async {
    try {
      await gateway.deleteLifecycleHook(id);
      await _refreshPlugins();
      shell.showNotice('已删除 Hook');
    } catch (error) {
      shell.showNotice('删除 Hook 失败：$error');
    }
  }

  @override
  void dispose() {
    _lanTimer?.cancel();
    lanHost.dispose();
    _safetyEvents.cancel();
    _disposed = true;
    super.dispose();
  }
}
