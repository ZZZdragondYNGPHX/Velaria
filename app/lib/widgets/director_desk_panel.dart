import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../app/theme.dart';
import '../design/design.dart';
import '../state/app_controller.dart';
import '../state/models.dart';
import 'director_widgets.dart';

/// 幕后抽屉「导演席」面板：
/// - 顶部四档导演风格胶囊 + 后台编剧轻脉冲提示；
/// - 正在生效区（耳麦轻轨道 / 进行中事件弧）；
/// - 即时情境投掷与待命切口盒（纯场记模式下收起）；
/// - 双类时钟（客观期限 + 事件压力分格条）；
/// - 导演耳麦（私密共谋室，清空讨论绝不撤销已锁定轨道）。
class DirectorDeskPanel extends StatefulWidget {
  const DirectorDeskPanel({
    super.key,
    required this.stage,
    required this.stageController,
  });

  final StageStateVm stage;
  final StageSessionController stageController;

  @override
  State<DirectorDeskPanel> createState() => _DirectorDeskPanelState();
}

class _DirectorDeskPanelState extends State<DirectorDeskPanel> {
  final TextEditingController _focusHintController = TextEditingController();
  final TextEditingController _conferController = TextEditingController();
  final Set<String> _expandedCueIds = <String>{};
  String? _lastContextKey;

  String _currentContextKey([StageStateVm? stage]) {
    final s = stage ?? widget.stageController.activeStage ?? widget.stage;
    return '${s.session.id}|${s.activeBranchId}|${s.epistemicStrict ? 'strict' : 'omniscient'}|${widget.stageController.directorContextEpoch}';
  }

  void _syncContextKey([StageStateVm? stage]) {
    final nextKey = _currentContextKey(stage);
    if (nextKey == _lastContextKey) return;
    _lastContextKey = nextKey;
    _conferController.clear();
    _focusHintController.clear();
    _expandedCueIds.clear();
  }

  void _onControllerChanged() {
    _syncContextKey();
  }

  @override
  void initState() {
    super.initState();
    _lastContextKey = _currentContextKey(widget.stage);
    widget.stageController.addListener(_onControllerChanged);
    if (widget.stageController.directorState == null &&
        !widget.stageController.directorStateLoading &&
        widget.stageController.directorStateError == null &&
        widget.stageController.isDirectorDeskVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            widget.stageController.directorState == null &&
            !widget.stageController.directorStateLoading &&
            widget.stageController.directorStateError == null) {
          unawaited(widget.stageController.refreshDirectorState(silent: false));
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant DirectorDeskPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stageController != widget.stageController) {
      oldWidget.stageController.removeListener(_onControllerChanged);
      widget.stageController.addListener(_onControllerChanged);
    }
    _syncContextKey(widget.stage);
  }

  @override
  void dispose() {
    widget.stageController.removeListener(_onControllerChanged);
    _focusHintController.dispose();
    _conferController.dispose();
    super.dispose();
  }

  Future<void> _sendConfer() async {
    final sc = widget.stageController;
    if (sc.isDirectorConsulting) return;
    final text = _conferController.text.trim();
    if (text.isEmpty) return;
    final startKey = _currentContextKey();
    final ok = await sc.sendDirectorConfer(text);
    if (!mounted || !ok) return;
    if (_currentContextKey() == startKey &&
        _conferController.text.trim() == text) {
      _conferController.clear();
    }
  }

  Future<void> _retryConfer() async {
    final sc = widget.stageController;
    if (sc.isDirectorConsulting || sc.isDirectorContextTransitioning) return;
    if (sc.lastConferFailureWasReroll) {
      await sc.rerollLastDirectorConfer();
      return;
    }
    final currentText = _conferController.text.trim();
    if (currentText.isNotEmpty) {
      await _sendConfer();
      return;
    }
    final fallback = sc.lastFailedConferMessage?.trim();
    if (fallback != null && fallback.isNotEmpty) {
      await sc.sendDirectorConfer(fallback);
    }
  }

