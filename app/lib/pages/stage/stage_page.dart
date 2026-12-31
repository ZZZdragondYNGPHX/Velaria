import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../platform/stage_fullscreen.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../../widgets/character_picker_modal.dart';
import '../../widgets/director_widgets.dart';
import '../../widgets/engines/engines.dart';
import '../../widgets/extension_slot_sheet.dart';
import '../../widgets/image_profile_picker_modal.dart';
import '../../widgets/undo_banner.dart';
import 'backstage_drawer.dart';
import 'image_workshop_sheet.dart';

/// 域 1 · 舞台主视图：
/// - 空态开场页：直奔「最近继续」书签卡 +「角色与剧本」精装封面画廊 + 折叠开场选项抽屉；
/// - 活跃舞台按会话选择经典阅读或沉浸剧本，两种模式共用同一控制器和幕后抽屉。
class StagePage extends StatefulWidget {
  const StagePage({
    super.key,
    required this.shellController,
    required this.stageController,
    required this.libraryController,
    required this.settingsController,
    this.onExitRehearsal,
    this.mobileLandingActions = const <Widget>[],
  });

  final AppShellController shellController;
  final StageSessionController stageController;
  final LibraryController libraryController;
  final SettingsController settingsController;
  final VoidCallback? onExitRehearsal;
  final List<Widget> mobileLandingActions;

  @override
  State<StagePage> createState() => _StagePageState();
}