  KeyEventResult _handleConferKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final shiftPressed = HardwareKeyboard.instance.isShiftPressed;
    if (shiftPressed) return KeyEventResult.ignored;
    final composing = _conferController.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    unawaited(_sendConfer());
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final sc = widget.stageController;
    final stage = widget.stage;
    final mode = stage.directorMode;
    final isStagehand = mode == sdk.DirectorMode.stagehand;
    final stateView = sc.directorState;
    final isStateLoading = stateView == null && sc.directorStateLoading;
    final backstage = stateView?.backstage;
    final directed = backstage?.directed;
    final activeArc = isStagehand ? null : backstage?.activeArc;
    final hasActiveArc = activeArc != null;
    final cueBox = isStagehand
        ? const <sdk.StoryCue>[]
        : (backstage?.cueBox ?? const <sdk.StoryCue>[]);
    final clockThreads = stateView?.clockThreads ?? const <sdk.Thread>[];
    final instantCue = isStagehand ? null : sc.instantCue;
    final chatHistory = sc.directorChatHistory;
    final busy = sc.updatingDirectorBackstage;
    final isRegenerating = sc.isRegenerating;
    final transitioning = sc.isDirectorContextTransitioning;
    final writeDisabled = busy || isRegenerating || transitioning;
    final consulting = sc.isDirectorConsulting || transitioning;
    final consultError = sc.directorConsultError;
    final instantCueError = sc.instantCueError;
    final stateError = sc.directorStateError?.trim();
    final hasStateError = stateError != null && stateError.isNotEmpty;
    final backstageError = stateView?.backstageError?.trim();
    final hasBackstageError =
        backstageError != null && backstageError.isNotEmpty;
    final cueBoxError = hasStateError
        ? stateError
        : (hasBackstageError ? backstageError : null);
    final cuesBusy = sc.isDirectorBackstageBusy;
    var lastRerollableAssistantIndex = -1;
    for (var i = chatHistory.length - 1; i >= 1; i--) {
      if (chatHistory[i].role == 'assistant' &&
          chatHistory[i - 1].role == 'user') {
        lastRerollableAssistantIndex = i;
        break;
      }
    }

    return ListView(
      key: const Key('vela_backstage_director_tab'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
      children: <Widget>[
        // 顶部四档模式条 + 幕后编剧状态脉冲
        VelaPaperCard(
          padding: const EdgeInsets.all(12),
          borderRadius: VelaRadius.md,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.tune_rounded, size: 15, color: theme.teaGold),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '导演风格',
                      style: VelaTypography.ui(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: theme.ink,
                      ),
                    ),
                  ),
                  if (stateView?.backstageRunning == true)
                    Row(
                      key: const Key('vela_director_backstage_running'),
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        SizedBox(
                          width: 11,
                          height: 11,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: theme.teaGold,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '幕后编剧准备中…',
                          style: VelaTypography.ui(
                            fontSize: 11,
                            color: theme.teaGold,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 8),
              DirectorModeSelector(
                key: const Key('vela_director_desk_mode'),
                keyPrefix: 'vela_director_desk_mode',
                value: mode,
                showDescription: true,
                onChanged: (next) => sc.updateToggles(directorMode: next),
              ),
            ],
          ),
        ),

        if (isRegenerating) ...<Widget>[
          const SizedBox(height: 10),
          VelaPaperCard(
            key: const Key('vela_director_regenerating_hint'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            borderRadius: VelaRadius.md,
            child: Row(
              children: <Widget>[
                Icon(Icons.hourglass_top_rounded, size: 15, color: theme.teaGold),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '重生成中暂不可调整走位或事件弧',
                    style: VelaTypography.ui(
                      fontSize: 12,
                      color: theme.inkSoft,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        if (isStateLoading) ...<Widget>[
          const SizedBox(height: 12),
          VelaPaperCard(
            key: const Key('vela_director_state_loading'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            borderRadius: VelaRadius.md,
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: theme.teaGold,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '正在同步当前视角的导演席状态…',
                  style: VelaTypography.ui(
                    fontSize: 12,
                    color: theme.inkSoft,
                  ),
                ),
              ],
            ),
          ),
        ],

        if (isStagehand) ...<Widget>[
          const SizedBox(height: 12),
          VelaPaperCard(
            key: const Key('vela_director_stagehand_hint'),
            padding: const EdgeInsets.all(12),
            borderRadius: VelaRadius.md,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  Icons.inventory_2_outlined,
                  size: 16,
                  color: theme.inkSoft,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '当前处于纯场记模式，仅负责预装技艺与代跑工具检定，不干预剧情节奏。切至「微澜 / 变奏 / 命轨」后可开启事件弧、切口盒与贴脸变数。',
                    style: VelaTypography.ui(
                      fontSize: 12,
                      height: 1.45,
                      color: theme.inkSoft,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (!isStateLoading && hasStateError) ...<Widget>[
            const SizedBox(height: 8),
            _InlineDirectorErrorRow(
              key: const Key('vela_director_cue_error'),
              retryKey: const Key('vela_director_cue_retry'),
              retryLabel: '重新读取',
              message: stateError,
              retryDisabled: sc.directorStateLoading || transitioning,
              onRetry: () => unawaited(sc.refreshDirectorState(silent: false)),
            ),
          ],
        ],

        // 正在生效区：定向戏条 / 进行中事件弧（有则显、无则隐）
        if (directed != null) ...<Widget>[
          const SizedBox(height: 12),
          _DirectedTrackCard(
            track: directed,
            busy: writeDisabled,
            onCancel: () => unawaited(sc.applyDirectedTrack(null)),
          ),
        ],

        if (activeArc != null) ...<Widget>[
          const SizedBox(height: 12),
          _ActiveArcCard(
            arc: activeArc,
            busy: writeDisabled,
            onAbandon: () =>
                unawaited(sc.updateDirectorArc(abandonActiveArc: true)),
          ),
        ],

        // 即时情境投掷 & 待命切口盒（仅非纯场记模式）
        if (!isStagehand) ...<Widget>[
          const SizedBox(height: 14),
          VelaSectionTitle(
            title: '即时情境投掷',
            icon: Icons.casino_outlined,
          ),
          const SizedBox(height: 8),
          Column(
            key: const Key('vela_director_instant_cue_section'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const Key('vela_director_instant_hint_input'),
                      controller: _focusHintController,
                      enabled: !sc.rollingInstantCue,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) {
                        if (!consulting) {
                          unawaited(
                            sc.rollInstantCue(
                              focusHint: _focusHintController.text,
                            ),
                          );
                        }
                      },
                      style: VelaTypography.ui(
                        fontSize: 12.5,
                        color: theme.ink,
                      ),
                      decoration: const InputDecoration(
                        isDense: true,
                        hintText: '聚焦提示（可选，如：围绕当前对话/战斗）',
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  VelaPillButton(
                    key: const Key('vela_director_roll_cue_btn'),
                    label: sc.rollingInstantCue ? '摇取中…' : '摇贴脸变数',
                    size: VelaButtonSize.sm,
                    variant: VelaButtonVariant.gold,
                    onPressed: consulting
                        ? null
                        : () => unawaited(
                            sc.rollInstantCue(
                              focusHint: _focusHintController.text,
                            ),
                          ),
                  ),
                ],
              ),
              if (instantCueError != null) ...<Widget>[
                const SizedBox(height: 6),
                _InlineDirectorErrorRow(
                  key: const Key('vela_director_instant_cue_error'),
                  retryKey: const Key('vela_director_instant_cue_retry'),
                  message: instantCueError,
                  retryDisabled: consulting,
                  onRetry: () => unawaited(sc.retryRollInstantCue()),
                ),
              ],
            ],
          ),
          if (instantCue != null) ...<Widget>[
            const SizedBox(height: 8),
            _InstantCueCard(
              cue: instantCue,
              hasActiveArc: hasActiveArc,
              applyDisabled: writeDisabled || consulting,
              rerollDisabled: busy || consulting,
              onApplyNextTurn: () =>
                  unawaited(sc.updateDirectorArc(customCue: instantCue)),
              onReroll: () => unawaited(
                sc.rollInstantCue(focusHint: _focusHintController.text),
              ),
              onDismiss: sc.dismissInstantCue,
            ),
          ],

          if (!isStateLoading) ...<Widget>[
            const SizedBox(height: 14),
            VelaSectionTitle(
              title: '待命切口盒',
              icon: Icons.inbox_outlined,
              count: cueBox.length,
              trailing: IconButton(
                key: const Key('vela_refresh_director_cues'),
                tooltip: '刷新待命切口',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                padding: EdgeInsets.zero,
                onPressed: (cuesBusy || transitioning)
                    ? null
                    : () => unawaited(sc.refreshDirectorCues()),
                icon: cuesBusy
                    ? SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: theme.teaGold,
                        ),
                      )
                    : Icon(
                        Icons.refresh_rounded,
                        size: 16,
                        color: transitioning
                            ? theme.inkFaint.withValues(alpha: 0.45)
                            : theme.inkSoft,
                      ),
              ),
            ),
            const SizedBox(height: 8),
            if (cueBoxError != null) ...<Widget>[
              Padding(
                padding: EdgeInsets.only(bottom: cueBox.isEmpty ? 0 : 8),
                child: _InlineDirectorErrorRow(
                  key: const Key('vela_director_cue_error'),
                  retryKey: const Key('vela_director_cue_retry'),
                  retryLabel: hasStateError ? '重新读取' : '重新生成',
                  message: cueBoxError,
                  retryDisabled: hasStateError
                      ? (sc.directorStateLoading || transitioning)
                      : (cuesBusy || transitioning),
                  onRetry: () => unawaited(
                    hasStateError
                        ? sc.refreshDirectorState(silent: false)
                        : sc.refreshDirectorCues(),
                  ),
                ),
              ),
            ],
            if (cueBox.isEmpty && cueBoxError == null)
              Text(
                '暂无待命切口，推进剧情后将由幕后编剧自动补充',
                key: const Key('vela_director_cue_box_empty'),
                style: VelaTypography.ui(fontSize: 12, color: theme.inkFaint),
              )
            else if (cueBox.isNotEmpty)
              Column(
                key: const Key('vela_director_cue_box'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: cueBox
                    .map((cue) {
                      final expanded = _expandedCueIds.contains(cue.id);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _CueBoxItemCard(
                          cue: cue,
                          expanded: expanded,
                          hasActiveArc: hasActiveArc,
                          busy: writeDisabled,
                          onToggle: () {
                            VelaHaptics.selection();
                            setState(() {
                              if (expanded) {
                                _expandedCueIds.remove(cue.id);
                              } else {
                                _expandedCueIds.add(cue.id);
                              }
                            });
                          },
                          onActivate: () => unawaited(
                            sc.updateDirectorArc(activateCueId: cue.id),
                          ),
                        ),
                      );
                    })
                    .toList(growable: false),
              ),
          ],
        ],

        // 双类时钟（非空时展示）
        if (clockThreads.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          VelaSectionTitle(
            title: '双类时钟',
            icon: Icons.timelapse_rounded,
            count: clockThreads.length,
          ),
          const SizedBox(height: 8),
          Column(
            key: const Key('vela_director_clocks_section'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: clockThreads
                .map(
                  (t) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _ClockThreadCard(thread: t),
                  ),
                )
                .toList(growable: false),
          ),
        ],

        // 导演耳麦（幕后共谋室）
        const SizedBox(height: 14),
        VelaPaperCard(
          key: const Key('vela_director_headset_section'),
          padding: const EdgeInsets.all(12),
          borderRadius: VelaRadius.md,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.headset_mic_outlined,
                    size: 15,
                    color: theme.teaGold,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '导演耳麦',
                      style: VelaTypography.ui(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: theme.ink,
                      ),
                    ),
                  ),
                  Text(
                    '私密共谋',
                    style: VelaTypography.ui(
                      fontSize: 11,
                      color: theme.inkFaint,
                    ),
                  ),
                  const SizedBox(width: 2),
                  IconButton(
                    key: const Key('vela_director_clear_chat_btn'),
                    tooltip: '清空讨论',
                    visualDensity: VisualDensity.compact,
                    onPressed: chatHistory.isEmpty ? null : sc.clearDirectorChat,
                    icon: Icon(
                      Icons.delete_sweep_outlined,
                      size: 16,
                      color: chatHistory.isEmpty
                          ? theme.inkFaint.withValues(alpha: 0.45)
                          : theme.inkSoft,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (chatHistory.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '私下和导演商量下场戏的节奏、试探或反转，讨论内容绝不写入正文。',
                    style: VelaTypography.ui(
                      fontSize: 12,
                      height: 1.4,
                      color: theme.inkFaint,
                    ),
                  ),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: chatHistory
                      .asMap()
                      .entries
                      .map((entry) {
                        final idx = entry.key;
                        final msg = entry.value;
                        final isLastRerollable =
                            idx == lastRerollableAssistantIndex;
                        return _ConferMessageTile(
                          message: msg,
                          busy: writeDisabled,
                          rerollDisabled: consulting,
                          onReroll: isLastRerollable
                              ? () => unawaited(sc.rerollLastDirectorConfer())
                              : null,
                          onApplyProposal: msg.proposal == null
                              ? null
                              : () => unawaited(
                                  sc.applyDirectedTrack(
                                    sdk.DirectedTrack(
                                      title: msg.proposal!.title,
                                      steps: msg.proposal!.steps,
                                    ),
                                    sourceMessageId: msg.id,
                                  ),
                                ),
                        );
                      })
                      .toList(growable: false),
                ),
              if (sc.conferLoading)
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 4),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: theme.teaGold,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '导演正在耳麦里构思…',
                        style: VelaTypography.ui(
                          fontSize: 11.5,
                          color: theme.inkFaint,
                        ),
                      ),
                    ],
                  ),
                ),
              if (consultError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: _InlineDirectorErrorRow(
                    key: const Key('vela_director_consult_error'),
                    retryKey: const Key('vela_confer_retry'),
                    message: consultError,
                    retryDisabled: consulting,
                    onRetry: () => unawaited(_retryConfer()),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(
                    child: Focus(
                      onKeyEvent: _handleConferKey,
                      child: TextField(
                        key: const Key('vela_director_confer_input'),
                        controller: _conferController,
                        enabled: !sc.conferLoading,
                        minLines: 1,
                        maxLines: 3,
                        style: VelaTypography.ui(
                          fontSize: 12.5,
                          color: theme.ink,
                        ),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '在耳麦里告诉导演你的想法（Enter 发送，Shift+Enter 换行）',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    key: const Key('vela_director_confer_send_btn'),
                    tooltip: '发送给导演',
                    onPressed: consulting ? null : () => unawaited(_sendConfer()),
                    style: IconButton.styleFrom(
                      backgroundColor: theme.teaGoldSoft,
                      foregroundColor: theme.teaGold,
                      minimumSize: const Size(34, 34),
                      padding: EdgeInsets.zero,
                    ),
                    icon: const Icon(Icons.send_rounded, size: 16),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DirectedTrackCard extends StatelessWidget {
  const _DirectedTrackCard({
    required this.track,
    required this.busy,
    required this.onCancel,
  });

  final sdk.DirectedTrack track;
  final bool busy;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final total = track.steps.length;
    final currentIdx = total == 0 ? 0 : track.currentStep.clamp(0, total - 1);
    final displayStep = total == 0 ? 0 : currentIdx + 1;

    return VelaPaperCard(
      key: const Key('vela_director_active_track'),
      padding: const EdgeInsets.all(12),
      borderRadius: VelaRadius.md,
      highlighted: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.alt_route_rounded, size: 15, color: theme.teaGold),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  track.title.isEmpty ? '定向戏条' : track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
              ),
              VelaStatusBadge(
                label: '第 $displayStep/$total 拍',
                tone: VelaBadgeTone.gold,
              ),
            ],
          ),
          if (track.steps.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            ...track.steps.asMap().entries.map((entry) {
              final idx = entry.key;
              final step = entry.value;
              final isCurrent = idx == currentIdx;
              final isDone = idx < currentIdx;
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Icon(
                        isDone
                            ? Icons.check_circle_rounded
                            : (isCurrent
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_unchecked_rounded),
                        size: 13,
                        color: isCurrent
                            ? theme.teaGold
                            : (isDone ? theme.inkFaint : theme.inkSoft),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        step,
                        style: VelaTypography.ui(
                          fontSize: 12,
                          height: 1.4,
                          fontWeight: isCurrent
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: isCurrent
                              ? theme.ink
                              : (isDone ? theme.inkFaint : theme.inkSoft),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: VelaPillButton(
              key: const Key('vela_director_cancel_track_btn'),
              label: '取消轨道',
              size: VelaButtonSize.sm,
              variant: VelaButtonVariant.ghost,
              onPressed: busy ? null : onCancel,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActiveArcCard extends StatelessWidget {
  const _ActiveArcCard({
    required this.arc,
    required this.busy,
    required this.onAbandon,
  });

  final sdk.ActiveArc arc;
  final bool busy;
  final VoidCallback onAbandon;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final maxTurns = arc.maxTurns > 0
        ? arc.maxTurns
        : arc.cue.estimatedTurns.clamp(2, 6);
    final elapsed = arc.turnsElapsed.clamp(0, maxTurns);

    return VelaPaperCard(
      key: const Key('vela_director_active_arc'),
      padding: const EdgeInsets.all(12),
      borderRadius: VelaRadius.md,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.auto_stories_outlined, size: 15, color: theme.teaGold),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  arc.cue.title.isEmpty ? '进行中事件弧' : arc.cue.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
              ),
              VelaStatusBadge(
                key: const Key('vela_director_active_arc_stage'),
                label: arcStageLabel(arc.stage),
                tone: arcStageTone(arc.stage),
              ),
              const SizedBox(width: 6),
              Text(
                '第 $elapsed/$maxTurns 轮',
                style: VelaTypography.tabular(
                  fontSize: 11.5,
                  color: theme.inkFaint,
                ),
              ),
            ],
          ),
          if (arc.cue.core.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              arc.cue.core.trim(),
              style: VelaTypography.ui(
                fontSize: 12,
                height: 1.45,
                color: theme.inkSoft,
              ),
            ),
          ],
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: VelaPillButton(
              key: const Key('vela_director_abandon_arc_btn'),
              label: '提前结束',
              size: VelaButtonSize.sm,
              variant: VelaButtonVariant.ghost,
              onPressed: busy ? null : onAbandon,
            ),
          ),
        ],
      ),
    );
  }
}