class _StagePageState extends State<StagePage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final _fullscreen = StageFullscreen();

  void _syncFullscreen() {
    if (!StageFullscreen.supported) return;
    final enabled =
        widget.stageController.immersiveActive &&
        (_isSandboxStage ||
            widget.shellController.destination == VelaDestination.stage);
    if (_fullscreen.enabled != enabled) {
      unawaited(_fullscreen.setEnabled(enabled));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncFullscreen();
  }

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _inputController = TextEditingController();
  final _brief = TextEditingController();
  final _briefDrafts = <String, String>{};
  bool _showBrief = false;
  bool _rewriting = false;
  bool _pendingUserBarBusy = false;
  final FocusNode _inputFocusNode = FocusNode();
  final Object _stageAudioClockHost = Object();

  /// 按 `sessionId` 独立保存输入草稿，切域与切会话保稿绝不串稿。
  final Map<String, String> _draftsBySession = <String, String>{};
  String? _activeSessionId;

  bool _scenarioSheetExpanded = false;
  bool _showingPreview = false;
  bool _wasImmersive = false;
  String? _pendingInitialTab;
  ModalRoute<dynamic>? _cardSheet;
  bool _backstageDockedOpen = false;
  bool _hasUnreadProgress = false;
  bool _userScrolledUp = false;
  bool _programmaticScrolling = false;
  double _lastScrollPixels = 0;
  int _lastPassageCount = 0;
  String? _lastPendingUserMessage;
  int _lastStreamingLength = 0;
  bool _followBottomScheduled = false;
  String? _expandedActionsPassageId;
  bool _suggestionsExpanded = false;
  Timer? _expandScrollTimer;
  late final _reveal = AnimationController(vsync: this)
    ..addListener(_scheduleFollowBottom)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _clearReveal();
    });
  String? _pseudoId;
  String? _revealingText;
  final _clusterEnds = <int>[];
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = velaReduceMotion(context);
    if (_reduceMotion) _finishReveal();
  }

  void _finishReveal() {
    if (_reveal.isAnimating) _reveal.value = 1;
  }

  void _clearReveal() {
    _clusterEnds.clear();
    _revealingText = null;
  }

  void _syncReveal(PassageVm? last) {
    final id = widget.stageController.pseudoStreamNodeId;
    if (id == _pseudoId) {
      if (_revealingText != null &&
          (last?.id != id || last?.content != _revealingText)) {
        _finishReveal();
      }
      return;
    }
    _finishReveal();
    _pseudoId = id;
    if (_reduceMotion ||
        widget.shellController.appearance.reduceMotion ||
        last == null ||
        id != last.id ||
        last.content.isEmpty) {
      return;
    }

    // 仅遍历一次字符簇，逐帧按 UTF-16 边界取前缀，长文总时长封顶。
    _revealingText = last.content;
    var end = 0;
    for (final cluster in last.content.characters) {
      end += cluster.length;
      _clusterEnds.add(end);
    }
    _reveal.duration = Duration(
      milliseconds: (_clusterEnds.length * 32).clamp(120, 2000),
    );
    _reveal.forward(from: 0);
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _inputController.addListener(_onDraftTextChanged);
    widget.stageController.addListener(_onStageChanged);
    _wasImmersive = widget.stageController.immersiveActive;
    if (StageFullscreen.supported) {
      WidgetsBinding.instance.addObserver(this);
      widget.shellController.addListener(_syncFullscreen);
      _syncFullscreen();
    }
    widget.settingsController.addListener(
      widget.stageController.syncStageSafety,
    );
    widget.stageController.cardBridge.story?.openBackstage =
        _openStoryBackstage;
    widget.stageController.cardBridge.onFillDraft = _fillCardDraft;
    widget.stageController.cardBridge.onRequestExpand = _handleRequestExpand;
    // 将扫光时钟宿主持有提升至舞台级常驻宿主，防止段落滚出虚拟列表视口时停摆
    widget.stageController.karaokeClock.attachTicker(
      this,
      host: _stageAudioClockHost,
      persistent: true,
    );
    final stage = widget.stageController.activeStage;
    _pseudoId = widget.stageController.pseudoStreamNodeId;
    _activeSessionId = stage?.session.id;
    _lastPassageCount = stage?.passages.length ?? 0;
    _lastPendingUserMessage = widget.stageController.pendingUserMessage;
    _lastStreamingLength =
        widget.stageController.streamingContent.length +
        widget.stageController.streamingThinking.length;
  }

  @override
  void dispose() {
    if (StageFullscreen.supported) {
      WidgetsBinding.instance.removeObserver(this);
      widget.shellController.removeListener(_syncFullscreen);
    }
    _fullscreen.dispose();
    _reveal.dispose();
    _expandScrollTimer?.cancel();
    widget.stageController.karaokeClock.detachTicker(
      host: _stageAudioClockHost,
    );
    widget.stageController.removeListener(_onStageChanged);
    widget.settingsController.removeListener(
      widget.stageController.syncStageSafety,
    );
    if (widget.stageController.cardBridge.story?.openBackstage ==
        _openStoryBackstage) {
      widget.stageController.cardBridge.story?.openBackstage = null;
    }
    if (widget.stageController.cardBridge.onFillDraft == _fillCardDraft) {
      widget.stageController.cardBridge.onFillDraft = null;
    }
    if (widget.stageController.cardBridge.onRequestExpand ==
        _handleRequestExpand) {
      widget.stageController.cardBridge.onRequestExpand = null;
    }
    _inputController
      ..removeListener(_onDraftTextChanged)
      ..dispose();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _brief.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _onDraftTextChanged() {
    final sid = _activeSessionId;
    if (sid != null) {
      _draftsBySession[sid] = _inputController.text;
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final pixels = pos.pixels;
    if (_programmaticScrolling) {
      _lastScrollPixels = pixels;
      return;
    }
    final distanceFromBottom = pos.maxScrollExtent - pixels;
    if (pixels < _lastScrollPixels - 2) {
      _userScrolledUp = true;
      _expandScrollTimer?.cancel();
    } else if (_userScrolledUp &&
        pixels > _lastScrollPixels &&
        distanceFromBottom <= 48) {
      _userScrolledUp = false;
      if (_hasUnreadProgress && mounted) {
        setState(() => _hasUnreadProgress = false);
      }
    }
    _lastScrollPixels = pixels;
  }

  void _collapseExpandedPassageActions() {
    _expandScrollTimer?.cancel();
    if (_expandedActionsPassageId != null && mounted) {
      setState(() => _expandedActionsPassageId = null);
    }
  }

  void _nudgeScrollForExpandedLastActions(String passageId) {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent - pos.pixels > 160) return;

    void scrollOnce() {
      if (!mounted ||
          !_scrollController.hasClients ||
          _expandedActionsPassageId != passageId ||
          _userScrolledUp) {
        return;
      }
      final current = _scrollController.position;
      final target = current.maxScrollExtent;
      if ((target - current.pixels).abs() < 1 ||
          target - current.pixels > 160) {
        return;
      }
      final dur = velaDuration(context, VelaMotion.microMs);
      _programmaticScrolling = true;
      if (dur == Duration.zero) {
        try {
          _scrollController.jumpTo(target);
        } finally {
          _programmaticScrolling = false;
          if (_scrollController.hasClients) {
            _lastScrollPixels = _scrollController.position.pixels;
          }
        }
      } else {
        _scrollController
            .animateTo(target, duration: dur, curve: VelaMotion.curve)
            .whenComplete(() {
              _programmaticScrolling = false;
              if (_scrollController.hasClients) {
                _lastScrollPixels = _scrollController.position.pixels;
              }
            });
      }
    }

    _expandScrollTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      scrollOnce();
      if (!mounted) return;
      final dur = velaDuration(context, VelaMotion.microMs);
      if (dur > Duration.zero) {
        _expandScrollTimer = Timer(dur, scrollOnce);
      }
    });
  }

  void _scheduleFollowBottom() {
    if (_followBottomScheduled) return;
    _followBottomScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followBottomScheduled = false;
      if (!mounted || !_scrollController.hasClients || _userScrolledUp) return;
      final target = _scrollController.position.maxScrollExtent;
      if ((target - _scrollController.offset).abs() >= 1) {
        _programmaticScrolling = true;
        try {
          _scrollController.jumpTo(target);
        } finally {
          _programmaticScrolling = false;
        }
      }
      _lastScrollPixels = _scrollController.position.pixels;
      if (_hasUnreadProgress) {
        setState(() => _hasUnreadProgress = false);
      }
    });
  }

  void _onStageChanged() {
    final stage = widget.stageController.activeStage;
    final immersive = widget.stageController.immersiveActive;
    if (immersive != _wasImmersive) _syncFullscreen();
    if (_cardSheet?.isCurrent == true &&
        (immersive || widget.stageController.pendingDirectorPreview != null)) {
      _cardSheet!.navigator?.pop();
    }
    if (_wasImmersive && !immersive) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    }
    _wasImmersive = immersive;
    if (!immersive) {
      _syncReveal(stage?.passages.lastOrNull);
    } else {
      _finishReveal();
      _pseudoId = widget.stageController.pseudoStreamNodeId;
    }
    final nextSid = stage?.session.id;
    final count = stage?.passages.length ?? 0;
    final pendingMsg = widget.stageController.pendingUserMessage;
    final streamLen =
        widget.stageController.streamingContent.length +
        widget.stageController.streamingThinking.length;

    // 清理已被删除会话的残留草稿
    if (_draftsBySession.isNotEmpty) {
      final liveIds = widget.stageController.sessions.map((s) => s.id).toSet();
      if (nextSid != null) liveIds.add(nextSid);
      _draftsBySession.removeWhere((id, _) => !liveIds.contains(id));
      _briefDrafts.removeWhere((id, _) => !liveIds.contains(id));
    }

    if (nextSid != _activeSessionId) {
      // 切换剧目或回到开场页：保存旧草稿并恢复新剧目草稿，清空未读提醒与展开动作条
      if (_activeSessionId != null &&
          widget.stageController.sessions.any(
            (s) => s.id == _activeSessionId,
          )) {
        _briefDrafts[_activeSessionId!] = _brief.text;
        _draftsBySession[_activeSessionId!] = _inputController.text;
      }
      _activeSessionId = nextSid;
      _pendingInitialTab = null;
      widget.stageController.cardBridge.clearInitialTab();
      final restoredDraft = nextSid == null
          ? ''
          : (_draftsBySession[nextSid] ?? '');
      _brief.text = _briefDrafts[nextSid] ?? '';
      _showBrief = _brief.text.isNotEmpty;
      if (_inputController.text != restoredDraft) {
        _inputController.value = TextEditingValue(
          text: restoredDraft,
          selection: TextSelection.collapsed(offset: restoredDraft.length),
        );
      }
      _lastPassageCount = count;
      _lastPendingUserMessage = pendingMsg;
      _lastStreamingLength = streamLen;
      _userScrolledUp = false;
      _lastScrollPixels = 0;
      if ((_hasUnreadProgress ||
              _expandedActionsPassageId != null ||
              _suggestionsExpanded) &&
          mounted) {
        setState(() {
          _hasUnreadProgress = false;
          _expandedActionsPassageId = null;
          _suggestionsExpanded = false;
        });
      }
      if (nextSid != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
      }
      return;
    }

    if (widget.stageController.isGenerating &&
        _suggestionsExpanded &&
        mounted) {
      setState(() => _suggestionsExpanded = false);
    }

    final hasNewPassage = count > _lastPassageCount;
    final hasNewPending =
        pendingMsg != null && pendingMsg != _lastPendingUserMessage;
    final hasStreamGrowth = streamLen > _lastStreamingLength;

    _lastPassageCount = count;
    _lastPendingUserMessage = pendingMsg;
    _lastStreamingLength = streamLen;

    if (hasNewPassage || hasNewPending || hasStreamGrowth) {
      if (!_userScrolledUp) {
        _scheduleFollowBottom();
      } else if (mounted && !_hasUnreadProgress) {
        setState(() => _hasUnreadProgress = true);
      }
    }
  }

  Future<void> _scrollToBottom() async {
    if (!_scrollController.hasClients) return;
    _userScrolledUp = false;
    final dur = velaDuration(context, VelaMotion.drawerMs);
    for (var pass = 0; pass < 3; pass++) {
      if (!mounted || !_scrollController.hasClients || _userScrolledUp) return;
      final target = _scrollController.position.maxScrollExtent;
      if ((target - _scrollController.offset).abs() < 2) break;
      if (dur == Duration.zero) {
        _programmaticScrolling = true;
        try {
          _scrollController.jumpTo(target);
        } finally {
          _programmaticScrolling = false;
        }
      } else {
        _programmaticScrolling = true;
        try {
          await _scrollController.animateTo(
            target,
            duration: dur,
            curve: VelaMotion.curve,
          );
        } finally {
          _programmaticScrolling = false;
        }
      }
    }
    if (_scrollController.hasClients) {
      _lastScrollPixels = _scrollController.position.pixels;
    }
    if (_hasUnreadProgress && mounted && !_userScrolledUp) {
      setState(() => _hasUnreadProgress = false);
    }
  }

  void _fillCardDraft(String value) {
    if (!mounted) return;
    final sheet = _cardSheet;
    if (sheet != null) {
      if (!sheet.isCurrent) return;
      sheet.navigator?.pop();
    }
    _append(value);
  }

  void _appendGuidance(String value) {
    if (!mounted) return;
    _brief.text = [_brief.text, value].where((s) => s.isNotEmpty).join('\n');
    setState(() => _showBrief = true);
  }

  void _append(String value) {
    if (!mounted) return;
    final draft = [
      _inputController.text,
      value,
    ].where((s) => s.isNotEmpty).join('\n');
    _inputController.value = TextEditingValue(
      text: draft,
      selection: TextSelection.collapsed(offset: draft.length),
    );
    _inputFocusNode.requestFocus();
    if (_suggestionsExpanded) setState(() => _suggestionsExpanded = false);
  }

  int? _runningActionEpoch;

  Iterable<PluginSummaryVm> get _actionPlugins {
    final settings = widget.settingsController;
    if (settings.safeMode) return const [];
    return settings.plugins.where(
      (p) => p.enabled && p.quickActions.isNotEmpty,
    );
  }

  bool get _hasShortcuts =>
      widget.settingsController.quickPhrases.isNotEmpty ||
      _actionPlugins.isNotEmpty;

  Widget _quickButton(VelaTheme theme, {bool compact = false}) => IconButton(
    key: const Key('vela_stage_quick_actions_toggle'),
    tooltip: '快捷动作',
    visualDensity: compact ? VisualDensity.compact : null,
    icon: Icon(
      Icons.bolt_outlined,
      size: compact ? 18 : 21,
      color: theme.teaGold,
    ),
    style: IconButton.styleFrom(
      minimumSize: Size.square(compact ? 30 : 40),
      tapTargetSize: compact ? MaterialTapTargetSize.shrinkWrap : null,
      padding: EdgeInsets.zero,
    ),
    onPressed: _showQuickActions,
  );

  bool _ownsStage(int epoch) =>
      mounted &&
      widget.stageController.sessionEpoch == epoch &&
      !widget.stageController.isSwitchingSession &&
      _activeSessionId != null &&
      widget.stageController.activeStage?.session.id == _activeSessionId;

  Future<void> _showQuickActions() async {
    final epoch = widget.stageController.sessionEpoch;
    final settings = widget.settingsController;
    final selected = await showVelaSideSheet<VoidCallback>(
      context: context,
      title: '快捷动作',
      width: 340,
      builder: (ctx) => ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          final theme = VelaTheme.of(context);
          Widget heading(String text) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              text,
              style: VelaTypography.ui(fontSize: 12, color: theme.teaGold),
            ),
          );
          final plugins = _actionPlugins;
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              if (plugins.isNotEmpty) heading('插件快捷动作'),
              for (final plugin in plugins)
                for (final action in plugin.quickActions)
                  ListTile(
                    dense: true,
                    title: Text(action.label),
                    subtitle: Text(
                      plugin.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Icon(
                      switch (action.kind) {
                        QuickActionKind.openPanel => Icons.open_in_new,
                        QuickActionKind.fillDraft => Icons.edit_outlined,
                        QuickActionKind.sendAction => Icons.send_outlined,
                        QuickActionKind.runAction => Icons.bolt_outlined,
                      },
                      size: 18,
                      color: theme.inkSoft,
                    ),
                    onTap: () => Navigator.pop<VoidCallback>(
                      ctx,
                      () => _performQuickAction(plugin, action, epoch),
                    ),
                  ),
              if (settings.quickPhrases.isNotEmpty) heading('常用短语'),
              for (final phrase in settings.quickPhrases)
                ListTile(
                  dense: true,
                  title: Text(phrase.label),
                  subtitle: Text(
                    phrase.text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.pop<VoidCallback>(
                    ctx,
                    () => _append(phrase.text),
                  ),
                ),
            ],
          );
        },
      ),
    );
    if (_ownsStage(epoch)) selected?.call();
  }

  Future<void> _performQuickAction(
    PluginSummaryVm plugin,
    PluginQuickActionVm action,
    int epoch,
  ) async {
    final settings = widget.settingsController;
    bool active() =>
        _ownsStage(epoch) &&
        _actionPlugins.any((p) => p.pluginId == plugin.pluginId);
    if (!active()) return;
    final sc = widget.stageController;
    final shell = widget.shellController;
    final run = action.kind == QuickActionKind.runAction;
    if (run && _runningActionEpoch == epoch) return;
    if (run) _runningActionEpoch = epoch;
    try {
      final result = switch (action.kind) {
        QuickActionKind.openPanel => const QuickActionResultVm(openPanel: true),
        QuickActionKind.fillDraft => QuickActionResultVm(
          fillDraft: action.payload,
        ),
        QuickActionKind.sendAction => QuickActionResultVm(
          sendAction: action.payload,
        ),
        QuickActionKind.runAction =>
          await settings.gateway.runPluginQuickAction(
            plugin.pluginId,
            action.id,
            sessionId: _activeSessionId,
          ),
      };
      if (!active()) return;
      if (result.notice case final notice? when notice.trim().isNotEmpty) {
        shell.showNotice(notice);
      }
      if (result.fillDraft case final text? when text.trim().isNotEmpty) {
        _append(text);
      }
      if (result.sendAction case final text? when text.trim().isNotEmpty) {
        if (sc.cardActionBlockReason(draft: false) == null) {
          unawaited(sc.sendMessage(text));
        }
      }
      if (result.openPanel && mounted) {
        final panel = settings.extensions
            .where(
              (e) =>
                  e.enabled &&
                  e.id == plugin.extensionId &&
                  e.pluginId == plugin.pluginId,
            )
            .firstOrNull;
        if (panel == null) {
          shell.showNotice('未找到已启用的插件面板，请刷新插件列表');
          return;
        }
        await showExtensionSlotSheet(
          context: context,
          settingsController: settings,
          extensions: [panel],
          initialExtensionId: panel.id,
          stageController: sc,
          onFillDraft: _append,
        );
      }
    } catch (error) {
      if (active()) shell.showNotice('快捷动作执行失败：$error');
    } finally {
      if (run && _runningActionEpoch == epoch) _runningActionEpoch = null;
    }
  }

  Widget _buildPendingUserBar(StageStateVm stage) {
    final sc = widget.stageController;
    final suppressed =
        sc.isGenerating ||
        sc.isPreviewLoading ||
        sc.isSwitchingSession ||
        sc.pendingDirectorPreview != null;
    if (suppressed) return const SizedBox.shrink();

    final hasPendingUser =
        stage.passages.isNotEmpty && stage.passages.last.isUser;
    final failure = sc.activeTurnFailure;

    // 场景 A：玩家末楼已保留，展示待回复条并附带最近一次失败原因（若有）
    if (hasPendingUser) {
      final lastUser = stage.passages.last;
      return ValueListenableBuilder<TextEditingValue>(
        valueListenable: _inputController,
        builder: (context, inputValue, _) {
          final theme = VelaTheme.of(context);
          final hasInput = inputValue.text.trim().isNotEmpty;
          return Container(
            key: const Key('vela_stage_pending_user_bar'),
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: theme.surfaceAlt.withValues(
                alpha: theme.isDark ? 0.72 : 0.88,
              ),
              borderRadius: VelaRadius.mdAll,
              border: Border.all(
                color: failure != null
                    ? theme.terracotta.withValues(
                        alpha: theme.isDark ? 0.45 : 0.34,
                      )
                    : theme.teaGoldBorder,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          failure != null
                              ? Icons.error_outline_rounded
                              : Icons.hourglass_bottom_rounded,
                          size: 14,
                          color: failure != null
                              ? theme.terracotta
                              : theme.teaGold,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '上一条尚未回复',
                          style: VelaTypography.ui(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: theme.inkSoft,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        VelaPillButton(
                          key: const Key('vela_stage_retry_reply_btn'),
                          label: '让 AI 回复',
                          icon: Icons.auto_awesome_outlined,
                          size: VelaButtonSize.sm,
                          variant: VelaButtonVariant.gold,
                          onPressed: _pendingUserBarBusy
                              ? null
                              : _retryPendingUserTurn,
                        ),
                        if (hasInput)
                          VelaPillButton(
                            key: const Key('vela_stage_merge_send_btn'),
                            label: '合并发送',
                            icon: Icons.merge_type_rounded,
                            size: VelaButtonSize.sm,
                            variant: VelaButtonVariant.secondary,
                            onPressed: _pendingUserBarBusy
                                ? null
                                : () => _mergeSendPendingUser(stage, lastUser),
                          ),
                        VelaPillButton(
                          key: const Key('vela_stage_recall_user_btn'),
                          label: '退回输入框',
                          icon: Icons.undo_rounded,
                          size: VelaButtonSize.sm,
                          variant: VelaButtonVariant.ghost,
                          onPressed: _pendingUserBarBusy
                              ? null
                              : () => _recallPendingUser(stage, lastUser),
                        ),
                      ],
                    ),
                  ],
                ),
                if (failure != null) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    failure.summary,
                    key: const Key('vela_stage_pending_user_error'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 11.5,
                      height: 1.35,
                      color: theme.terracotta,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      );
    }

    // 场景 B：未落库或 userReverted 已退回输入框，持久展示本轮失败轻条 + 原地重试 + 关闭
    if (failure == null || sc.missingChatModelHint) {
      return const SizedBox.shrink();
    }
    final theme = VelaTheme.of(context);
    return Container(
      key: const Key('vela_stage_turn_failure_bar'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: theme.terracottaSoft.withValues(
          alpha: theme.isDark ? 0.35 : 0.62,
        ),
        borderRadius: VelaRadius.mdAll,
        border: Border.all(
          color: theme.terracotta.withValues(alpha: theme.isDark ? 0.45 : 0.32),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.error_outline_rounded,
            size: 14,
            color: theme.terracotta,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              failure.canRetry
                  ? failure.summary
                  : '${failure.summary} · 请回原剧本重新操作',
              key: const Key('vela_stage_turn_failure_text'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: VelaTypography.ui(
                fontSize: 12,
                height: 1.35,
                color: theme.ink,
              ),
            ),
          ),
          const SizedBox(width: 6),
          if (failure.canRetry)
            VelaPillButton(
              key: const Key('vela_stage_failure_retry_btn'),
              label: VelaL10n.common.retry,
              icon: Icons.refresh_rounded,
              size: VelaButtonSize.sm,
              variant: VelaButtonVariant.gold,
              onPressed: _pendingUserBarBusy
                  ? null
                  : () => _retryLastTurnFailure(failure),
            ),
          const SizedBox(width: 2),
          IconButton(
            key: const Key('vela_stage_failure_dismiss_btn'),
            tooltip: VelaL10n.common.close,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            icon: Icon(Icons.close_rounded, size: 15, color: theme.inkSoft),
            onPressed: sc.dismissTurnFailure,
          ),
        ],
      ),
    );
  }

  Future<void> _retryPendingUserTurn() async {
    final sc = widget.stageController;
    if (_pendingUserBarBusy ||
        sc.isGenerating ||
        sc.isSwitchingSession ||
        sc.isPreviewLoading) {
      return;
    }
    await sc.nextTurn(retryPendingUser: true);
  }

  Future<void> _retryLastTurnFailure(StageTurnFailure failure) async {
    final sc = widget.stageController;
    if (_pendingUserBarBusy ||
        sc.isGenerating ||
        sc.isSwitchingSession ||
        sc.isPreviewLoading) {
      return;
    }
    switch (failure.origin) {
      case StageTurnFailureOrigin.composerSend:
        if (_inputController.text.trim().isNotEmpty) {
          await _sendCurrentInput();
        } else if (failure.content != null &&
            failure.content!.trim().isNotEmpty) {
          await sc.sendMessage(
            failure.content!,
            outcomeBrief: failure.outcomeBrief,
            previewSource: DirectorPreviewSource.composer,
          );
        } else {
          sc.dismissTurnFailure();
        }
      case StageTurnFailureOrigin.externalSend:
        if (failure.content != null && failure.content!.trim().isNotEmpty) {
          if (sc.queued?.held == true &&
              sc.queued?.text == failure.content!.trim()) {
            sc.cancelQueue();
          }
          await sc.sendMessage(
            failure.content!,
            outcomeBrief: failure.outcomeBrief,
            previewSource: DirectorPreviewSource.externalAction,
          );
        } else {
          sc.dismissTurnFailure();
        }
      case StageTurnFailureOrigin.retryPendingUser:
        await sc.nextTurn(retryPendingUser: true);
      case StageTurnFailureOrigin.nextTurn:
        await sc.nextTurn(retryPendingUser: false);
      case StageTurnFailureOrigin.regenerateLast:
        await sc.regenerateLast(guidance: failure.guidance);
      case StageTurnFailureOrigin.scenarioAction:
        sc.dismissTurnFailure();
    }
  }

  bool _isComposerWriteBlocked() {
    final sc = widget.stageController;
    if (sc.isAnyBackfillRunning) {
      widget.shellController.showNotice('史官补抽中，请稍后再发送');
      return true;
    }
    if (sc.isSwitchingReplyVariant) {
      widget.shellController.showNotice('正在切换回复版本，请稍候');
      return true;
    }
    if (sc.isMutatingPassage) {
      widget.shellController.showNotice('正在更新正文，请稍候');
      return true;
    }
    if (sc.needsStageResync) {
      widget.shellController.showNotice('回复版本已切换但舞台尚未同步，正在重新同步，请稍候');
      unawaited(sc.resyncActiveStage());
      return true;
    }
    return false;
  }

  Widget _buildStageResyncBar() {
    final sc = widget.stageController;
    if (!sc.needsStageResync || sc.isSwitchingSession) {
      return const SizedBox.shrink();
    }
    final theme = VelaTheme.of(context);
    return Container(
      key: const Key('vela_stage_resync_bar'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: theme.terracottaSoft.withValues(
          alpha: theme.isDark ? 0.35 : 0.62,
        ),
        borderRadius: VelaRadius.mdAll,
        border: Border.all(
          color: theme.terracotta.withValues(alpha: theme.isDark ? 0.45 : 0.32),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.sync_problem_rounded, size: 15, color: theme.terracotta),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '舞台状态已切换，但尚未同步至最新内容',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: VelaTypography.ui(
                fontSize: 12,
                height: 1.35,
                color: theme.ink,
              ),
            ),
          ),
          const SizedBox(width: 6),
          VelaPillButton(
            key: const Key('vela_stage_resync_btn'),
            label: '重新同步',
            icon: Icons.refresh_rounded,
            size: VelaButtonSize.sm,
            variant: VelaButtonVariant.gold,
            onPressed: () {
              unawaited(sc.resyncActiveStage());
            },
          ),
        ],
      ),
    );
  }

  Future<void> _mergeSendPendingUser(
    StageStateVm stage,
    PassageVm lastUser,
  ) async {
    final sc = widget.stageController;
    final trimmed = _inputController.text.trim();
    if (_pendingUserBarBusy ||
        trimmed.isEmpty ||
        sc.isGenerating ||
        sc.isPreviewLoading ||
        sc.isSwitchingSession ||
        _activeSessionId != stage.session.id) {
      return;
    }
    if (_isComposerWriteBlocked()) {
      return;
    }
    VelaHaptics.light();
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    setState(() => _pendingUserBarBusy = true);
    var mergedOk = false;
    try {
      mergedOk = await sc.editPassage(
        lastUser.id,
        '${lastUser.content}\n$trimmed',
      );
      if (!mergedOk ||
          !mounted ||
          _activeSessionId != sid ||
          sc.activeStage?.session.id != sid ||
          sc.activeStage?.activeBranchId != branchId) {
        return;
      }
      if (_inputController.text.trim() == trimmed) {
        _inputController.clear();
        _draftsBySession.remove(sid);
      }
    } finally {
      if (mounted) {
        setState(() => _pendingUserBarBusy = false);
      }
    }
    if (mergedOk &&
        mounted &&
        _activeSessionId == sid &&
        sc.activeStage?.session.id == sid &&
        sc.activeStage?.activeBranchId == branchId) {
      await sc.nextTurn(retryPendingUser: true);
    }
  }

  Future<void> _recallPendingUser(
    StageStateVm stage,
    PassageVm lastUser,
  ) async {
    final sc = widget.stageController;
    if (_pendingUserBarBusy ||
        sc.isGenerating ||
        sc.isPreviewLoading ||
        sc.isSwitchingSession ||
        _activeSessionId != stage.session.id) {
      return;
    }
    if (_isComposerWriteBlocked()) {
      return;
    }
    VelaHaptics.selection();
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final recalled = lastUser.content;
    setState(() => _pendingUserBarBusy = true);
    try {
      final deleted = await sc.deleteFromPassage(lastUser.id);
      if (!deleted || !mounted) return;
      sc.dismissTurnFailure();
      if (_activeSessionId == sid &&
          sc.activeStage?.session.id == sid &&
          sc.activeStage?.activeBranchId == branchId) {
        final existing = _inputController.text;
        final restored = existing.trim().isEmpty
            ? recalled
            : '$recalled\n$existing';
        _inputController.value = TextEditingValue(
          text: restored,
          selection: TextSelection.collapsed(offset: restored.length),
        );
        _draftsBySession[sid] = restored;
        _inputFocusNode.requestFocus();
      } else {
        final existing = _draftsBySession[sid] ?? '';
        final restored = existing.trim().isEmpty
            ? recalled
            : '$recalled\n$existing';
        _draftsBySession[sid] = restored;
      }
    } finally {
      if (mounted) {
        setState(() => _pendingUserBarBusy = false);
      }
    }
  }

  Widget _previewCard(
    StageStateVm stage,
    PendingDirectorPreview pendingPreview,
  ) {
    final sc = widget.stageController;
    return DirectorPreviewCard(
      isLoading: pendingPreview.isLoading,
      directorMode: stage.directorMode,
      result: pendingPreview.result,
      errorMessage: pendingPreview.errorMessage,
      previewInvalidated: pendingPreview.previewInvalidated,
      pendingText: pendingPreview.source != DirectorPreviewSource.composer
          ? pendingPreview.content
          : null,
      onConfirm: _confirmDirectorPreview,
      onReroll: (avoidSummary) {
        unawaited(_rerollDirectorPreview(avoidSummary));
      },
      onRetryPreview: () {
        unawaited(_retryDirectorPreview());
      },
      onSkipPreview: () {
        unawaited(_skipDirectorPreview());
      },
      onCancel: () {
        unawaited(sc.discardDirectorPreview());
      },
    );
  }

  Widget _composerExtras(StageStateVm stage) {
    final sc = widget.stageController;
    final item = sc.queued;
    final pendingPreview = sc.pendingDirectorPreview;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildStageResyncBar(),
        _buildPendingUserBar(stage),
        if (pendingPreview != null)
          _previewCard(stage, pendingPreview),
        if (item != null)
          Row(
            children: [
              Expanded(
                child: Text(
                  (item.held ? '暂挂 · ' : '待发 · ') + item.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: '编辑待发',
                icon: const Icon(Icons.edit_outlined, size: 17),
                onPressed: () {
                  sc.cancelQueue();
                  _append(item.text);
                  if (item.brief != null) {
                    _brief.text = [
                      _brief.text,
                      item.brief!,
                    ].where((s) => s.isNotEmpty).join('，');
                    setState(() => _showBrief = true);
                  }
                },
              ),
              IconButton(
                tooltip: '取消待发',
                icon: const Icon(Icons.close, size: 17),
                onPressed: sc.cancelQueue,
              ),
            ],
          ),
        if (_showBrief)
          TextField(
            key: const Key('vela_outcome_brief'),
            controller: _brief,
            decoration: const InputDecoration(
              isDense: true,
              hintText: '幕后导向 · 仅本轮',
            ),
          ),
      ],
    );
  }

  Widget _directorPreviewToggleChip(VelaTheme theme, StageStateVm stage) {
    final active = stage.directorPreview;
    return Tooltip(
      message: active ? '已开启试戏预审：开拍前先审导演台本' : '试戏预审：先审台本再开拍',
      child: Material(
        color: active ? theme.teaGoldSoft : theme.surfaceAlt,
        borderRadius: VelaRadius.pillAll,
        child: InkWell(
          key: const Key('vela_stage_director_preview_toggle'),
          borderRadius: VelaRadius.pillAll,
          onTap: () {
            VelaHaptics.selection();
            widget.stageController.updateToggles(directorPreview: !active);
          },
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              borderRadius: VelaRadius.pillAll,
              border: Border.all(
                color: active ? theme.teaGoldBorder : theme.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.movie_filter_outlined,
                  size: 14,
                  color: active ? theme.teaGold : theme.inkSoft,
                ),
                const SizedBox(width: 4),
                Text(
                  '预审',
                  style: VelaTypography.ui(
                    fontSize: 11.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active ? theme.teaGold : theme.inkSoft,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDirectorPreview(DirectorBriefPatch? override) async {
    if (_pendingUserBarBusy) return;
    final sc = widget.stageController;
    final pending = sc.pendingDirectorPreview;
    if (pending == null || pending.isLoading || pending.result == null) return;
    if (_isComposerWriteBlocked()) {
      return;
    }
    final sid = pending.sessionId;
    final branchId = pending.branchId;
    final epoch = sc.sessionEpoch;
    final isComposerSend =
        pending.action == DirectorPreviewActionKind.sendMessage &&
        pending.source == DirectorPreviewSource.composer;
    final sendText = pending.content;
    final sendBrief = pending.outcomeBrief;
    if (isComposerSend) {
      final currentText = _inputController.text.trim();
      final currentBriefRaw = _brief.text.trim();
      final currentBrief = currentBriefRaw.isEmpty ? null : currentBriefRaw;
      final snapshotText = (sendText ?? '').trim();
      final snapshotBrief = (sendBrief ?? '').trim().isEmpty
          ? null
          : sendBrief!.trim();
      if (currentText != snapshotText || currentBrief != snapshotBrief) {
        if (currentText.isEmpty) {
          await sc.discardDirectorPreview();
          widget.shellController.showNotice('输入内容为空，已取消原导演预审');
          return;
        }
        await sc.discardDirectorPreview();
        widget.shellController.showNotice('输入已更新，已按新内容重新预审');
        await sc.requestDirectorPreview(
          action: DirectorPreviewActionKind.sendMessage,
          content: currentText,
          outcomeBrief: currentBrief,
          guidance: currentBrief,
          source: DirectorPreviewSource.composer,
        );
        return;
      }
      setState(() {
        _brief.clear();
        _showBrief = false;
      });
      _inputController.clear();
      _draftsBySession.remove(sid);
      _briefDrafts.remove(sid);
    }
    final outcome = await sc.confirmDirectorPreview(override: override);
    final currentStage = sc.activeStage;
    final sameContext =
        mounted &&
        !sc.isSessionTransitioning &&
        sc.sessionEpoch == epoch &&
        _activeSessionId == sid &&
        currentStage?.session.id == sid &&
        currentStage?.activeBranchId == branchId;
    if (isComposerSend &&
        sendText != null &&
        (outcome == SendMessageOutcome.failed ||
            outcome == SendMessageOutcome.reverted) &&
        sameContext) {
      if (_inputController.text.isEmpty) {
        _inputController.value = TextEditingValue(
          text: sendText,
          selection: TextSelection.collapsed(offset: sendText.length),
        );
        if (sendBrief != null && _brief.text.isEmpty) {
          _brief.text = sendBrief;
          setState(() => _showBrief = true);
        }
        _draftsBySession[sid] = sendText;
        if (outcome == SendMessageOutcome.reverted) {
          widget.shellController.showNotice(
            '回复未完成，原内容已退回输入框，可直接修改或重发',
          );
        }
      } else if (outcome == SendMessageOutcome.reverted) {
        widget.shellController.showNotice(
          '回复未完成，原消息已撤销，已保留当前草稿',
        );
      }
    }
  }

  Future<void> _rerollDirectorPreview(String? avoidSummary) async {
    if (_pendingUserBarBusy) return;
    final sc = widget.stageController;
    final pending = sc.pendingDirectorPreview;
    if (pending == null || pending.isLoading) return;
    if (_isComposerWriteBlocked()) {
      return;
    }
    final isComposerSend =
        pending.action == DirectorPreviewActionKind.sendMessage &&
        pending.source == DirectorPreviewSource.composer;
    if (isComposerSend) {
      final currentText = _inputController.text.trim();
      final currentBriefRaw = _brief.text.trim();
      final currentBrief = currentBriefRaw.isEmpty ? null : currentBriefRaw;
      if (currentText.isEmpty) {
        await sc.discardDirectorPreview();
        widget.shellController.showNotice('输入内容为空，已取消原导演预审');
        return;
      }
      await sc.rerollDirectorPreview(
        avoidSummary: avoidSummary,
        contentOverride: currentText,
        outcomeBriefOverride: currentBrief,
        clearOutcomeBrief: currentBrief == null,
      );
      return;
    }
    await sc.rerollDirectorPreview(avoidSummary: avoidSummary);
  }

  Future<void> _retryDirectorPreview() async {
    if (_pendingUserBarBusy) return;
    final sc = widget.stageController;
    final pending = sc.pendingDirectorPreview;
    if (pending == null || pending.isLoading) return;
    if (_isComposerWriteBlocked()) {
      return;
    }
    final isComposerSend =
        pending.action == DirectorPreviewActionKind.sendMessage &&
        pending.source == DirectorPreviewSource.composer;
    if (isComposerSend) {
      final currentText = _inputController.text.trim();
      final currentBriefRaw = _brief.text.trim();
      final currentBrief = currentBriefRaw.isEmpty ? null : currentBriefRaw;
      if (currentText.isEmpty) {
        await sc.discardDirectorPreview();
        widget.shellController.showNotice('输入内容为空，已取消原导演预审');
        return;
      }
      final snapshotText = (pending.content ?? '').trim();
      final snapshotBrief = (pending.outcomeBrief ?? '').trim().isEmpty
          ? null
          : pending.outcomeBrief!.trim();
      if (currentText != snapshotText || currentBrief != snapshotBrief) {
        await sc.requestDirectorPreview(
          action: DirectorPreviewActionKind.sendMessage,
          content: currentText,
          outcomeBrief: currentBrief,
          guidance: currentBrief,
          source: DirectorPreviewSource.composer,
        );
        return;
      }
    }
    await sc.retryDirectorPreview();
  }

  Future<void> _skipDirectorPreview() async {
    if (_pendingUserBarBusy) return;
    final sc = widget.stageController;
    final pending = sc.pendingDirectorPreview;
    if (pending == null || pending.isLoading) return;
    if (_isComposerWriteBlocked()) {
      return;
    }
    final sid = pending.sessionId;
    final branchId = pending.branchId;
    final epoch = sc.sessionEpoch;
    final isComposerSend =
        pending.action == DirectorPreviewActionKind.sendMessage &&
        pending.source == DirectorPreviewSource.composer;
    String? sendText = pending.content;
    String? sendBrief = pending.outcomeBrief;
    if (isComposerSend) {
      final currentText = _inputController.text.trim();
      final currentBriefRaw = _brief.text.trim();
      if (currentText.isEmpty) {
        await sc.discardDirectorPreview();
        widget.shellController.showNotice('输入内容为空，已取消原导演预审');
        return;
      }
      sendText = currentText;
      sendBrief = currentBriefRaw.isEmpty ? null : currentBriefRaw;
      setState(() {
        _brief.clear();
        _showBrief = false;
      });
      _inputController.clear();
      _draftsBySession.remove(sid);
      _briefDrafts.remove(sid);
    }
    final outcome = await sc.skipDirectorPreviewAndExecute(
      contentOverride: isComposerSend ? sendText : null,
      outcomeBriefOverride: isComposerSend ? sendBrief : null,
      clearOutcomeBrief: isComposerSend && sendBrief == null,
    );
    final currentStage = sc.activeStage;
    final sameContext =
        mounted &&
        !sc.isSessionTransitioning &&
        sc.sessionEpoch == epoch &&
        _activeSessionId == sid &&
        currentStage?.session.id == sid &&
        currentStage?.activeBranchId == branchId;
    if (isComposerSend &&
        sendText != null &&
        (outcome == SendMessageOutcome.failed ||
            outcome == SendMessageOutcome.reverted) &&
        sameContext) {
      if (_inputController.text.isEmpty) {
        _inputController.value = TextEditingValue(
          text: sendText,
          selection: TextSelection.collapsed(offset: sendText.length),
        );
        if (sendBrief != null && _brief.text.isEmpty) {
          _brief.text = sendBrief;
          setState(() => _showBrief = true);
        }
        _draftsBySession[sid] = sendText;
        if (outcome == SendMessageOutcome.reverted) {
          widget.shellController.showNotice(
            '回复未完成，原内容已退回输入框，可直接修改或重发',
          );
        }
      } else if (outcome == SendMessageOutcome.reverted) {
        widget.shellController.showNotice(
          '回复未完成，原消息已撤销，已保留当前草稿',
        );
      }
    }
  }

  Future<void> _triggerNextTurn() async {
    final sc = widget.stageController;
    if (_pendingUserBarBusy ||
        sc.isGenerating ||
        sc.isSwitchingSession ||
        sc.isPreviewLoading) {
      return;
    }
    await sc.nextTurn();
  }

  Future<void> _quickReroll() async {
    _finishReveal();
    final sc = widget.stageController;
    if (_pendingUserBarBusy ||
        sc.isGenerating ||
        sc.isSwitchingSession ||
        sc.isPreviewLoading ||
        sc.isAnyBackfillRunning ||
        sc.isPassageMutationBusy ||
        sc.needsStageResync) {
      return;
    }
    await sc.regenerateLast();
  }

  Widget _briefButton({bool compact = false}) => IconButton(
    tooltip: '幕后导向',
    visualDensity: VisualDensity.compact,
    icon: Icon(
      _showBrief || _brief.text.isNotEmpty ? Icons.tune : Icons.tune_outlined,
      size: compact ? 16 : 18,
    ),
    style: compact
        ? IconButton.styleFrom(
            minimumSize: const Size.square(30),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: EdgeInsets.zero,
          )
        : null,
    onPressed: () => setState(() => _showBrief = !_showBrief),
  );
  Widget _queueButton() => IconButton(
    tooltip: '加入待发',
    key: const Key('vela_queue_btn'),
    visualDensity: VisualDensity.compact,
    icon: const Icon(Icons.add_to_photos_outlined, size: 19),
    onPressed: _sendCurrentInput,
  );

  Future<void> _sendCurrentInput() async {
    final sc = widget.stageController;
    final text = _inputController.text.trim();
    final activeStage = sc.activeStage;
    if (_pendingUserBarBusy ||
        text.isEmpty ||
        sc.isSwitchingSession ||
        sc.isPreviewLoading ||
        activeStage == null ||
        _activeSessionId != activeStage.session.id) {
      return;
    }
    if (_isComposerWriteBlocked()) {
      return;
    }
    VelaHaptics.light();
    if (_suggestionsExpanded && mounted) {
      setState(() => _suggestionsExpanded = false);
    }
    final sid = activeStage.session.id;
    final branchId = activeStage.activeBranchId;
    final epoch = sc.sessionEpoch;
    final brief = _brief.text.trim().isEmpty ? null : _brief.text.trim();
    final enqueue = sc.isGenerating;
    if (enqueue) {
      if (!sc.enqueue(text, brief: brief)) {
        widget.shellController.showNotice('已有待发内容');
        return;
      }
      setState(() {
        _brief.clear();
        _showBrief = false;
      });
      _inputController.clear();
      _draftsBySession.remove(sid);
      _briefDrafts.remove(sid);
      return;
    }
    if (!sc.isDirectorPreviewEnabled) {
      setState(() {
        _brief.clear();
        _showBrief = false;
      });
      _inputController.clear();
      _draftsBySession.remove(sid);
      _briefDrafts.remove(sid);
    }
    // 绝不强抢滚动条：若用户正在上翻阅读历史，_onStageChanged 自动显示「↓ 舞台有了新进展」胶囊
    final outcome = await sc.sendMessage(
      text,
      outcomeBrief: brief,
      previewSource: DirectorPreviewSource.composer,
    );
    if (outcome == SendMessageOutcome.previewing) return;
    final currentStage = sc.activeStage;
    final sameContext =
        mounted &&
        !sc.isSessionTransitioning &&
        sc.sessionEpoch == epoch &&
        _activeSessionId == sid &&
        currentStage?.session.id == sid &&
        currentStage?.activeBranchId == branchId;
    if ((outcome == SendMessageOutcome.failed ||
            outcome == SendMessageOutcome.reverted) &&
        sameContext) {
      if (_inputController.text.isEmpty) {
        _inputController.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        if (brief != null && _brief.text.isEmpty) {
          _brief.text = brief;
          setState(() => _showBrief = true);
        }
        _draftsBySession[sid] = text;
        if (outcome == SendMessageOutcome.reverted) {
          widget.shellController.showNotice(
            '回复未完成，原内容已退回输入框，可直接修改或重发',
          );
        }
      } else if (outcome == SendMessageOutcome.reverted) {
        widget.shellController.showNotice(
          '回复未完成，原消息已撤销，已保留当前草稿',
        );
      }
    }
  }

  Future<void> _assignLightboxImageToCharacter(
    BuildContext hostContext,
    LightboxImageItem item, {
    required bool asAvatar,
  }) async {
    final stage = widget.stageController.activeStage;
    final characters = widget.libraryController.characters;
    if (characters.isEmpty) {
      widget.shellController.showNotice('资源库中暂无可选角色');
      return;
    }
    final picked = await showVelaCharacterPickerModal(
      context: hostContext,
      characters: characters,
      title: asAvatar ? '设为角色头像' : '设为角色参考图',
      suggestedCharacterId: stage?.session.characterId,
    );
    if (picked == null) return;
    final match = stage?.allIllustrations
        .where((c) => c.id == item.id)
        .firstOrNull;
    await widget.libraryController.assignMediaToCharacter(
      characterId: picked.id,
      assetId: match?.assetId ?? item.id,
      asAvatar: asAvatar,
    );
  }

  Future<void> _assignLightboxImageToProfileCover(
    BuildContext hostContext,
    LightboxImageItem item,
  ) async {
    final profiles = widget.settingsController.imageProfiles;
    if (profiles.isEmpty) {
      widget.shellController.showNotice('设置中暂无可选生图模型方案');
      return;
    }
    final picked = await showVelaImageProfilePickerModal(
      context: hostContext,
      profiles: profiles,
    );
    if (picked == null) return;
    final stage = widget.stageController.activeStage;
    final match = stage?.allIllustrations
        .where((c) => c.id == item.id)
        .firstOrNull;
    await widget.settingsController.bindAssetToProfileCover(
      assetId: match?.assetId ?? item.id,
      profileId: picked.id,
    );
  }

  void _openLightbox(List<LightboxImageItem> initialItems, int initialIndex) {
    final initialIds = initialItems.map((e) => e.id).toSet();
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: velaDuration(context, VelaMotion.drawerMs),
        reverseTransitionDuration: velaDuration(context, VelaMotion.microMs),
        transitionsBuilder: (ctx, animation, _, child) {
          if (velaReduceMotion(ctx)) return child;
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: VelaMotion.curve,
            ),
            child: child,
          );
        },
        pageBuilder: (routeContext, _, _) => ListenableBuilder(
          listenable: widget.stageController,
          builder: (ctx, _) {
            final liveStage = widget.stageController.activeStage;
            final liveAll = liveStage?.allIllustrations ??
                const <IllustrationCandidateVm>[];
            final liveById = <String, IllustrationCandidateVm>{
              for (final c in liveAll) c.id: c,
            };
            final liveItems = <LightboxImageItem>[
              for (final orig in initialItems)
                liveById[orig.id]?.toLightboxItem() ?? orig,
              for (final extra in liveAll)
                if (!initialIds.contains(extra.id) &&
                    initialItems.any((i) => i.id == extra.parentMediaId))
                  extra.toLightboxItem(),
            ];

            return LightboxCurtainView(
              items: liveItems,
              initialIndex: initialIndex,
              onClose: () => Navigator.of(routeContext).maybePop(),
              onToggleFavorite: (item) {
                widget.stageController.toggleIllustrationFavorite(item.id);
              },
              onSetAsAvatar: (item) => _assignLightboxImageToCharacter(
                routeContext,
                item,
                asAvatar: true,
              ),
              onSetAsReference: (item) => _assignLightboxImageToCharacter(
                routeContext,
                item,
                asAvatar: false,
              ),
              onSetAsProfileCover: (item) =>
                  _assignLightboxImageToProfileCover(routeContext, item),
              onOpenWorkshop: (item) {
                final stage = widget.stageController.activeStage;
                if (stage == null) return;
                IllustrationVm? foundIllus;
                var candIdx = 0;
                for (final p in stage.passages) {
                  for (final illus in p.illustrations) {
                    final idx = illus.candidates.indexWhere(
                      (c) => c.id == item.id,
                    );
                    if (idx >= 0) {
                      foundIllus = illus;
                      candIdx = idx;
                      break;
                    }
                  }
                  if (foundIllus != null) break;
                }
                if (foundIllus == null) return;
                Navigator.of(routeContext).pop();
                showImageWorkshopSheet(
                  context: context,
                  stageController: widget.stageController,
                  settingsController: widget.settingsController,
                  illustration: foundIllus,
                  candidateIndex: candIdx,
                );
              },
            );
          },
        ),
      ),
    );
  }

  void _openEvolutionSheet(PassageVm passage, EvolutionSummaryVm initialEvo) {
    final openedSessionId = widget.stageController.activeStage?.session.id;
    var closingForDetached = false;
    showVelaSideSheet<void>(
      context: context,
      title: '第 ${passage.floor} 层 · 记忆演化',
      width: 380,
      builder: (sheetCtx) {
        final theme = VelaTheme.of(sheetCtx);
        return ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[
            widget.stageController,
            widget.settingsController,
          ]),
          builder: (_, _) {
            final liveStage = widget.stageController.activeStage;
            final policy = widget.settingsController.policy;
            final sameSession =
                liveStage != null &&
                (openedSessionId == null ||
                    liveStage.session.id == openedSessionId);
            final livePassage = sameSession
                ? liveStage.passages
                      .where((p) => p.id == passage.id)
                      .firstOrNull
                : null;
            if (!sameSession || livePassage == null) {
              if (!closingForDetached) {
                closingForDetached = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (sheetCtx.mounted) {
                    Navigator.of(sheetCtx).maybePop();
                  }
                });
              }
              return const SizedBox.shrink(
                key: Key('vela_evolution_detail_sheet'),
              );
            }
            final rawEvo = livePassage.evolution ?? const EvolutionSummaryVm();
            final evo =
                livePassage.evolution?.visibleFor(
                  policy,
                  autoExtractMemory: liveStage.autoExtractMemory,
                  isEvolving: widget.stageController.isNodeEvolving(passage.id),
                ) ??
                const EvolutionSummaryVm();
            final canChronicle =
                !livePassage.isUser && livePassage.content.trim().isNotEmpty;
            final chronicleStatus = livePassage.effectiveChronicleStatus;
            final isDone = chronicleStatus == 'done';
            final isEvolving = widget.stageController.isNodeEvolving(
              passage.id,
            );
            final chronicleError = rawEvo.chronicleError?.trim();
            final hasChronicleError =
                chronicleError != null && chronicleError.isNotEmpty;
            final isEmptyDone =
                !canChronicle &&
                evo.diceRolls.isEmpty &&
                evo.changeHighlights.isEmpty &&
                evo.toolTraces.isEmpty;
            return ListView(
              key: const Key('vela_evolution_detail_sheet'),
              padding: const EdgeInsets.all(18),
              children: <Widget>[
                if (isEmptyDone)
                  VelaPaperCard(
                    padding: const EdgeInsets.all(14),
                    borderRadius: VelaRadius.md,
                    child: Text(
                      VelaL10n.stage.worldUpdated,
                      style: VelaTypography.ui(
                        fontSize: 13,
                        color: theme.inkSoft,
                      ),
                    ),
                  ),
                if (canChronicle) ...<Widget>[
                  VelaPaperCard(
                    key: Key('vela_chronicle_backfill_card_${passage.id}'),
                    padding: const EdgeInsets.all(12),
                    borderRadius: VelaRadius.md,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            VelaStatusBadge(
                              label: isEvolving
                                  ? VelaL10n.stage.chronicleEvolving
                                  : chronicleStatus == 'failed'
                                  ? VelaL10n.stage.chronicleFailed
                                  : chronicleStatus == 'stale'
                                  ? VelaL10n.stage.chronicleStale
                                  : isDone
                                  ? VelaL10n.stage.chronicleDone
                                  : VelaL10n.stage.chronicleUnextracted,
                              tone: isEvolving
                                  ? VelaBadgeTone.gold
                                  : chronicleStatus == 'failed'
                                  ? VelaBadgeTone.terracotta
                                  : chronicleStatus == 'stale'
                                  ? VelaBadgeTone.loop
                                  : isDone
                                  ? VelaBadgeTone.success
                                  : VelaBadgeTone.neutral,
                            ),
                            const Spacer(),
                            VelaPillButton(
                              key: Key('vela_backfill_chronicle_${passage.id}'),
                              label: isEvolving
                                  ? VelaL10n.stage.chronicleEvolving
                                  : isDone
                                  ? VelaL10n.stage.reextractChronicle
                                  : VelaL10n.stage.backfillChronicle,
                              icon: isDone
                                  ? Icons.refresh_rounded
                                  : Icons.auto_fix_high_rounded,
                              variant: isDone
                                  ? VelaButtonVariant.secondary
                                  : VelaButtonVariant.gold,
                              size: VelaButtonSize.sm,
                              onPressed:
                                  isEvolving ||
                                      widget
                                          .stageController
                                          .isAnyBackfillRunning
                                  ? null
                                  : () => widget.stageController
                                        .backfillChronicle(
                                          passage.id,
                                          force: isDone,
                                        ),
                            ),
                          ],
                        ),
                        if (hasChronicleError && !isEvolving) ...<Widget>[
                          const SizedBox(height: 8),
                          Text(
                            isDone
                                ? '上次重抽失败：$chronicleError（已保留原记录）'
                                : chronicleError,
                            key: Key('vela_chronicle_error_${passage.id}'),
                            style: VelaTypography.ui(
                              fontSize: 12,
                              height: 1.4,
                              color: theme.terracotta,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                if (evo.diceRolls.isNotEmpty) ...<Widget>[
                  VelaSectionTitle(
                    title: VelaL10n.stage.diceAndTools,
                    icon: Icons.casino_outlined,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: evo.diceRolls
                        .map((r) => DiceRollBadge(record: r))
                        .toList(growable: false),
                  ),
                  const SizedBox(height: 16),
                ],
                if (evo.changeHighlights.isNotEmpty) ...<Widget>[
                  VelaSectionTitle(
                    title: '静默史官记录',
                    icon: Icons.auto_stories_outlined,
                    count: evo.changeHighlights.length,
                  ),
                  const SizedBox(height: 8),
                  ...evo.changeHighlights.map(
                    (line) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: VelaPaperCard(
                        padding: const EdgeInsets.all(12),
                        borderRadius: VelaRadius.md,
                        child: Text(
                          line,
                          style: VelaTypography.ui(
                            fontSize: 13,
                            color: theme.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (evo.toolTraces.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  VelaSectionTitle(
                    title: '工具轨迹',
                    icon: Icons.terminal_rounded,
                  ),
                  const SizedBox(height: 8),
                  ...evo.toolTraces.map(
                    (trace) => Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        trace,
                        style: VelaTypography.mono(
                          fontSize: 12,
                          color: theme.inkSoft,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }

  Future<String?> _prompt(String title, String label, String confirm) =>
      showVelaModal<String>(
        context: context,
        title: title,
        builder: (ctx) => _TextPromptModalBody(
          initialValue: '',
          labelText: label,
          confirmLabel: confirm,
          autofocus: true,
          submitOnDone: true,
          onCancel: () => Navigator.pop(ctx),
          onConfirm: (v) => Navigator.pop(ctx, v),
        ),
      );
  Future<void> _rerollWithGuidance() async {
    _finishReveal();
    final sc = widget.stageController;
    if (_pendingUserBarBusy ||
        sc.isGenerating ||
        sc.isSwitchingSession ||
        sc.isPreviewLoading ||
        sc.isAnyBackfillRunning ||
        sc.isPassageMutationBusy ||
        sc.needsStageResync) {
      return;
    }
    final epoch = sc.sessionEpoch;
    final id = sc.activeStage?.passages.lastOrNull?.id;
    final instruction = await _prompt('重写末楼', '指导（留空直接重写）', '重写');
    if (mounted &&
        instruction != null &&
        sc.sessionEpoch == epoch &&
        sc.activeStage?.passages.lastOrNull?.id == id) {
      final guidance = instruction.trim().isEmpty ? null : instruction.trim();
      await sc.regenerateLast(guidance: guidance);
    }
  }

  Future<void> _rewrite() async {
    final sc = widget.stageController;
    final epoch = sc.sessionEpoch;
    final passage = sc.activeStage?.passages
        .where((p) => p.id == sc.annotatingPassageId)
        .firstOrNull;
    final range =
        (sc.pendingSelections
                    .where((a) => a.id == sc.activeSelectionId)
                    .firstOrNull ??
                sc.pendingSelections.firstOrNull)
            ?.range;
    if (passage == null || range == null || range.isEmpty || _rewriting) return;
    final before = range.slice(passage.content);
    bool current() =>
        mounted &&
        epoch == sc.sessionEpoch &&
        sc.annotatingPassageId == passage.id &&
        sc.pendingSelections.any((a) => a.range == range) &&
        !sc.isGenerating &&
        sc.activeStage?.passages.any(
              (p) => p.id == passage.id && p.content == passage.content,
            ) ==
            true;
    final instruction = await _prompt('局部改写', '改写要求', '预览');
    if (instruction == null || !current()) return;
    setState(() => _rewriting = true);
    try {
      final result = await sc.gateway.assistText(
        mode: AssistTextMode.rewriteSelection,
        prompt: instruction,
        context: before,
      );
      final after = result.text.trim();
      if (!mounted || !current()) return;
      if (after.isEmpty) throw StateError('未返回改写正文');
      final ok = await showVelaConfirmModal(
        context: context,
        title: '局部改写',
        message: '原文\n$before\n\n改后\n$after',
        confirmLabel: '仅替换选区',
      );
      if (ok && current()) {
        sc.cancelAnnotation();
        await sc.editPassage(
          passage.id,
          passage.content.replaceRange(range.start, range.end, after),
        );
      }
    } catch (e) {
      if (current()) widget.shellController.showNotice('改写失败：$e');
    } finally {
      if (mounted) setState(() => _rewriting = false);
    }
  }

  Future<void> _openEditPassageModal(PassageVm passage) {
    final sc = widget.stageController;
    if (sc.isGenerating ||
        sc.isPreviewLoading ||
        sc.isSwitchingSession ||
        sc.isPassageMutationBusy ||
        sc.needsStageResync) {
      return Future<void>.value();
    }
    _finishReveal();
    final dirty = VelaDirtyTracker();
    return showVelaModal<void>(
      context: context,
      title: '编辑第 ${passage.floor} 层正文',
      isDirty: () => dirty.isDirty,
      builder: (modalCtx) => _TextPromptModalBody(
        initialValue: passage.content,
        maxLines: 6,
        minLines: 3,
        confirmLabel: VelaL10n.common.save,
        dirtyTracker: dirty,
        onCancel: () => Navigator.of(modalCtx).maybePop(),
        onConfirm: (val) {
          dirty.markClean();
          widget.stageController.editPassage(passage.id, val);
          Navigator.of(modalCtx).pop();
        },
      ),
    );
  }

  Future<void> _openDeletePassageModal(
    StageStateVm stage,
    int idx,
    PassageVm passage,
  ) async {
    final sc = widget.stageController;
    if (sc.isGenerating ||
        sc.isPreviewLoading ||
        sc.isSwitchingSession ||
        sc.isPassageMutationBusy ||
        sc.needsStageResync) {
      return;
    }
    _finishReveal();
    final sid = stage.session.id;
    final branchId = stage.activeBranchId;
    final isLast = idx == stage.passages.length - 1;
    final remaining = stage.passages.length - idx;
    final confirmed = await showVelaConfirmModal(
      context: context,
      title: isLast ? '删除此层消息？' : '从此层起删除共 $remaining 层记录？',
      message: isLast
          ? '将移除该条消息，世界状态同步回退。'
          : '将移除第 ${passage.floor} 层及之后的全部内容，当前分支与世界状态同步回退。',
      confirmLabel: VelaL10n.common.delete,
      isDanger: true,
    );
    if (!confirmed ||
        !mounted ||
        sc.isGenerating ||
        sc.isPreviewLoading ||
        sc.isSwitchingSession ||
        sc.isPassageMutationBusy ||
        sc.needsStageResync ||
        _activeSessionId != sid ||
        sc.activeStage?.session.id != sid ||
        sc.activeStage?.activeBranchId != branchId) {
      return;
    }
    _collapseExpandedPassageActions();
    await sc.deleteFromPassage(passage.id);
  }

  Future<void> _openBranchModal(PassageVm passage) {
    return showVelaModal<void>(
      context: context,
      title: '从此层分叉新世界线',
      subtitle: '保留原世界线不受影响，随时可切换回来',
      builder: (modalCtx) => _TextPromptModalBody(
        initialValue: '分叉 · 第 ${passage.floor} 层',
        labelText: '新分支名称',
        confirmLabel: '创建并切换',
        submitOnDone: true,
        autofocus: true,
        onCancel: () => Navigator.of(modalCtx).maybePop(),
        onConfirm: (val) {
          widget.stageController.branchFromPassage(passage.id, val);
          Navigator.of(modalCtx).maybePop();
        },
      ),
    );
  }

  bool get _isSandboxStage =>
      widget.onExitRehearsal != null ||
      widget.stageController.activeStage?.session.snapshot?.sandbox == true;

  void _openSafetySettings([BuildContext? sheetContext]) {
    if (_isSandboxStage) {
      unawaited(
        confirmDisableSafeModeInPlace(
          sheetContext ?? context,
          () => widget.settingsController.setSafeMode(false),
        ),
      );
      return;
    }
    if (sheetContext != null &&
        sheetContext != context &&
        Navigator.of(sheetContext).canPop()) {
      Navigator.of(sheetContext).pop();
    }
    widget.settingsController.openExtensionsAndScriptsSettings();
  }

  void _openStoryBackstage(bool branches) => _openBackstageDrawer(
    canDockOverride: false,
    tabIndex: branches ? kBackstageBranchesTabIndex : null,
  );

  void _openBackstageDrawer({required bool canDockOverride, int? tabIndex}) {
    if (tabIndex != null) {
      widget.stageController.setBackstageTab(tabIndex);
    }
    if (canDockOverride) {
      if (!_backstageDockedOpen) {
        setState(() => _backstageDockedOpen = true);
      }
      return;
    }
    showVelaSideSheet<void>(
      context: context,
      width: 400,
      showCloseButton: false,
      builder: (sheetCtx) => BackstageDrawerContent(
        settingsController: widget.settingsController,
        onGuidance: (v) {
          Navigator.pop(sheetCtx);
          _appendGuidance(v);
        },
        stageController: widget.stageController,
        libraryController: widget.libraryController,
        onClose: () => Navigator.of(sheetCtx).maybePop(),
        onOpenLightbox: _openLightbox,
      ),
    );
  }

  void _openQuickConfigSheet(
    StageStateVm stage, {
    required bool canDockBackstage,
  }) {
    final llmProviders = widget.settingsController.providersOf(ProviderKind.llm);
    showVelaSideSheet<void>(
      context: context,
      title: '当前剧目配置',
      subtitle: stage.session.title,
      width: 360,
      builder: (sheetCtx) {
        return ListenableBuilder(
          listenable: Listenable.merge([
            widget.stageController,
            widget.settingsController,
          ]),
          builder: (ctx, _) {
            final policy = widget.settingsController.policy;
            final current = widget.stageController.activeStage ?? stage;
            final theme = VelaTheme.of(ctx);
            return ListView(
              key: const Key('vela_stage_quick_config'),
              padding: const EdgeInsets.all(18),
              children: <Widget>[
                Text(
                  '当前对话模型',
                  style: VelaTypography.ui(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
                const SizedBox(height: 8),
                ...llmProviders.map((p) {
                  final selected = p.id == current.activeModelId;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: VelaPaperCard(
                      padding: const EdgeInsets.all(12),
                      borderRadius: VelaRadius.md,
                      highlighted: selected,
                      onTap: () => widget.stageController.updateToggles(
                        activeModelId: p.id,
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  p.name,
                                  style: VelaTypography.ui(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: theme.ink,
                                  ),
                                ),
                                Text(
                                  p.modelId,
                                  style: VelaTypography.mono(
                                    fontSize: 11.5,
                                    color: theme.inkSoft,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (selected)
                            Icon(
                              Icons.check_circle_rounded,
                              size: 18,
                              color: theme.teaGold,
                            ),
                        ],
                      ),
                    ),
                  );
                }),
                if (policy.enableAgentTools ||
                    policy.enableSilentHistorian ||
                    policy.enableDirector) ...[
                  const SizedBox(height: 12),
                  Material(
                    color: theme.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: theme.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (policy.enableAgentTools)
                          SwitchListTile.adaptive(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 2,
                            ),
                            title: const Text('本局启用内置工具'),
                            subtitle: const Text('查记忆、掷骰子与确定性更新数值轨道'),
                            value: current.enableAgentTools,
                            onChanged: (v) => widget.stageController
                                .updateToggles(enableAgentTools: v),
                          ),
                        if (policy.enableSilentHistorian)
                          SwitchListTile.adaptive(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 2,
                            ),
                            title: const Text('本局自动史官'),
                            value: current.autoExtractMemory,
                            onChanged: (v) => widget.stageController
                                .updateToggles(autoExtractMemory: v),
                          ),
                        if (policy.enableDirector) ...<Widget>[
                          SwitchListTile.adaptive(
                            key: const Key('vela_session_director_toggle'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 2,
                            ),
                            title: const Text('本局片场导演'),
                            subtitle: const Text('正文前预装技艺、代跑检定并输出正向台本'),
                            value: current.enableDirector,
                            onChanged: (v) => widget.stageController
                                .updateToggles(enableDirector: v),
                          ),
                          if (current.enableDirector)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: VelaPillButton(
                                      key: const Key(
                                        'vela_quick_config_open_director_desk',
                                      ),
                                      label: '打开导演席',
                                      icon: Icons.movie_filter_outlined,
                                      size: VelaButtonSize.sm,
                                      variant: VelaButtonVariant.gold,
                                      onPressed: () {
                                        Navigator.of(sheetCtx).pop();
                                        _openBackstageDrawer(
                                          canDockOverride: canDockBackstage,
                                          tabIndex: kBackstageDirectorTabIndex,
                                        );
                                      },
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  DirectorModeSelector(
                                    key: const Key('vela_session_director_mode'),
                                    keyPrefix: 'vela_session_director_mode',
                                    value: current.directorMode,
                                    showDescription: true,
                                    onChanged: (mode) => widget.stageController
                                        .updateToggles(directorMode: mode),
                                  ),
                                  const SizedBox(height: 10),
                                  DirectorNotesEditor(
                                    notes: current.directorNotes,
                                    title: '本局避雷便签',
                                    keyPrefix: 'session',
                                    onChanged: (notes) => widget.stageController
                                        .updateToggles(directorNotes: notes),
                                  ),
                                  if (current
                                      .avoidanceAnchors
                                      .isNotEmpty) ...<Widget>[
                                    const SizedBox(height: 8),
                                    Column(
                                      key: const Key(
                                        'vela_session_avoidance_radar',
                                      ),
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          '隐式避雷雷达',
                                          style: VelaTypography.ui(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w500,
                                            color: theme.inkFaint,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: current.avoidanceAnchors
                                              .map(
                                                (a) => Tooltip(
                                                  message: a.summary.isEmpty
                                                      ? a.reason
                                                      : a.summary,
                                                  child: VelaStatusBadge(
                                                    label: avoidanceAnchorLabel(
                                                      a,
                                                    ),
                                                    tone: VelaBadgeTone.loop,
                                                  ),
                                                ),
                                              )
                                              .toList(growable: false),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _openVoiceProfilePicker(BuildContext context) async {
    final profiles = widget.settingsController.ttsProfiles;
    if (profiles.length >= 2) {
      await showVelaSideSheet<void>(
        context: context,
        title: '切换语音方案',
        subtitle: '设为默认后将立即重配当前段落',
        width: 380,
        builder: (sheetCtx) {
          final theme = VelaTheme.of(sheetCtx);
          return ListView.separated(
            key: const Key('vela_voice_picker_sheet'),
            padding: const EdgeInsets.all(16),
            itemCount: profiles.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (ctx, idx) {
              final profile = profiles[idx];
              final voiceLabel = profile.voiceId.trim().isNotEmpty
                  ? profile.voiceId.trim()
                  : '默认音色';
              return VelaPaperCard(
                key: Key('vela_voice_profile_${profile.id}'),
                padding: const EdgeInsets.all(12),
                borderRadius: VelaRadius.md,
                highlighted: profile.isDefault,
                onTap: () async {
                  final targetSessionId =
                      widget.stageController.activeStage?.session.id;
                  final targetPassageId =
                      widget.stageController.speakingPassageId;
                  final targetAudioToken = widget.stageController.audioToken;
                  Navigator.of(sheetCtx).maybePop();
                  final saved = await widget.settingsController.saveTtsProfile(
                    profile.copyWith(isDefault: true),
                  );
                  if (saved == null || !mounted) return;
                  if (targetSessionId == null ||
                      targetPassageId == null ||
                      widget.stageController.activeStage?.session.id !=
                          targetSessionId ||
                      widget.stageController.speakingPassageId !=
                          targetPassageId ||
                      widget.stageController.audioToken != targetAudioToken) {
                    return;
                  }
                  await widget.stageController.resynthesizeCurrentWithProfile(
                    saved,
                    sessionId: targetSessionId,
                    passageId: targetPassageId,
                    expectedAudioToken: targetAudioToken,
                  );
                },
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            profile.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: VelaTypography.ui(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: theme.ink,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${profile.providerKind.label} · $voiceLabel',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: VelaTypography.ui(
                              fontSize: 12,
                              color: theme.inkSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (profile.isDefault)
                      Icon(
                        Icons.check_circle_rounded,
                        size: 18,
                        color: theme.teaGold,
                      ),
                  ],
                ),
              );
            },
          );
        },
      );
      return;
    }

    await showVelaModal<void>(
      context: context,
      title: '配置更多语音方案',
      maxWidth: 400,
      builder: (modalCtx) {
        final theme = VelaTheme.of(modalCtx);
        final msg = profiles.isEmpty
            ? '当前尚未配置语音方案。前往「设置 → 模型与媒体」添加语音方案后，即可在此自由切换声线。'
            : '当前仅配置了 1 套语音方案（「${profiles.first.name}」）。前往「设置 → 模型与媒体」添加更多语音方案后，即可在此快速切换。';
        return Text(
          msg,
          key: const Key('vela_voice_setup_guide'),
          style: VelaTypography.ui(
            fontSize: 13.5,
            height: 1.6,
            color: theme.inkSoft,
          ),
        );
      },
      actionsBuilder: (modalCtx) => <Widget>[
        VelaPillButton(
          label: VelaL10n.common.cancel,
          variant: VelaButtonVariant.ghost,
          size: VelaButtonSize.sm,
          onPressed: () => Navigator.of(modalCtx).maybePop(),
        ),
        VelaPillButton(
          key: const Key('vela_voice_goto_settings'),
          label: '去配置语音',
          icon: Icons.tune_rounded,
          variant: VelaButtonVariant.gold,
          size: VelaButtonSize.sm,
          onPressed: () {
            Navigator.of(modalCtx).maybePop();
            widget.settingsController.setSection(
              SettingsSection.modelsAndMedia,
            );
            widget.shellController.selectDestination(VelaDestination.settings);
          },
        ),
      ],
    );
  }

  Widget _buildMissingModelBanner(BuildContext context, VelaTheme theme) {
    return DecoratedBox(
      key: const Key('vela_stage_missing_model_banner'),
      decoration: BoxDecoration(
        color: theme.teaGoldSoft,
        borderRadius: VelaRadius.mdAll,
        border: Border.all(color: theme.teaGoldBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: <Widget>[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.auto_awesome_outlined,
                  size: 15,
                  color: theme.teaGold,
                ),
                const SizedBox(width: 6),
                Text(
                  '尚未配置对话模型',
                  style: VelaTypography.ui(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                VelaPillButton(
                  key: const Key('vela_stage_goto_models'),
                  label: '去配置模型',
                  variant: VelaButtonVariant.gold,
                  size: VelaButtonSize.sm,
                  onPressed: () {
                    widget.settingsController.setSection(
                      SettingsSection.modelsAndMedia,
                    );
                    widget.shellController.selectDestination(
                      VelaDestination.settings,
                    );
                  },
                ),
                VelaPillButton(
                  key: const Key('vela_stage_goto_backup'),
                  label: '恢复备份',
                  variant: VelaButtonVariant.secondary,
                  size: VelaButtonSize.sm,
                  onPressed: () {
                    widget.settingsController.setSection(
                      SettingsSection.backupAndStorage,
                    );
                    widget.shellController.selectDestination(
                      VelaDestination.settings,
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String? _handleRequestExpand(String? tab) {
    if (!mounted) return '当前页面未就绪';
    if (widget.settingsController.safeMode) {
      return '安全模式已暂停互动面板';
    }
    final stage = widget.stageController.activeStage;
    if (stage == null ||
        !stage.hasMicroFrontend ||
        stage.session.id != _activeSessionId) {
      return '当前会话未启用互动面板';
    }
    if (_scenarioSheetExpanded || widget.stageController.immersiveActive) {
      widget.stageController.cardBridge.dispatchNavigate(tab);
      return null;
    }
    _pendingInitialTab = tab;
    unawaited(_openScenarioSheet(stage, full: true, initialTab: tab));
    return null;
  }

  Future<void> _openScenarioSheet(
    StageStateVm stage, {
    bool full = false,
    String? initialTab,
  }) async {
    if (_scenarioSheetExpanded) return;
    final controller = widget.stageController;
    final effectiveTab = initialTab ?? _pendingInitialTab;
    _pendingInitialTab = null;
    setState(() => _scenarioSheetExpanded = true);
    try {
      // 先卸载内联控制器和回环服务，退出动画完成后再恢复。窄屏旋转也互斥。
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || controller.activeStage?.session.id != stage.session.id) {
        return;
      }
      controller.cardBridge.setPresentation(
        full ? 'sheet' : 'mobile_sheet',
        initialTab: effectiveTab,
      );
      await showVelaSideSheet<void>(
        context: context,
        title:
            stage.microFrontendTitle ??
            (full ? VelaL10n.game.interactiveCard : '玩法状态与互动卡'),
        subtitle: full ? null : stage.session.title,
        width: full ? 1280 : 400,
        builder: (sheetCtx) {
          _cardSheet = ModalRoute.of(sheetCtx);
          if (!full) {
            return _MobileHudSheetBody(
              initialStage: stage,
              stageController: controller,
              settingsController: widget.settingsController,
              onOpenSafetySettings: () => _openSafetySettings(sheetCtx),
            );
          }
          return ListenableBuilder(
            listenable: Listenable.merge([controller, widget.settingsController]),
            builder: (_, _) {
              final current = controller.activeStage;
              if (current == null ||
                  !current.hasMicroFrontend ||
                  current.session.id != stage.session.id) {
                return const Center(child: Text('互动卡已关闭'));
              }
              if (widget.settingsController.safeMode) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: SafeModeHtmlPlaceholder(
                      onOpenSettings: () => _openSafetySettings(sheetCtx),
                    ),
                  ),
                );
              }
              return Padding(
                key: const Key('vela_stage_full_card'),
                padding: const EdgeInsets.all(12),
                child: _stageCard(
                  current,
                  controller,
                  safeMode: widget.settingsController.safeMode,
                ),
              );
            },
          );
        },
      );
      await _cardSheet?.completed;
    } finally {
      _pendingInitialTab = null;
      _cardSheet = null;
      if (mounted) {
        controller.cardBridge.setPresentation(
          controller.immersiveActive ? 'immersive' : 'inline',
        );
        setState(() => _scenarioSheetExpanded = false);
      } else {
        controller.cardBridge.clearInitialTab();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        widget.stageController,
        widget.libraryController,
        widget.shellController,
        widget.settingsController,
      ]),
      builder: (context, _) {
        final stage = widget.stageController.activeStage;
        if (stage == null) {
          return _StageLandingView(
            stageController: widget.stageController,
            libraryController: widget.libraryController,
            mobileActions: widget.mobileLandingActions,
            onSessionDeleted: (sid) => _draftsBySession.remove(sid),
          );
        }
        if (widget.stageController.immersiveActive) {
          return _buildImmersiveStage(context, stage);
        }
        return _buildActiveStage(context, stage);
      },
    );
  }

  Future<void> _showImmersivePreview() async {
    if (!mounted) return;
    final sc = widget.stageController;
    if (!sc.immersiveActive ||
        sc.pendingDirectorPreview == null ||
        !TickerMode.valuesOf(context).enabled) {
      _showingPreview = false;
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => ListenableBuilder(
        listenable: sc,
        builder: (context, _) {
          final stage = sc.activeStage;
          final pending = sc.pendingDirectorPreview;
          if (!sc.immersiveActive || stage == null || pending == null) {
            final route = ModalRoute.of(dialogContext);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (route?.isCurrent == true) route!.navigator?.pop();
            });
            return const SizedBox.shrink();
          }
          return Dialog(
            insetPadding: const EdgeInsets.all(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: SingleChildScrollView(child: _previewCard(stage, pending)),
            ),
          );
        },
      ),
    );
    _showingPreview = false;
    if (mounted && sc.immersiveActive && sc.pendingDirectorPreview != null) {
      await sc.discardDirectorPreview();
    }
  }

  Widget _withMobileBack(Widget child, {bool isAnnotating = false}) {
    if (widget.onExitRehearsal != null) return child;
    bool intercept() =>
        widget.shellController.destination == VelaDestination.stage &&
        widget.stageController.activeStage != null;
    return PopScope(
      canPop: !intercept(),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !intercept()) return;
        if (isAnnotating) {
          widget.stageController.cancelAnnotation();
        } else {
          widget.stageController.leaveStage();
        }
      },
      child: child,
    );
  }

  Widget _buildImmersiveStage(BuildContext context, StageStateVm stage) {
    final sc = widget.stageController;
    if (!_showingPreview &&
        sc.pendingDirectorPreview != null &&
        TickerMode.valuesOf(context).enabled) {
      _showingPreview = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _showImmersivePreview(),
      );
    }
    final shell = widget.shellController;
    final body = ColoredBox(
      color: kImmersiveCanvas,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ImmersiveHostBar(
              stage: stage,
              rehearsal: _isSandboxStage,
              leave: widget.onExitRehearsal ?? sc.leaveStage,
              classic: () => sc.setImmersiveViewMode(false),
              backstage: _openStoryBackstage,
            ),
            if (!_isSandboxStage && shell.activeUndo != null)
              UndoBanner(
                message: shell.activeUndo!.message,
                onUndo: shell.triggerUndo,
                onDismiss: shell.dismissUndo,
              )
            else if (!_isSandboxStage && shell.statusToast != null)
              Text(
                shell.statusToast!,
                key: const Key('vela_status_toast'),
                style: VelaTypography.ui(color: Colors.white, fontSize: 12),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            Expanded(
              child: _scenarioSheetExpanded
                  ? const SizedBox.shrink()
                  : _stageCard(stage, sc, safeMode: false),
            ),
          ],
        ),
      ),
    );
    return VelaRailShell.isNarrowOf(context) ? _withMobileBack(body) : body;
  }

  Widget _buildActiveStage(BuildContext context, StageStateVm stage) {
    final theme = VelaTheme.of(context);
    final appearance = widget.shellController.appearance;
    final llmProviders = widget.settingsController.providersOf(ProviderKind.llm);
    final activeModel = llmProviders
        .where((p) => p.id == stage.activeModelId)
        .firstOrNull;
    final hasChatModel = llmProviders.any((p) => p.enabled);
    final showMissingModelBanner =
        widget.stageController.missingChatModelHint ||
        (widget.settingsController.providersLoaded && !hasChatModel);
    final imageModels = widget.settingsController.imageProfiles
        .map(
          (p) => StoryModelOption(
            id: p.id,
            name: p.name,
            subtitle: p.summarySubtitle,
            supportsMultiPanel: p.supportsMultiPanel,
          ),
        )
        .toList(growable: false);

    final lastSuggestions = stage.passages.isEmpty
        ? const <ActionSuggestionItem>[]
        : stage.passages.last.actionSuggestions;
    final policy = widget.settingsController.policy;
    final modelLabel =
        policy.enableAgentTools ||
            policy.enableDirector ||
            policy.enableSilentHistorian
        ? '模型与工具'
        : '模型';
    final isAnnotating =
        policy.enableIllustrations && widget.stageController.isAnnotating;
    final miniAudio = policy.enableVoice
        ? widget.stageController.miniAudioState
        : null;
    final stageExtensions = widget.settingsController.enabledStageExtensions;
    final hasFrozenStageExt =
        widget.settingsController.hasFrozenStageExtensions;

    return LayoutBuilder(
      builder: (context, constraints) {
        final canDockBackstage = constraints.maxWidth >= 1120;
        final isMobile = VelaRailShell.isNarrowOf(context);

        void toggleBackstage() {
          if (canDockBackstage) {
            setState(() => _backstageDockedOpen = !_backstageDockedOpen);
          } else {
            _openBackstageDrawer(canDockOverride: false);
          }
        }

        final mobileMetaParts = <String>[
          stage.session.clockLabel,
          modelLabel,
          if (activeModel != null) activeModel.name,
          if (stage.session.activeBranchName != 'main')
            stage.session.activeBranchName,
        ];

        final customUi =
            stage.hasMicroFrontend && !widget.settingsController.safeMode;
        final expanded = widget.stageController.microFrontendExpanded;
        final immersiveButton = IconButton(
          key: const Key('vela_stage_enter_immersive'),
          tooltip: '沉浸舞台',
          icon: Icon(Icons.fullscreen_rounded, size: 22, color: theme.teaGold),
          onPressed: () => widget.stageController.setImmersiveViewMode(true),
          style: IconButton.styleFrom(
            minimumSize: const Size(36, 40),
            padding: EdgeInsets.zero,
          ),
        );
        final Widget topBar = isMobile
            ? Container(
                height: 56,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: theme.surface,
                  border: Border(bottom: BorderSide(color: theme.border)),
                ),
                child: Row(
                  children: <Widget>[
                    Tooltip(
                      message: VelaL10n.stage.stageHome,
                      child: IconButton(
                        key: const Key('vela_stage_back_btn'),
                        onPressed: widget.onExitRehearsal ??
                            widget.stageController.leaveStage,
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          size: 21,
                          color: theme.ink,
                        ),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          key: const Key('vela_stage_config_pill'),
                          borderRadius: VelaRadius.smAll,
                          onTap: () => _openQuickConfigSheet(
                            stage,
                            canDockBackstage: canDockBackstage,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 6,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  stage.session.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: VelaTypography.editorialTitle(
                                    fontSize: 15,
                                    color: theme.ink,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Row(
                                  children: <Widget>[
                                    Flexible(
                                      child: Text(
                                        mobileMetaParts.join(' · '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: VelaTypography.ui(
                                          fontSize: 11.5,
                                          height: 1.2,
                                          color: theme.inkSoft,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    Icon(
                                      Icons.expand_more_rounded,
                                      size: 13,
                                      color: theme.inkFaint,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (customUi) immersiveButton,
                    if (stage.hasTrackers || stage.hasMicroFrontend)
                      Tooltip(
                        message: '玩法状态与互动卡',
                        child: IconButton(
                          key: const Key('vela_stage_mobile_hud_toggle'),
                          onPressed: () => _openScenarioSheet(stage),
                          icon: Stack(
                            clipBehavior: Clip.none,
                            children: <Widget>[
                              Icon(
                                Icons.widgets_outlined,
                                size: 20,
                                color: theme.teaGold,
                              ),
                              Positioned(
                                right: -2,
                                top: -2,
                                child: Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: theme.terracotta,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(40, 40),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                    if (stageExtensions.isNotEmpty || hasFrozenStageExt)
                      Tooltip(
                        message: hasFrozenStageExt
                            ? (_isSandboxStage
                                  ? '安全模式已暂停扩展，点击关闭安全模式'
                                  : '安全模式已暂停扩展，点击前往设置')
                            : '舞台扩展面板',
                        child: IconButton(
                          key: const Key('vela_stage_extensions_btn'),
                          onPressed: () {
                            if (hasFrozenStageExt && _isSandboxStage) {
                              _openSafetySettings();
                              return;
                            }
                            showExtensionSlotSheet(
                              context: context,
                              settingsController: widget.settingsController,
                              extensions: stageExtensions,
                              title: '舞台扩展面板',
                              onFillDraft: _append,
                              stageController: widget.stageController,
                            );
                          },
                          icon: Icon(
                            hasFrozenStageExt
                                ? Icons.lock_outline_rounded
                                : Icons.extension_outlined,
                            size: 20,
                            color: hasFrozenStageExt
                                ? theme.inkFaint
                                : theme.teaGold,
                          ),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(40, 40),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                    Tooltip(
                      message: VelaL10n.stage.openBackstage,
                      child: IconButton(
                        key: const Key('vela_stage_backstage_toggle'),
                        onPressed: toggleBackstage,
                        icon: Icon(
                          Icons.dock_rounded,
                          size: 20,
                          color: theme.teaGold,
                        ),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(40, 40),
                          padding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : Container(
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: theme.surface.withValues(alpha: 0.9),
                  border: Border(bottom: BorderSide(color: theme.border)),
                ),
                child: Row(
                  children: <Widget>[
                    Tooltip(
                      message: VelaL10n.stage.stageHome,
                      child: IconButton(
                        key: const Key('vela_stage_back_landing'),
                        onPressed: widget.onExitRehearsal ??
                            widget.stageController.returnToStageLanding,
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          size: 18,
                          color: theme.inkSoft,
                        ),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(34, 34),
                          padding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              stage.session.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: VelaTypography.editorialTitle(
                                fontSize: 15.5,
                                color: theme.ink,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          VelaStatusBadge(
                            key: const Key('vela_stage_clock_pill'),
                            label: stage.session.clockLabel,
                            tone: VelaBadgeTone.gold,
                            icon: Icons.schedule_rounded,
                          ),
                          if (stage.session.activeBranchName != 'main') ...<Widget>[
                            const SizedBox(width: 6),
                            VelaStatusBadge(
                              label: stage.session.activeBranchName,
                              tone: VelaBadgeTone.entity,
                              icon: Icons.call_split_rounded,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 190),
                      child: VelaPillButton(
                        key: const Key('vela_stage_config_pill'),
                        label: modelLabel,
                        icon: policy.enableAgentTools && stage.enableAgentTools
                            ? Icons.auto_awesome_outlined
                            : Icons.tune_rounded,
                        size: VelaButtonSize.sm,
                        variant: VelaButtonVariant.secondary,
                        onPressed: () => _openQuickConfigSheet(
                          stage,
                          canDockBackstage: canDockBackstage,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (customUi) ...[
                      if (constraints.maxWidth < 960)
                        immersiveButton
                      else
                        VelaPillButton(
                          key: const Key('vela_stage_enter_immersive'),
                          label: '沉浸舞台',
                          size: VelaButtonSize.sm,
                          icon: Icons.fullscreen_rounded,
                          variant: VelaButtonVariant.secondary,
                          onPressed: () =>
                              widget.stageController.setImmersiveViewMode(true),
                        ),
                      IconButton(
                        key: const Key('vela_micro_frontend_toggle'),
                        tooltip: expanded ? '收起内联面板' : '显示内联面板',
                        icon: Icon(
                          expanded
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          size: 18,
                        ),
                        onPressed:
                            widget.stageController.toggleMicroFrontendExpanded,
                        style: IconButton.styleFrom(
                          minimumSize: const Size(32, 36),
                          padding: EdgeInsets.zero,
                        ),
                      ),
                    ],
                    if (stage.hasMicroFrontend) ...<Widget>[
                      Tooltip(
                        message: widget.settingsController.safeMode
                            ? (_isSandboxStage
                                  ? '安全模式已暂停互动面板，点击关闭安全模式'
                                  : '安全模式已暂停互动面板，点击前往设置')
                            : '展开互动面板',
                        child: VelaPillButton(
                          key: const Key('vela_stage_interactive_panel_btn'),
                          label: '互动面板',
                          icon: widget.settingsController.safeMode
                              ? Icons.lock_outline_rounded
                              : Icons.widgets_outlined,
                          size: VelaButtonSize.sm,
                          variant: widget.settingsController.safeMode
                              ? VelaButtonVariant.ghost
                              : (_scenarioSheetExpanded
                                    ? VelaButtonVariant.gold
                                    : VelaButtonVariant.secondary),
                          onPressed: widget.settingsController.safeMode
                              ? _openSafetySettings
                              : () => _openScenarioSheet(stage, full: true),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    if (stageExtensions.isNotEmpty || hasFrozenStageExt) ...<Widget>[
                      Tooltip(
                        message: hasFrozenStageExt
                            ? (_isSandboxStage
                                  ? '安全模式已暂停扩展，点击关闭安全模式'
                                  : '安全模式已暂停扩展，点击前往设置')
                            : '舞台扩展面板',
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: VelaPillButton(
                            key: const Key('vela_stage_extensions_btn'),
                            label: hasFrozenStageExt
                                ? '扩展（已暂停）'
                                : stageExtensions.length == 1
                                ? stageExtensions.first.name
                                : '扩展 (${stageExtensions.length})',
                            icon: hasFrozenStageExt
                                ? Icons.lock_outline_rounded
                                : Icons.extension_outlined,
                            size: VelaButtonSize.sm,
                            variant: hasFrozenStageExt
                                ? VelaButtonVariant.ghost
                                : VelaButtonVariant.secondary,
                            onPressed: () {
                              if (hasFrozenStageExt && _isSandboxStage) {
                                _openSafetySettings();
                                return;
                              }
                              showExtensionSlotSheet(
                                context: context,
                                settingsController: widget.settingsController,
                                extensions: stageExtensions,
                                title: '舞台扩展面板',
                                onFillDraft: _append,
                                stageController: widget.stageController,
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    VelaPillButton(
                      key: const Key('vela_stage_backstage_toggle'),
                      label: VelaL10n.stage.openBackstage,
                      icon: Icons.dock_rounded,
                      size: VelaButtonSize.sm,
                      variant: (_backstageDockedOpen && canDockBackstage)
                          ? VelaButtonVariant.gold
                          : VelaButtonVariant.secondary,
                      onPressed: toggleBackstage,
                    ),
                  ],
                ),
              );

        final stageColumn = Column(
          children: <Widget>[
            topBar,

            // 经典桌面仅显示原生状态条或剧本面板，移动端收进抽屉。
            if (!isMobile && (stage.hasTrackers || stage.hasMicroFrontend))
              _GameCardHeaderBand(
                stage: stage,
                stageController: widget.stageController,
                safeMode: widget.settingsController.safeMode,
                onOpenSafetySettings: _openSafetySettings,
                sheetExpanded: _scenarioSheetExpanded,
                maxCardHeight: (constraints.maxHeight - 480).clamp(
                  kVelariaInlineCardMinHeight,
                  kVelariaInlineCardMaxHeight,
                ),
              ),

            // 正文阅读流 + 浮出「↓ 舞台有了新进展」胶囊
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  _collapseExpandedPassageActions();
                },
                child: Stack(
                  children: <Widget>[
                    NotificationListener<UserScrollNotification>(
                      onNotification: (notification) {
                        if (notification.depth != 0 ||
                            notification.metrics.axis != Axis.vertical) {
                          return false;
                        }
                        if (notification.direction != ScrollDirection.idle) {
                          _collapseExpandedPassageActions();
                        }
                        if (notification.direction == ScrollDirection.forward) {
                          _userScrolledUp = true;
                        } else if (notification.direction ==
                                ScrollDirection.reverse &&
                            _userScrolledUp &&
                            _scrollController.hasClients) {
                          final pos = _scrollController.position;
                          if (pos.pixels > _lastScrollPixels &&
                              pos.maxScrollExtent - pos.pixels <= 48) {
                            _userScrolledUp = false;
                            if (_hasUnreadProgress && mounted) {
                              setState(() => _hasUnreadProgress = false);
                            }
                          }
                        }
                        return false;
                      },
                      child: CustomScrollView(
                        key: const Key('vela_stage_reading_stream'),
                        controller: _scrollController,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        slivers: <Widget>[
                          const SliverToBoxAdapter(child: SizedBox(height: 16)),
                          SliverList(
                            delegate: SliverChildBuilderDelegate((
                              context,
                              idx,
                            ) {
                              final passage = stage.passages[idx];
                              final isLast = idx == stage.passages.length - 1;
                              final isEvolving = widget.stageController
                                  .isNodeEvolving(passage.id);
                              final evolution =
                                  passage.evolution?.visibleFor(
                                    policy,
                                    autoExtractMemory: stage.autoExtractMemory,
                                    isEvolving: isEvolving,
                                  ) ??
                                  (isEvolving
                                      ? const EvolutionSummaryVm(
                                          chronicleStatus: 'pending',
                                        )
                                      : null);
                              final isAnnotatingThis =
                                  isAnnotating &&
                                  widget.stageController.annotatingPassageId ==
                                      passage.id;
                              final isSpeakingThis =
                                  policy.enableVoice &&
                                  widget.stageController.speakingPassageId ==
                                      passage.id;
                              final replyVariants =
                                  widget.stageController.replyVariants;
                              final canRerollPassage =
                                  isLast &&
                                  widget.stageController.canRerollLastPassage;
                              final showReplyVariants =
                                  isLast &&
                                  !passage.isUser &&
                                  replyVariants.activeNodeId == passage.id &&
                                  replyVariants.variants.length > 1;
                              final rerollDisabled =
                                  widget.stageController.isGenerating ||
                                  widget.stageController.isAnyBackfillRunning ||
                                  widget
                                      .stageController
                                      .isPassageMutationBusy ||
                                  widget.stageController.isPreviewLoading ||
                                  widget.stageController.needsStageResync;
                              final variantDisabled =
                                  widget.stageController.isGenerating ||
                                  widget.stageController.isAnyBackfillRunning ||
                                  widget
                                      .stageController
                                      .isPassageMutationBusy ||
                                  widget.stageController.isPreviewLoading ||
                                  widget.stageController.needsStageResync;
                              final passageMutationDisabled =
                                  widget.stageController.isGenerating ||
                                  widget.stageController.isPreviewLoading ||
                                  widget
                                      .stageController
                                      .isPassageMutationBusy ||
                                  widget.stageController.needsStageResync;

                              Widget tile(String content) => StoryPassageTile(
                                key: Key('vela_stage_passage_${passage.id}'),
                                id: passage.id,
                                kind: passage.kind,
                                content: content,
                                speakerName: passage.speakerName,
                                speakerSubtitle: passage.speakerSubtitle,
                                speakerAvatar: passage.speakerAvatar,
                                thinking: passage.thinking,
                                cards: passage.cards,
                                useSerif: appearance.useSerif,
                                fontScale: appearance.fontScale,
                                lineHeight: appearance.lineHeight,
                                maxReadingWidth: appearance.lineWidth,
                                startChar: isSpeakingThis
                                    ? widget
                                          .stageController
                                          .activeAudioLine
                                          ?.startChar
                                    : null,
                                endChar: isSpeakingThis
                                    ? widget
                                          .stageController
                                          .activeAudioLine
                                          ?.endChar
                                    : null,
                                isLastPassage: isLast,
                                annotationMode: isAnnotatingThis,
                                savedAnchors: policy.enableIllustrations
                                    ? passage.savedAnchors
                                    : const [],
                                pendingSelections: isAnnotatingThis
                                    ? widget.stageController.pendingSelections
                                    : const <StoryAnnotationAnchor>[],
                                activeSelectionId: isAnnotatingThis
                                    ? widget.stageController.activeSelectionId
                                    : null,
                                onAddSelection: isAnnotatingThis
                                    ? (range) => widget.stageController
                                          .addSelection(passage.content, range)
                                    : null,
                                onUpdateSelection: isAnnotatingThis
                                    ? (id, range) => widget.stageController
                                          .updateSelection(
                                            id,
                                            passage.content,
                                            range,
                                          )
                                    : null,
                                onBlockedNotice: (msg) =>
                                    widget.shellController.showNotice(msg),
                                isSpeaking: isSpeakingThis,
                                karaokeController: isSpeakingThis
                                    ? widget.stageController.karaokeClock
                                    : null,
                                illustrations: !policy.enableIllustrations
                                    ? const []
                                    : passage.illustrations
                                          .map((i) => i.toInlineData())
                                          .toList(growable: false),
                                onIllustrationOpenLightbox: (card, index) {
                                  _openLightbox(card.candidates, index);
                                },
                                onIllustrationOpenWorkshop: (card, index) {
                                  final illus = passage.illustrations
                                      .firstWhere((i) => i.id == card.id);
                                  showImageWorkshopSheet(
                                    context: context,
                                    stageController: widget.stageController,
                                    settingsController:
                                        widget.settingsController,
                                    illustration: illus,
                                    candidateIndex: index,
                                  );
                                },
                                onIllustrationCandidateChanged:
                                    (card, nextIndex) {
                                      if (nextIndex >= 0 &&
                                          nextIndex < card.candidates.length) {
                                        widget.stageController
                                            .selectIllustrationCandidate(
                                              card.candidates[nextIndex].id,
                                            );
                                      }
                                    },
                                onIllustrationToggleFavorite: (item) {
                                  widget.stageController
                                      .toggleIllustrationFavorite(item.id);
                                },
                                evolution: evolution
                                    ?.toPassageEvolutionSummary(
                                      isEvolving: isEvolving,
                                    ),
                                onEvolutionTap: evolution == null
                                    ? null
                                    : () => _openEvolutionSheet(
                                        passage,
                                        evolution,
                                      ),
                                onRetryChronicle: !passage.isUser
                                    ? () {
                                        final force =
                                            passage.effectiveChronicleStatus ==
                                            'done';
                                        unawaited(
                                          widget.stageController
                                              .backfillChronicle(
                                                passage.id,
                                                force: force,
                                              ),
                                        );
                                      }
                                    : null,
                                directorBrief: passage.directorBrief,
                                finishReason: passage.finishReason,
                                onContinueTurn:
                                    isLast &&
                                        !widget.stageController.isGenerating
                                    ? _triggerNextTurn
                                    : null,
                                onQuickReroll: canRerollPassage
                                    ? _quickReroll
                                    : null,
                                actionsExpanded:
                                    _expandedActionsPassageId == passage.id,
                                onToggleActions: () {
                                  FocusManager.instance.primaryFocus?.unfocus();
                                  final willExpand =
                                      _expandedActionsPassageId != passage.id;
                                  setState(() {
                                    _expandedActionsPassageId = willExpand
                                        ? passage.id
                                        : null;
                                  });
                                  if (willExpand && isLast) {
                                    _nudgeScrollForExpandedLastActions(
                                      passage.id,
                                    );
                                  } else {
                                    _expandScrollTimer?.cancel();
                                  }
                                },
                                onCopy: () {
                                  Clipboard.setData(
                                    ClipboardData(text: passage.content),
                                  );
                                  widget.shellController.showNotice('已复制段落内容');
                                },
                                onSpeak: !policy.enableVoice
                                    ? null
                                    : () => widget.stageController
                                          .toggleSpeakPassage(passage.id),
                                onIllustrate: !policy.enableIllustrations
                                    ? null
                                    : () => widget.stageController
                                          .enterAnnotationMode(passage.id),
                                onReroll: canRerollPassage
                                    ? _quickReroll
                                    : null,
                                onRerollWithGuidance: canRerollPassage
                                    ? _rerollWithGuidance
                                    : null,
                                rerollDisabled: rerollDisabled,
                                replyVariantIndex: showReplyVariants
                                    ? replyVariants.safeActiveIndex
                                    : null,
                                replyVariantCount: showReplyVariants
                                    ? replyVariants.variants.length
                                    : 0,
                                replyVariantDisabled: variantDisabled,
                                replyVariantSwitching: widget
                                    .stageController
                                    .isSwitchingReplyVariant,
                                onPrevReplyVariant: showReplyVariants
                                    ? () {
                                        _finishReveal();
                                        unawaited(
                                          widget.stageController
                                              .stepReplyVariant(-1),
                                        );
                                      }
                                    : null,
                                onNextReplyVariant: showReplyVariants
                                    ? () {
                                        _finishReveal();
                                        unawaited(
                                          widget.stageController
                                              .stepReplyVariant(1),
                                        );
                                      }
                                    : null,
                                onBranch: () => _openBranchModal(passage),
                                onEdit: () => _openEditPassageModal(passage),
                                editDisabled: passageMutationDisabled,
                                onDelete:
                                    ((idx > 0 || passage.isUser) &&
                                        passage.floor > 0)
                                    ? () => _openDeletePassageModal(
                                        stage,
                                        idx,
                                        passage,
                                      )
                                    : null,
                                deleteDisabled: passageMutationDisabled,
                              );
                              if (passage.id != _pseudoId || !_reveal.isAnimating) {
                                return tile(passage.content);
                              }
                              return AnimatedBuilder(
                                animation: _reveal,
                                builder: (context, _) {
                                  if (!_reveal.isAnimating || passage.id != _pseudoId) {
                                    return tile(passage.content);
                                  }
                                  final index = (_reveal.value * _clusterEnds.length).floor();
                                  return GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    key: const Key('vela_stage_pseudo_reveal'),
                                    onTap: _finishReveal,
                                    child: AbsorbPointer(
                                      child: tile(passage.content.substring(0, _clusterEnds[index])),
                                    ),
                                  );
                                },
                              );
                            }, childCount: stage.passages.length),
                          ),
                          if (widget.stageController.pendingUserMessage !=
                                  null &&
                              widget
                                  .stageController
                                  .pendingUserMessage!
                                  .isNotEmpty)
                            SliverToBoxAdapter(
                              child: StoryPassageTile(
                                key: const Key(
                                  'vela_stage_pending_user_passage',
                                ),
                                id: '_pending_user',
                                kind: StoryPassageKind.player,
                                speakerName: VelaL10n.stage.playerLabel,
                                content:
                                    widget.stageController.pendingUserMessage!,
                                useSerif: appearance.useSerif,
                                fontScale: appearance.fontScale,
                                lineHeight: appearance.lineHeight,
                                maxReadingWidth: appearance.lineWidth,
                              ),
                            ),
                          if (widget.stageController.isGenerating)
                            SliverToBoxAdapter(
                              child: StoryPassageTile(
                                key: const Key('vela_stage_streaming_passage'),
                                id: '_streaming',
                                kind: StoryPassageKind.dialogue,
                                speakerName: stage.session.characterName,
                                speakerSubtitle:
                                    widget
                                        .stageController
                                        .streamingToolStatus ??
                                    (widget
                                            .stageController
                                            .streamingContent
                                            .isEmpty
                                        ? '正在思考…'
                                        : '正在演绎…'),
                                speakerAvatar: stage.session.avatarImage,
                                thinking:
                                    widget
                                        .stageController
                                        .streamingThinking
                                        .isEmpty
                                    ? null
                                    : widget.stageController.streamingThinking,
                                content:
                                    widget
                                        .stageController
                                        .streamingContent
                                        .isEmpty
                                    ? (widget
                                              .stageController
                                              .streamingToolStatus ??
                                          '正在思考…')
                                    : widget.stageController.streamingContent,
                                useSerif: appearance.useSerif,
                                fontScale: appearance.fontScale,
                                lineHeight: appearance.lineHeight,
                                maxReadingWidth: appearance.lineWidth,
                              ),
                            ),
                          const SliverToBoxAdapter(child: SizedBox(height: 36)),
                        ],
                      ),
                    ),
                    if (_hasUnreadProgress)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 12,
                        child: Center(
                          child: VelaPillButton(
                            key: const Key('vela_new_progress_pill'),
                            label: '↓ ${VelaL10n.stage.newProgressPill}',
                            variant: VelaButtonVariant.gold,
                            size: VelaButtonSize.sm,
                            onPressed: _scrollToBottom,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // 底部输入舱（移动端贴底原生质感 + SafeArea；桌面端悬浮纸卡输入舱）
            if (isMobile)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.surface,
                  border: Border(top: BorderSide(color: theme.border)),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (isAnnotating) ...<Widget>[
                          if (widget
                              .stageController
                              .pendingSelections
                              .isNotEmpty)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: _rewriting ? null : _rewrite,
                                child: Text(_rewriting ? '改写中…' : '局部改写'),
                              ),
                            ),
                          AnnotationConfirmBar(
                            isMobileHint: true,
                            selections: widget.stageController.pendingSelections,
                            intent: widget.stageController.annotationIntent,
                            onIntentChanged:
                                widget.stageController.setAnnotationIntent,
                            onConfirm: () =>
                                widget.stageController.confirmIllustration(),
                            onAutoGenerate: () => widget.stageController
                                .confirmIllustration(autoPick: true),
                            onClear:
                                widget.stageController.clearPendingSelections,
                            onCancel: widget.stageController.cancelAnnotation,
                            activeSelectionId:
                                widget.stageController.activeSelectionId,
                            onSelectChip:
                                widget.stageController.selectPendingChip,
                            onRemoveSelection:
                                widget.stageController.removePendingSelection,
                            models: imageModels,
                            selectedModelId:
                                widget.stageController.annotationModelId,
                            onModelChanged:
                                widget.stageController.setAnnotationModel,
                          ),
                          const SizedBox(height: 6),
                        ],
                        if (miniAudio != null) ...<Widget>[
                          MiniAudioBar(
                            state: miniAudio,
                            clockController:
                                widget.stageController.karaokeClock,
                            onTogglePlayPause:
                                widget.stageController.togglePlayPauseAudio,
                            onToggleContinuous:
                                widget.stageController.toggleContinuousPlay,
                            onRegenerate:
                                widget.stageController.regenerateCurrentVoice,
                            onSaveExpressiveText: (
                              expressiveText, {
                              bool resynthesize = false,
                            }) {
                              widget.stageController.updateCurrentAudioLine(
                                expressiveText: expressiveText,
                                resynthesize: resynthesize,
                              );
                            },
                            onSwitchVoice: () =>
                                _openVoiceProfilePicker(context),
                            onClose: widget.stageController.stopAudio,
                          ),
                          const SizedBox(height: 6),
                        ],
                        AnimatedSize(
                          duration: velaDuration(context, VelaMotion.microMs),
                          curve: VelaMotion.curve,
                          alignment: Alignment.bottomCenter,
                          child:
                              (!isAnnotating &&
                                  lastSuggestions.isNotEmpty &&
                                  _suggestionsExpanded)
                              ? Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: ActionSuggestionChips(
                                    suggestions: lastSuggestions,
                                    onSelect: (item) =>
                                        _append(item.effectivePrompt),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        if (showMissingModelBanner) ...<Widget>[
                          _buildMissingModelBanner(context, theme),
                          const SizedBox(height: 6),
                        ],
                        _composerExtras(stage),
                        _buildMobileInputBar(
                          context,
                          theme,
                          stage,
                          hasSuggestions:
                              !isAnnotating && lastSuggestions.isNotEmpty,
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (isAnnotating) ...<Widget>[
                          if (widget
                              .stageController
                              .pendingSelections
                              .isNotEmpty)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: _rewriting ? null : _rewrite,
                                child: Text(_rewriting ? '改写中…' : '局部改写'),
                              ),
                            ),
                          AnnotationConfirmBar(
                            selections: widget.stageController.pendingSelections,
                            intent: widget.stageController.annotationIntent,
                            onIntentChanged:
                                widget.stageController.setAnnotationIntent,
                            onConfirm: () =>
                                widget.stageController.confirmIllustration(),
                            onAutoGenerate: () => widget.stageController
                                .confirmIllustration(autoPick: true),
                            onClear:
                                widget.stageController.clearPendingSelections,
                            onCancel: widget.stageController.cancelAnnotation,
                            activeSelectionId:
                                widget.stageController.activeSelectionId,
                            onSelectChip:
                                widget.stageController.selectPendingChip,
                            onRemoveSelection:
                                widget.stageController.removePendingSelection,
                            models: imageModels,
                            selectedModelId:
                                widget.stageController.annotationModelId,
                            onModelChanged:
                                widget.stageController.setAnnotationModel,
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (miniAudio != null) ...<Widget>[
                          MiniAudioBar(
                            state: miniAudio,
                            clockController:
                                widget.stageController.karaokeClock,
                            onTogglePlayPause:
                                widget.stageController.togglePlayPauseAudio,
                            onToggleContinuous:
                                widget.stageController.toggleContinuousPlay,
                            onRegenerate:
                                widget.stageController.regenerateCurrentVoice,
                            onSaveExpressiveText: (
                              expressiveText, {
                              bool resynthesize = false,
                            }) {
                              widget.stageController.updateCurrentAudioLine(
                                expressiveText: expressiveText,
                                resynthesize: resynthesize,
                              );
                            },
                            onSwitchVoice: () =>
                                _openVoiceProfilePicker(context),
                            onClose: widget.stageController.stopAudio,
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (!isAnnotating &&
                            lastSuggestions.isNotEmpty) ...<Widget>[
                          ActionSuggestionChips(
                            suggestions: lastSuggestions,
                            onSelect: (item) => _append(item.effectivePrompt),
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (showMissingModelBanner) ...<Widget>[
                          _buildMissingModelBanner(context, theme),
                          const SizedBox(height: 8),
                        ],
                        _composerExtras(stage),
                        _buildInputCapsule(context, theme, stage),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );

        if (!canDockBackstage || !_backstageDockedOpen) {
          if (isMobile) return _withMobileBack(stageColumn, isAnnotating: isAnnotating);
          return stageColumn;
        }

        return Row(
          children: <Widget>[
            Expanded(child: stageColumn),
            // 可拖拽调宽细分隔条
            MouseRegion(
              cursor: SystemMouseCursors.resizeColumn,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (d) {
                  widget.stageController.setBackstageWidth(
                    widget.stageController.backstageWidth - d.delta.dx,
                  );
                },
                child: SizedBox(
                  width: 6,
                  child: Center(
                    child: Container(width: 1, color: theme.border),
                  ),
                ),
              ),
            ),
            Container(
              width: widget.stageController.backstageWidth,
              color: theme.surface,
              child: BackstageDrawerContent(
                settingsController: widget.settingsController,
                onGuidance: _appendGuidance,
                stageController: widget.stageController,
                libraryController: widget.libraryController,
                onClose: () => setState(() => _backstageDockedOpen = false),
                onOpenLightbox: _openLightbox,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _mobileSuggestionsButton(VelaTheme theme, {bool compact = false}) {
    final dim = compact ? 30.0 : 38.0;
    return Semantics(
      button: true,
      label: '行动灵感',
      toggled: _suggestionsExpanded,
      child: Tooltip(
        message: _suggestionsExpanded ? '收起行动灵感' : '行动灵感',
        child: Material(
          color: _suggestionsExpanded ? theme.teaGoldSoft : theme.surfaceAlt,
          shape: CircleBorder(
            side: BorderSide(
              color: _suggestionsExpanded ? theme.teaGoldBorder : theme.border,
            ),
          ),
          child: InkWell(
            key: const Key('vela_stage_suggestions_toggle'),
            customBorder: const CircleBorder(),
            onTap: () {
              VelaHaptics.selection();
              setState(() => _suggestionsExpanded = !_suggestionsExpanded);
            },
            child: SizedBox(
              width: dim,
              height: dim,
              child: Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  Icon(
                    Icons.auto_awesome_rounded,
                    size: compact ? 15 : 18,
                    color: _suggestionsExpanded ? theme.teaGold : theme.inkSoft,
                  ),
                  if (!_suggestionsExpanded)
                    Positioned(
                      right: compact ? 5 : 7,
                      top: compact ? 5 : 7,
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: theme.teaGold,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _mobileNextTurnButton(VelaTheme theme, {bool compact = false}) {
    return Tooltip(
      message: VelaL10n.stage.nextTurn,
      child: Material(
        color: theme.surfaceAlt,
        borderRadius: VelaRadius.pillAll,
        child: InkWell(
          key: const Key('vela_stage_next_turn_btn'),
          borderRadius: VelaRadius.pillAll,
          onTap: _triggerNextTurn,
          child: Container(
            height: compact ? 30 : 38,
            padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 10),
            decoration: compact
                ? BoxDecoration(
                    borderRadius: VelaRadius.pillAll,
                    border: Border.all(color: theme.border),
                  )
                : null,
            child: Center(
              widthFactor: 1,
              child: Text(
                VelaL10n.stage.nextTurn,
                style: VelaTypography.ui(
                  fontSize: compact ? 11.5 : 12,
                  fontWeight: FontWeight.w500,
                  color: theme.inkSoft,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobileInputBar(
    BuildContext context,
    VelaTheme theme,
    StageStateVm stage, {
    required bool hasSuggestions,
  }) {
    final isGen = widget.stageController.isGenerating;
    final showPreviewToggle =
        widget.settingsController.policy.enableDirector && stage.enableDirector;
    final textFieldBox = DecoratedBox(
      decoration: BoxDecoration(
        color: theme.canvas,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Focus(
          child: TextField(
            key: const Key('vela_stage_input_field'),
            controller: _inputController,
            focusNode: _inputFocusNode,
            minLines: 1,
            maxLines: 4,
            style: VelaTypography.ui(fontSize: 14, color: theme.ink),
            decoration: InputDecoration(
              hintText: VelaL10n.stage.inputPlaceholder,
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 9),
            ),
          ),
        ),
      ),
    );
    final stopOrSendBtn = isGen
        ? Material(
            color: theme.danger.withValues(alpha: theme.isDark ? 0.22 : 0.12),
            shape: const CircleBorder(),
            child: InkWell(
              key: const Key('vela_stage_stop_btn'),
              customBorder: const CircleBorder(),
              onTap: () {
                if (!widget.stageController.canStop) return;
                VelaHaptics.medium();
                widget.stageController.stopFromInput();
              },
              child: SizedBox(
                width: 38,
                height: 38,
                child: Icon(
                  Icons.stop_rounded,
                  size: 20,
                  color: theme.danger,
                ),
              ),
            ),
          )
        : Tooltip(
            message: '发送',
            child: Material(
              color: theme.terracotta,
              shape: const CircleBorder(),
              child: InkWell(
                key: const Key('vela_stage_send_btn'),
                customBorder: const CircleBorder(),
                onTap: _sendCurrentInput,
                child: SizedBox(
                  width: 38,
                  height: 38,
                  child: Icon(
                    Icons.arrow_upward_rounded,
                    size: 20,
                    color: theme.terracottaInk,
                  ),
                ),
              ),
            ),
          );

    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 520) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                key: const Key('vela_stage_compact_aux_bar'),
                padding: const EdgeInsets.only(bottom: 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    _briefButton(compact: true),
                    if (showPreviewToggle)
                      _directorPreviewToggleChip(theme, stage),
                    if (_hasShortcuts) _quickButton(theme, compact: true),
                    if (hasSuggestions)
                      _mobileSuggestionsButton(theme, compact: true),
                    if (!isGen) _mobileNextTurnButton(theme, compact: true),
                  ],
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(child: textFieldBox),
                  const SizedBox(width: 6),
                  if (isGen && widget.stageController.queued == null)
                    _queueButton(),
                  stopOrSendBtn,
                ],
              ),
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            _briefButton(),
            if (showPreviewToggle) ...<Widget>[
              _directorPreviewToggleChip(theme, stage),
              const SizedBox(width: 4),
            ],
            if (_hasShortcuts) _quickButton(theme),
            if (hasSuggestions) ...<Widget>[
              _mobileSuggestionsButton(theme),
              const SizedBox(width: 6),
            ],
            Expanded(child: textFieldBox),
            const SizedBox(width: 6),
            if (isGen && widget.stageController.queued == null) _queueButton(),
            if (!isGen) ...<Widget>[
              _mobileNextTurnButton(theme),
              const SizedBox(width: 6),
            ],
            stopOrSendBtn,
          ],
        );
      },
    );
  }

  Widget _buildInputCapsule(
    BuildContext context,
    VelaTheme theme,
    StageStateVm stage,
  ) {
    final isGen = widget.stageController.isGenerating;
    final showPreviewToggle =
        widget.settingsController.policy.enableDirector && stage.enableDirector;
    final inputField = Focus(
      onKeyEvent: (_, event) {
        if (Theme.of(context).platform == TargetPlatform.android) {
          return KeyEventResult.ignored;
        }
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.enter &&
            !HardwareKeyboard.instance.isShiftPressed &&
            !isVelaImeComposing()) {
          _sendCurrentInput();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: TextField(
        key: const Key('vela_stage_input_field'),
        controller: _inputController,
        focusNode: _inputFocusNode,
        minLines: 1,
        maxLines: 5,
        style: VelaTypography.ui(fontSize: 14, color: theme.ink),
        decoration: InputDecoration(
          hintText: VelaL10n.stage.inputPlaceholder,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 4,
            vertical: 8,
          ),
        ),
      ),
    );
    final primaryBtn = isGen
        ? VelaPillButton(
            key: const Key('vela_stage_stop_btn'),
            label: VelaL10n.stage.stopGenerating,
            icon: Icons.stop_rounded,
            variant: VelaButtonVariant.danger,
            size: VelaButtonSize.sm,
            onPressed: () {
              if (!widget.stageController.canStop) return;
              VelaHaptics.medium();
              widget.stageController.stopFromInput();
            },
          )
        : VelaPillButton(
            key: const Key('vela_stage_send_btn'),
            label: '发送',
            icon: Icons.arrow_upward_rounded,
            variant: VelaButtonVariant.primary,
            size: VelaButtonSize.sm,
            onPressed: _sendCurrentInput,
          );

    return VelaPaperCard(
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      borderRadius: VelaRadius.lg,
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 520) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  key: const Key('vela_stage_compact_aux_bar'),
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      if (showPreviewToggle)
                        _directorPreviewToggleChip(theme, stage),
                      _briefButton(compact: true),
                      if (_hasShortcuts) _quickButton(theme, compact: true),
                      if (!isGen)
                        VelaPillButton(
                          key: const Key('vela_stage_next_turn_btn'),
                          label: VelaL10n.stage.nextTurn,
                          variant: VelaButtonVariant.ghost,
                          size: VelaButtonSize.sm,
                          onPressed: _triggerNextTurn,
                        ),
                    ],
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Expanded(child: inputField),
                    const SizedBox(width: 8),
                    if (isGen && widget.stageController.queued == null)
                      _queueButton(),
                    primaryBtn,
                  ],
                ),
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(child: inputField),
              const SizedBox(width: 8),
              if (showPreviewToggle) ...<Widget>[
                _directorPreviewToggleChip(theme, stage),
                const SizedBox(width: 6),
              ],
              _briefButton(),
              if (_hasShortcuts) _quickButton(theme),
              if (isGen && widget.stageController.queued == null) _queueButton(),
              if (!isGen) ...<Widget>[
                VelaPillButton(
                  key: const Key('vela_stage_next_turn_btn'),
                  label: VelaL10n.stage.nextTurn,
                  variant: VelaButtonVariant.ghost,
                  size: VelaButtonSize.sm,
                  onPressed: _triggerNextTurn,
                ),
                const SizedBox(width: 6),
              ],
              primaryBtn,
            ],
          );
        },
      ),
    );
  }
}

/// 手机端 HUD 底抽屉正文：当玩家在 HTML 互动卡中点击快捷行动按钮触发
/// `window.Velaria.sendAction(...)` 时，温和自动收起抽屉以便即刻看到舞台发送与流式回复。
class _MobileHudSheetBody extends StatefulWidget {
  const _MobileHudSheetBody({
    required this.initialStage,
    required this.stageController,
    required this.settingsController,
    this.onOpenSafetySettings,
  });

  final StageStateVm initialStage;
  final StageSessionController stageController;
  final SettingsController settingsController;
  final VoidCallback? onOpenSafetySettings;

  @override
  State<_MobileHudSheetBody> createState() => _MobileHudSheetBodyState();
}

class _MobileHudSheetBodyState extends State<_MobileHudSheetBody> {
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.stageController.cardBridge.actionSeqListenable.addListener(
      _onCardActionDispatched,
    );
  }

  @override
  void dispose() {
    widget.stageController.cardBridge.actionSeqListenable.removeListener(
      _onCardActionDispatched,
    );
    super.dispose();
  }

  void _onCardActionDispatched() {
    if (_closing || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _closing = true;
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.stageController,
        widget.settingsController,
      ]),
      builder: (ctx, _) {
        final current = widget.stageController.activeStage;
        if (current == null || current.session.id != widget.initialStage.session.id) {
          return const Center(child: Text('互动卡已关闭'));
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: _GameCardHeaderBand(
            stage: current,
            stageController: widget.stageController,
            safeMode: widget.settingsController.safeMode,
            onOpenSafetySettings: widget.onOpenSafetySettings,
          ),
        );
      },
    );
  }
}

/// 原生子窗容器：全屏/底抽屉模式占满固定矩形；桌面内联模式启用自适应高度贴合内容。
Widget _stageCard(
  StageStateVm stage,
  StageSessionController controller, {
  required bool safeMode,
  bool adaptive = false,
  double? minHeight,
  double? maxHeight,
  double? initialHeight,
}) {
  if (adaptive) {
    return MicroFrontendCardHost(
      key: ValueKey('vela_micro_card_${stage.session.id}'),
      minHeight: minHeight,
      maxHeight: maxHeight,
      initialHeight: initialHeight,
      htmlSource: stage.microFrontendHtml!,
      bridge: controller.cardBridge,
      title: stage.microFrontendTitle,
      safeMode: safeMode,
      hasRemoteMediaOrigins: stage.hasRemoteMediaOrigins,
      platformWebViewBuilder: resolveVelariaPlatformWebViewBuilder(),
    );
  }
  return LayoutBuilder(
    builder: (_, bounds) => MicroFrontendCardHost(
      key: ValueKey('vela_micro_card_${stage.session.id}'),
      height: bounds.maxHeight,
      htmlSource: stage.microFrontendHtml!,
      bridge: controller.cardBridge,
      title: stage.microFrontendTitle,
      safeMode: safeMode,
      hasRemoteMediaOrigins: stage.hasRemoteMediaOrigins,
      platformWebViewBuilder: resolveVelariaPlatformWebViewBuilder(),
    ),
  );
}

/// 原生 WebView 只占下一行，任何剧本都无法遮住宿主的退出与切换入口。
class _ImmersiveHostBar extends StatelessWidget {
  const _ImmersiveHostBar({
    required this.stage,
    required this.rehearsal,
    required this.leave,
    required this.classic,
    required this.backstage,
  });

  final StageStateVm stage;
  final bool rehearsal;
  final VoidCallback leave;
  final VoidCallback classic;
  final ValueChanged<bool> backstage;

  @override
  Widget build(BuildContext context) {
    const gold = Color(0xffe3c58c);
    const rule = Color(0xff514432);
    final compact = VelaRailShell.isNarrowOf(context);
    final iconOnly =
        MediaQuery.sizeOf(context).width <
        MediaQuery.textScalerOf(context).scale(280);
    final session = stage.session;
    Widget action(
      String id,
      String label,
      VoidCallback onTap, {
      bool back = false,
    }) => TextButton(
      key: Key('vela_immersive_$id'),
      style: TextButton.styleFrom(
        foregroundColor: gold,
        minimumSize: Size(compact ? 42 : 54, compact ? 44 : 38),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 12),
        shape: const RoundedRectangleBorder(),
        textStyle: VelaTypography.ui(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      onPressed: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (back) const Icon(Icons.arrow_back_rounded, size: 15),
          if (back) const SizedBox(width: 4),
          Text(label),
        ],
      ),
    );

    return Material(
      key: const Key('vela_immersive_bar'),
      color: kImmersiveCanvas,
      shape: const Border(bottom: BorderSide(color: rule)),
      child: SizedBox(
        height: compact ? 44 : 38,
        child: Row(
          children: [
            action('exit', rehearsal ? '退出试演' : '书架', leave, back: true),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    flex: 2,
                    child: Text(
                      session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VelaTypography.editorialTitle(
                        fontSize: 14,
                        color: const Color(0xfff0e8d8),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: rule),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        child: Text(
                          session.activeBranchName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VelaTypography.tabular(
                            fontSize: 11,
                            color: gold,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            action('classic', '原版阅读', classic),
            if (iconOnly) ...[
              IconButton(
                key: const Key('vela_immersive_branches'),
                tooltip: '分支',
                onPressed: () => backstage(true),
                icon: const Icon(
                  Icons.call_split_rounded,
                  color: gold,
                  size: 18,
                ),
              ),
              IconButton(
                key: const Key('vela_immersive_backstage'),
                tooltip: '后台',
                onPressed: () => backstage(false),
                icon: const Icon(Icons.dock_rounded, color: gold, size: 18),
              ),
            ] else ...[
              action('branches', '分支', () => backstage(true)),
              action('backstage', '后台', () => backstage(false)),
            ],
          ],
        ),
      ),
    );
  }
}

class _GameCardHeaderBand extends StatelessWidget {
  const _GameCardHeaderBand({
    required this.stage,
    required this.stageController,
    this.safeMode = false,
    this.onOpenSafetySettings,
    this.maxCardHeight,
    this.sheetExpanded = false,
  });

  final StageStateVm stage;
  final StageSessionController stageController;
  final bool safeMode;
  final VoidCallback? onOpenSafetySettings;
  final double? maxCardHeight;
  final bool sheetExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final customUi = stage.hasMicroFrontend && !safeMode;
    final showNativeHud = stage.hasTrackers && !customUi;
    final inSheet = maxCardHeight == null;
    final expanded = inSheet || stageController.microFrontendExpanded;
    if (customUi && !expanded) return const SizedBox.shrink();
    final inner = Column(
      key: const Key('vela_stage_game_card_band'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showNativeHud)
          TrackerHudStrip(
            compact: true,
            cardWidth: 162,
            trackers: stage.trackers
                .map((t) => t.toTrackerItemData())
                .toList(growable: false),
          ),
        if (stage.hasMicroFrontend && safeMode) ...[
          if (showNativeHud) const SizedBox(height: 8),
          SafeModeHtmlPlaceholder(onOpenSettings: onOpenSafetySettings),
        ],
        if (customUi && expanded)
          if (inSheet)
            Expanded(
              child: _stageCard(stage, stageController, safeMode: safeMode),
            )
          else if (sheetExpanded)
            SizedBox(
              height: kVelariaInlineCardDefaultHeight.clamp(
                kVelariaInlineCardMinHeight,
                maxCardHeight!,
              ),
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxCardHeight!),
              child: _stageCard(
                stage,
                stageController,
                safeMode: safeMode,
                adaptive: true,
                minHeight: kVelariaInlineCardMinHeight,
                maxHeight: maxCardHeight!,
                initialHeight: kVelariaInlineCardDefaultHeight,
              ),
            ),
      ],
    );

    if (inSheet) return inner;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: theme.canvas,
        border: Border(bottom: BorderSide(color: theme.border)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: inner,
        ),
      ),
    );
  }
}

/// 空态开场首页：直奔「最近继续」书签卡 +「角色与剧本精装封面画廊」。
class _StageLandingView extends StatelessWidget {
  const _StageLandingView({
    required this.stageController,
    required this.libraryController,
    this.mobileActions = const <Widget>[],
    this.onSessionDeleted,
  });

  final StageSessionController stageController;
  final LibraryController libraryController;
  final List<Widget> mobileActions;
  final ValueChanged<String>? onSessionDeleted;

  Future<void> _renameRecentSession(
    BuildContext context,
    SessionSummaryVm s,
  ) async {
    await showVelaModal<void>(
      context: context,
      title: '重命名剧目',
      maxWidth: 420,
      builder: (modalCtx) => _TextPromptModalBody(
        fieldKey: const Key('vela_rename_session_field'),
        confirmButtonKey: const Key('vela_rename_session_confirm'),
        initialValue: s.title,
        labelText: '剧目名称',
        confirmLabel: VelaL10n.common.save,
        requireNonEmpty: true,
        submitOnDone: true,
        autofocus: true,
        onCancel: () => Navigator.of(modalCtx).maybePop(),
        onConfirm: (val) {
          Navigator.of(modalCtx).maybePop();
          unawaited(stageController.renameSession(s.id, val));
        },
      ),
    );
  }

  Future<void> _deleteRecentSession(
    BuildContext context,
    SessionSummaryVm s,
  ) async {
    final confirmed = await showVelaConfirmModal(
      context: context,
      title: '删除剧目',
      message: '确定删除「${s.title}」吗？该剧目的所有剧情记录与分支将被永久移除，无法恢复。',
      confirmLabel: '删除剧目',
      isDanger: true,
    );
    if (!confirmed) return;
    final ok = await stageController.deleteSession(s.id);
    if (ok) {
      onSessionDeleted?.call(s.id);
    }
  }

  Future<void> _openRecentLongPressActions(
    BuildContext context,
    SessionSummaryVm s,
  ) async {
    VelaHaptics.selection();
    await showVelaSideSheet<void>(
      context: context,
      title: s.title,
      subtitle: '${s.floorCount} 层 · ${s.clockLabel}',
      width: 340,
      builder: (sheetCtx) {
        final theme = VelaTheme.of(sheetCtx);
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              VelaPaperCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                borderRadius: VelaRadius.md,
                onTap: () {
                  Navigator.of(sheetCtx).maybePop();
                  unawaited(_renameRecentSession(context, s));
                },
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.drive_file_rename_outline_rounded,
                      size: 18,
                      color: theme.inkSoft,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '重命名剧目',
                      style: VelaTypography.ui(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: theme.ink,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              VelaPaperCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                borderRadius: VelaRadius.md,
                onTap: () {
                  Navigator.of(sheetCtx).maybePop();
                  unawaited(_deleteRecentSession(context, s));
                },
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: theme.danger,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '删除剧目',
                      style: VelaTypography.ui(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: theme.danger,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRecentCard(
    BuildContext context,
    VelaTheme theme,
    SessionSummaryVm s, {
    required bool isMobile,
  }) {
    final card = VelaPaperCard(
      key: Key('vela_recent_session_${s.id}'),
      padding: EdgeInsets.all(isMobile ? 12 : 14),
      onTap: () => stageController.openSession(s.id),
      onLongPress: () => _openRecentLongPressActions(context, s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          VelaPortraitFrame(
            name: s.characterName,
            image: s.avatarImage,
            width: isMobile ? 54 : 56,
            height: isMobile ? 72 : 74,
            shape: VelaPortraitShape.bookCover,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          s.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VelaTypography.editorialTitle(
                            fontSize: 15,
                            color: theme.ink,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 28,
                      height: 26,
                      child: PopupMenuButton<String>(
                        key: Key('vela_recent_menu_${s.id}'),
                        tooltip: '更多操作',
                        padding: EdgeInsets.zero,
                        iconSize: 17,
                        icon: Icon(
                          Icons.more_horiz_rounded,
                          size: 17,
                          color: theme.inkFaint,
                        ),
                        onSelected: (action) {
                          if (action == 'rename') {
                            unawaited(_renameRecentSession(context, s));
                          } else if (action == 'delete') {
                            unawaited(_deleteRecentSession(context, s));
                          }
                        },
                        itemBuilder: (menuCtx) => <PopupMenuEntry<String>>[
                          PopupMenuItem<String>(
                            key: Key('vela_recent_rename_${s.id}'),
                            value: 'rename',
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  Icons.drive_file_rename_outline_rounded,
                                  size: 16,
                                  color: theme.inkSoft,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '重命名剧目',
                                  style: VelaTypography.ui(
                                    fontSize: 13,
                                    color: theme.ink,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem<String>(
                            key: Key('vela_recent_delete_${s.id}'),
                            value: 'delete',
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  Icons.delete_outline_rounded,
                                  size: 16,
                                  color: theme.danger,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '删除剧目',
                                  style: VelaTypography.ui(
                                    fontSize: 13,
                                    color: theme.danger,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    VelaStatusBadge(
                      label: s.clockLabel,
                      tone: VelaBadgeTone.gold,
                    ),
                    Text(
                      '${s.floorCount} 层 · ${s.updatedAtLabel}',
                      style: VelaTypography.tabular(
                        fontSize: 11,
                        color: theme.inkFaint,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  s.lastExcerpt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 12,
                    color: theme.inkSoft,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (isMobile) {
      return SizedBox(width: double.infinity, child: card);
    }
    return SizedBox(width: 300, child: card);
  }

  String? _resolveDefaultWorldId(CharacterVm char) {
    final preferred = char.defaultWorldId?.trim();
    if (preferred != null &&
        preferred.isNotEmpty &&
        libraryController.worlds.any((w) => w.id == preferred)) {
      return preferred;
    }
    return null;
  }

  Widget _buildMobileCharacterCard(
    BuildContext context,
    VelaTheme theme,
    CharacterVm char,
  ) {
    return VelaPaperCard(
      key: Key('vela_landing_char_${char.id}'),
      padding: const EdgeInsets.all(10),
      borderRadius: VelaRadius.md,
      onTap: () => stageController.startNewSession(
        characterId: char.id,
        worldId: _resolveDefaultWorldId(char),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          AspectRatio(
            aspectRatio: 0.78,
            child: LayoutBuilder(
              builder: (_, box) => VelaPortraitFrame(
                name: char.name,
                subtitle: char.subtitle,
                image: char.avatarImage,
                width: box.maxWidth,
                height: box.maxHeight,
                shape: VelaPortraitShape.bookCover,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            char.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: VelaTypography.editorialTitle(
              fontSize: 14.5,
              color: theme.ink,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            char.subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: VelaTypography.ui(
              fontSize: 11.5,
              color: theme.inkSoft,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              if (char.trackers.isNotEmpty)
                const VelaStatusBadge(
                  label: '玩法卡',
                  tone: VelaBadgeTone.gold,
                )
              else
                const VelaStatusBadge(
                  label: '纯文学',
                  tone: VelaBadgeTone.neutral,
                ),
              const Spacer(),
              Tooltip(
                message: VelaL10n.stage.openingOptions,
                child: InkWell(
                  key: Key('vela_opening_drawer_${char.id}'),
                  borderRadius: VelaRadius.pillAll,
                  onTap: () => _openStartOptionsSheet(context, char),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Icon(
                      Icons.tune_rounded,
                      size: 16,
                      color: theme.inkSoft,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final sessions = stageController.sessions;
    final characters = libraryController.characters;

    final scenarios = libraryController.scenarios;
    final shelf = <Widget>[
      if (scenarios.isNotEmpty) ...[
        VelaSectionTitle(
          title: '剧本',
          icon: Icons.menu_book_outlined,
          count: scenarios.length,
        ),
        for (final scenario in scenarios)
          Material(
            color: Colors.transparent,
            child: ListTile(
              title: Text(scenario.title),
              subtitle: scenario.summary.isEmpty
                  ? null
                  : Text(
                      scenario.summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
              trailing: const Icon(Icons.play_arrow_rounded),
              onTap: () => showStageIdentity(
                context,
                libraryController,
                stageController,
                scenario: scenario,
              ),
            ),
          ),
        const SizedBox(height: 16),
      ],
    ];

    final isMobile = VelaRailShell.isNarrowOf(context);
    final isBusy = stageController.isSwitchingSession || stageController.loading;
    final loadingBar = isBusy
        ? Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SizedBox(
              height: 2,
              child: LinearProgressIndicator(
                key: const Key('vela_landing_loading_bar'),
                minHeight: 2,
                color: theme.teaGold,
                backgroundColor: theme.teaGold.withValues(alpha: 0.16),
              ),
            ),
          )
        : null;
    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            height: 56,
            padding: const EdgeInsets.only(left: 16, right: 8),
            decoration: BoxDecoration(
              color: theme.surface,
              border: Border(bottom: BorderSide(color: theme.border)),
            ),
            child: Row(
              children: <Widget>[
                const VelaEmblem(size: 22),
                const SizedBox(width: 9),
                Text(
                  VelaL10n.brandName,
                  style: VelaTypography.editorialTitle(
                    fontSize: 18,
                    color: theme.ink,
                  ),
                ),
                const Spacer(),
                ...mobileActions,
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: <Widget>[
                SingleChildScrollView(
                  key: const Key('vela_stage_landing'),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      ...shelf,
                      if (sessions.isNotEmpty) ...<Widget>[
                        VelaSectionTitle(
                          title: VelaL10n.stage.recentSessions,
                          icon: Icons.bookmark_border_rounded,
                          count: sessions.length,
                        ),
                        const SizedBox(height: 10),
                        for (var i = 0; i < sessions.length; i++) ...<Widget>[
                          if (i > 0) const SizedBox(height: 10),
                          _buildRecentCard(
                            context,
                            theme,
                            sessions[i],
                            isMobile: true,
                          ),
                        ],
                        const SizedBox(height: 22),
                      ],
                      VelaSectionTitle(
                        title: VelaL10n.stage.characterGallery,
                        icon: Icons.auto_stories_outlined,
                        count: characters.length,
                      ),
                      const SizedBox(height: 12),
                      for (var i = 0; i < characters.length; i += 2) ...<Widget>[
                        if (i > 0) const SizedBox(height: 12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Expanded(
                              child: _buildMobileCharacterCard(
                                context,
                                theme,
                                characters[i],
                              ),
                            ),
                            const SizedBox(width: 12),
                            if (i + 1 < characters.length)
                              Expanded(
                                child: _buildMobileCharacterCard(
                                  context,
                                  theme,
                                  characters[i + 1],
                                ),
                              )
                            else
                              const Expanded(child: SizedBox.shrink()),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                ?loadingBar,
              ],
            ),
          ),
        ],
      );
    }

    return Stack(
      children: <Widget>[
        SingleChildScrollView(
          key: const Key('vela_stage_landing'),
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 48),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  ...shelf,
                  if (sessions.isNotEmpty) ...<Widget>[
                    VelaSectionTitle(
                      title: VelaL10n.stage.recentSessions,
                      icon: Icons.bookmark_border_rounded,
                      count: sessions.length,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 14,
                      runSpacing: 14,
                      children: sessions
                          .map(
                            (s) => _buildRecentCard(
                              context,
                              theme,
                              s,
                              isMobile: false,
                            ),
                          )
                          .toList(growable: false),
                    ),
                    const SizedBox(height: 28),
                  ],
                  VelaSectionTitle(
                    title: VelaL10n.stage.characterGallery,
                    subtitle: '轻点封面直接登台，或展开极简开场选项切换开场白与世界',
                    icon: Icons.auto_stories_outlined,
                    count: characters.length,
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 16,
                    runSpacing: 16,
                    children: characters.map((char) {
                      return SizedBox(
                        width: 214,
                        child: VelaPaperCard(
                          key: Key('vela_landing_char_${char.id}'),
                          padding: const EdgeInsets.all(14),
                          onTap: () => stageController.startNewSession(
                            characterId: char.id,
                            worldId: _resolveDefaultWorldId(char),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Center(
                                child: VelaPortraitFrame(
                                  name: char.name,
                                  subtitle: char.subtitle,
                                  image: char.avatarImage,
                                  width: 184,
                                  height: 214,
                                  shape: VelaPortraitShape.bookCover,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                char.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: VelaTypography.editorialTitle(
                                  fontSize: 16,
                                  color: theme.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                char.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: VelaTypography.ui(
                                  fontSize: 12,
                                  color: theme.inkSoft,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: <Widget>[
                                  if (char.trackers.isNotEmpty)
                                    const VelaStatusBadge(
                                      label: '玩法卡',
                                      tone: VelaBadgeTone.gold,
                                    )
                                  else
                                    const VelaStatusBadge(
                                      label: '纯文学',
                                      tone: VelaBadgeTone.neutral,
                                    ),
                                  const Spacer(),
                                  Tooltip(
                                    message: VelaL10n.stage.openingOptions,
                                    child: InkWell(
                                      key: Key('vela_opening_drawer_${char.id}'),
                                      borderRadius: VelaRadius.pillAll,
                                      onTap: () =>
                                          _openStartOptionsSheet(context, char),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 4,
                                        ),
                                        child: Icon(
                                          Icons.tune_rounded,
                                          size: 16,
                                          color: theme.inkSoft,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(growable: false),
                  ),
                ],
              ),
            ),
          ),
        ),
        ?loadingBar,
      ],
    );
  }

  Future<void> _openStartOptionsSheet(
    BuildContext context,
    CharacterVm char,
  ) {
    if (libraryController.playerProfiles.isNotEmpty || char.openings.isEmpty) {
      return showStageIdentity(
        context,
        libraryController,
        stageController,
        actor: char,
      );
    }
    return showVelaSideSheet<void>(
      context: context,
      title: '${char.name} · ${VelaL10n.stage.openingOptions}',
      subtitle: '可按需选择开场白、世界与扮演称呼',
      width: 400,
      builder: (sheetCtx) => _StartOptionsSheetBody(
        character: char,
        worlds: libraryController.worlds,
        onStart: ({required worldId, required openingIndex, required playerName}) {
          Navigator.of(sheetCtx).maybePop();
          stageController.startNewSession(
            characterId: char.id,
            worldId: worldId,
            openingIndex: openingIndex,
            playerName: playerName,
          );
        },
      ),
    );
  }
}

class _TextPromptModalBody extends StatefulWidget {
  const _TextPromptModalBody({
    required this.initialValue,
    required this.confirmLabel,
    required this.onCancel,
    required this.onConfirm,
    this.labelText,
    this.maxLines = 1,
    this.minLines = 1,
    this.requireNonEmpty = false,
    this.submitOnDone = false,
    this.autofocus = false,
    this.fieldKey,
    this.confirmButtonKey,
    this.dirtyTracker,
  });

  final String initialValue;
  final String confirmLabel;
  final VoidCallback onCancel;
  final ValueChanged<String> onConfirm;
  final String? labelText;
  final int maxLines;
  final int minLines;
  final bool requireNonEmpty;
  final bool submitOnDone;
  final bool autofocus;
  final Key? fieldKey;
  final Key? confirmButtonKey;
  final VelaDirtyTracker? dirtyTracker;

  @override
  State<_TextPromptModalBody> createState() => _TextPromptModalBodyState();
}

class _TextPromptModalBodyState extends State<_TextPromptModalBody> {
  late final TextEditingController _ctrl;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialValue);
    widget.dirtyTracker?.bindSnapshot(() => _ctrl.text);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _trySubmit() {
    final trimmed = _ctrl.text.trim();
    if (widget.requireNonEmpty && trimmed.isEmpty) {
      setState(() => _errorText = '名称不能为空');
      return;
    }
    widget.dirtyTracker?.commitSnapshot(_ctrl.text);
    widget.onConfirm(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          key: widget.fieldKey,
          controller: _ctrl,
          autofocus: widget.autofocus,
          maxLines: widget.maxLines,
          minLines: widget.minLines,
          textInputAction: widget.submitOnDone ? TextInputAction.done : null,
          onSubmitted: widget.submitOnDone ? (_) => _trySubmit() : null,
          onChanged: (_) {
            if (_errorText != null) {
              setState(() => _errorText = null);
            }
          },
          decoration: InputDecoration(
            labelText: widget.labelText,
            errorText: _errorText,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            VelaPillButton(
              label: VelaL10n.common.cancel,
              variant: VelaButtonVariant.ghost,
              size: VelaButtonSize.sm,
              onPressed: widget.onCancel,
            ),
            const SizedBox(width: 8),
            VelaPillButton(
              key: widget.confirmButtonKey,
              label: widget.confirmLabel,
              variant: VelaButtonVariant.primary,
              size: VelaButtonSize.sm,
              onPressed: _trySubmit,
            ),
          ],
        ),
      ],
    );
  }
}

class _StartOptionsSheetBody extends StatefulWidget {
  const _StartOptionsSheetBody({
    required this.character,
    required this.worlds,
    required this.onStart,
  });

  final CharacterVm character;
  final List<WorldVm> worlds;
  final void Function({
    required String? worldId,
    required int openingIndex,
    required String playerName,
  })
  onStart;

  @override
  State<_StartOptionsSheetBody> createState() => _StartOptionsSheetBodyState();
}

class _StartOptionsSheetBodyState extends State<_StartOptionsSheetBody> {
  final TextEditingController _playerNameCtrl = TextEditingController();
  late String? _selectedWorldId;
  int _selectedOpening = 0;

  @override
  void initState() {
    super.initState();
    final preferred = widget.character.defaultWorldId;
    final hasPreferred =
        preferred != null && widget.worlds.any((w) => w.id == preferred);
    _selectedWorldId = hasPreferred ? preferred : null;
  }

  @override
  void dispose() {
    _playerNameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final char = widget.character;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: <Widget>[
              Text(
                VelaL10n.library.openings,
                style: VelaTypography.ui(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: theme.ink,
                ),
              ),
              const SizedBox(height: 8),
              ...List<Widget>.generate(char.openings.length, (i) {
                final selected = i == _selectedOpening;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: VelaPaperCard(
                    padding: const EdgeInsets.all(12),
                    borderRadius: VelaRadius.md,
                    highlighted: selected,
                    onTap: () => setState(() => _selectedOpening = i),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '开场白 ${i + 1}',
                          style: VelaTypography.tabular(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: theme.teaGold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          char.openings[i],
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: VelaTypography.ui(
                            fontSize: 12.5,
                            color: theme.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
              const SizedBox(height: 12),
              Text(
                '所在世界',
                style: VelaTypography.ui(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: theme.ink,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  VelaPillButton(
                    key: const Key('vela_opening_world_none'),
                    label: '自由舞台（无世界）',
                    size: VelaButtonSize.sm,
                    variant: _selectedWorldId == null
                        ? VelaButtonVariant.gold
                        : VelaButtonVariant.secondary,
                    onPressed: () => setState(() => _selectedWorldId = null),
                  ),
                  ...widget.worlds.map((w) {
                    final active = w.id == _selectedWorldId;
                    return VelaPillButton(
                      label: w.name,
                      size: VelaButtonSize.sm,
                      variant: active
                          ? VelaButtonVariant.gold
                          : VelaButtonVariant.secondary,
                      onPressed: () => setState(() => _selectedWorldId = w.id),
                    );
                  }),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _playerNameCtrl,
                decoration: const InputDecoration(
                  labelText: '你的扮演称呼（可选）',
                  hintText: '留空默认以「我」登台',
                ),
              ),
            ],
          ),
        ),
        const VelaHairlineDivider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
          child: Align(
            alignment: Alignment.centerRight,
            child: VelaPillButton(
              key: const Key('vela_opening_confirm_start'),
              label: VelaL10n.stage.enterStage,
              icon: Icons.play_arrow_rounded,
              variant: VelaButtonVariant.primary,
              onPressed: () => widget.onStart(
                worldId: _selectedWorldId,
                openingIndex: _selectedOpening,
                playerName: _playerNameCtrl.text,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