class _InstantCueCard extends StatelessWidget {
  const _InstantCueCard({
    required this.cue,
    required this.hasActiveArc,
    required this.applyDisabled,
    required this.rerollDisabled,
    required this.onApplyNextTurn,
    required this.onReroll,
    required this.onDismiss,
  });

  final sdk.StoryCue cue;
  final bool hasActiveArc;
  final bool applyDisabled;
  final bool rerollDisabled;
  final VoidCallback onApplyNextTurn;
  final VoidCallback onReroll;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return VelaPaperCard(
      key: const Key('vela_director_instant_cue_card'),
      padding: const EdgeInsets.all(12),
      borderRadius: VelaRadius.md,
      highlighted: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  cue.title,
                  style: VelaTypography.ui(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
              ),
              VelaStatusBadge(
                label: cue.isCrisis ? '危机' : '日常',
                tone: cue.isCrisis
                    ? VelaBadgeTone.terracotta
                    : VelaBadgeTone.entity,
              ),
            ],
          ),
          if (cue.opening.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '开场切口：${cue.opening.trim()}',
              style: VelaTypography.ui(
                fontSize: 12,
                height: 1.4,
                color: theme.inkSoft,
              ),
            ),
          ],
          if (cue.core.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              '核心张力：${cue.core.trim()}',
              style: VelaTypography.ui(
                fontSize: 12,
                height: 1.4,
                color: theme.inkSoft,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.end,
            children: <Widget>[
              VelaPillButton(
                key: const Key('vela_director_instant_dismiss_btn'),
                label: '收起',
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.ghost,
                onPressed: onDismiss,
              ),
              VelaPillButton(
                key: const Key('vela_director_instant_reroll_btn'),
                label: '再摇一次',
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.secondary,
                onPressed: rerollDisabled ? null : onReroll,
              ),
              VelaPillButton(
                key: const Key('vela_director_instant_apply_btn'),
                label: hasActiveArc ? '替换当前事件弧' : '递给下场戏',
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.gold,
                onPressed: applyDisabled ? null : onApplyNextTurn,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CueBoxItemCard extends StatelessWidget {
  const _CueBoxItemCard({
    required this.cue,
    required this.expanded,
    required this.hasActiveArc,
    required this.busy,
    required this.onToggle,
    required this.onActivate,
  });

  final sdk.StoryCue cue;
  final bool expanded;
  final bool hasActiveArc;
  final bool busy;
  final VoidCallback onToggle;
  final VoidCallback onActivate;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return VelaPaperCard(
      key: Key('vela_director_cue_item_${cue.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      borderRadius: VelaRadius.md,
      onTap: onToggle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  cue.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              VelaStatusBadge(
                label: cue.isCrisis ? '危机' : '日常',
                tone: cue.isCrisis
                    ? VelaBadgeTone.terracotta
                    : VelaBadgeTone.entity,
              ),
              const SizedBox(width: 6),
              Text(
                '${cue.estimatedTurns > 0 ? cue.estimatedTurns : 2}轮',
                style: VelaTypography.tabular(
                  fontSize: 11,
                  color: theme.inkFaint,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 16,
                color: theme.inkFaint,
              ),
            ],
          ),
          if (expanded) ...<Widget>[
            if (cue.opening.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                '切口：${cue.opening.trim()}',
                style: VelaTypography.ui(
                  fontSize: 12,
                  height: 1.4,
                  color: theme.inkSoft,
                ),
              ),
            ],
            if (cue.core.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                '核心：${cue.core.trim()}',
                style: VelaTypography.ui(
                  fontSize: 12,
                  height: 1.4,
                  color: theme.inkSoft,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: VelaPillButton(
                key: Key('vela_director_activate_cue_${cue.id}'),
                label: hasActiveArc ? '替换当前事件弧' : '下轮激活',
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.gold,
                onPressed: busy ? null : onActivate,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ClockThreadCard extends StatelessWidget {
  const _ClockThreadCard({required this.thread});

  final sdk.Thread thread;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final isPressure = thread.clockKind == sdk.ClockKind.eventPressure;

    return VelaPaperCard(
      key: Key('vela_director_clock_${thread.id}'),
      padding: const EdgeInsets.all(11),
      borderRadius: VelaRadius.md,
      highlighted:
          isPressure &&
          thread.pressureMax > 0 &&
          thread.pressure >= thread.pressureMax,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  thread.title,
                  style: VelaTypography.ui(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
              ),
              if (!isPressure)
                VelaStatusBadge(
                  label: (thread.deadline?.trim().isNotEmpty ?? false)
                      ? thread.deadline!.trim()
                      : '客观期限',
                  tone: VelaBadgeTone.gold,
                ),
            ],
          ),
          if (isPressure) ...<Widget>[
            const SizedBox(height: 6),
            EventPressureMeter(
              pressure: thread.pressure,
              pressureMax: thread.pressureMax,
            ),
          ],
          if (thread.triggerCondition.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 5),
            Text(
              '触发：${thread.triggerCondition.trim()}',
              style: VelaTypography.ui(
                fontSize: 11.5,
                height: 1.4,
                color: theme.inkSoft,
              ),
            ),
          ] else if (thread.summary.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 5),
            Text(
              thread.summary.trim(),
              style: VelaTypography.ui(
                fontSize: 11.5,
                height: 1.4,
                color: theme.inkSoft,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _InlineDirectorErrorRow extends StatelessWidget {
  const _InlineDirectorErrorRow({
    super.key,
    required this.retryKey,
    this.retryLabel = '重试',
    required this.message,
    required this.retryDisabled,
    required this.onRetry,
  });

  final Key retryKey;
  final String retryLabel;
  final String message;
  final bool retryDisabled;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Icon(Icons.error_outline_rounded, size: 14, color: theme.danger),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            message,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: VelaTypography.ui(
              fontSize: 11.5,
              height: 1.35,
              color: theme.danger,
            ),
          ),
        ),
        const SizedBox(width: 6),
        TextButton(
          key: retryKey,
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: theme.teaGold,
          ),
          onPressed: retryDisabled ? null : onRetry,
          child: Text(
            retryLabel,
            style: VelaTypography.ui(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: retryDisabled ? theme.inkFaint : theme.teaGold,
            ),
          ),
        ),
      ],
    );
  }
}

class _ConferMessageTile extends StatelessWidget {
  const _ConferMessageTile({
    required this.message,
    required this.busy,
    this.rerollDisabled = false,
    this.onReroll,
    this.onApplyProposal,
  });

  final DirectorConferMessageVm message;
  final bool busy;
  final bool rerollDisabled;
  final VoidCallback? onReroll;
  final VoidCallback? onApplyProposal;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final isUser = message.role == 'user';
    final proposal = message.proposal;
    final hasProposal = proposal != null && proposal.steps.isNotEmpty;
    final singleStep = hasProposal && proposal.steps.length <= 1;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: isUser
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            constraints: const BoxConstraints(maxWidth: 300),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: isUser
                  ? theme.teaGoldSoft
                  : theme.surfaceAlt.withValues(alpha: theme.isDark ? 0.6 : 0.8),
              borderRadius: VelaRadius.mdAll,
              border: Border.all(
                color: isUser ? theme.teaGoldBorder : theme.border,
              ),
            ),
            child: Text(
              message.content,
              style: VelaTypography.ui(
                fontSize: 12.2,
                height: 1.45,
                color: theme.ink,
              ),
            ),
          ),
          if (hasProposal) ...<Widget>[
            const SizedBox(height: 6),
            DecoratedBox(
              key: Key('vela_director_proposal_${message.id}'),
              decoration: BoxDecoration(
                color: theme.surface,
                borderRadius: VelaRadius.mdAll,
                border: Border.all(color: theme.teaGoldBorder),
              ),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          Icons.auto_fix_high_outlined,
                          size: 14,
                          color: theme.teaGold,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            proposal.title.isEmpty ? '共谋方案' : proposal.title,
                            style: VelaTypography.ui(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w600,
                              color: theme.ink,
                            ),
                          ),
                        ),
                        Text(
                          '${proposal.steps.length} 拍',
                          style: VelaTypography.tabular(
                            fontSize: 11,
                            color: theme.teaGold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ...proposal.steps.asMap().entries.map(
                      (entry) => Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(
                          '${entry.key + 1}. ${entry.value}',
                          style: VelaTypography.ui(
                            fontSize: 11.8,
                            height: 1.38,
                            color: theme.inkSoft,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      alignment: WrapAlignment.end,
                      children: <Widget>[
                        if (onReroll != null)
                          VelaPillButton(
                            key: const Key('vela_confer_reroll_last'),
                            label: '重 roll',
                            size: VelaButtonSize.sm,
                            variant: VelaButtonVariant.ghost,
                            onPressed: rerollDisabled ? null : onReroll,
                          ),
                        VelaPillButton(
                          key: Key('vela_director_apply_proposal_${message.id}'),
                          label: singleStep ? '递给下场戏' : '启用轻轨道',
                          size: VelaButtonSize.sm,
                          variant: message.applied
                              ? VelaButtonVariant.secondary
                              : VelaButtonVariant.gold,
                          onPressed: busy ? null : onApplyProposal,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ] else if (!isUser && onReroll != null) ...<Widget>[
            const SizedBox(height: 4),
            VelaPillButton(
              key: const Key('vela_confer_reroll_last'),
              label: '重 roll',
              size: VelaButtonSize.sm,
              variant: VelaButtonVariant.ghost,
              onPressed: rerollDisabled ? null : onReroll,
            ),
          ],
        ],
      ),
    );
  }
}
