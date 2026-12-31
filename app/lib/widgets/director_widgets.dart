import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../app/theme.dart';
import '../design/design.dart';

const int kMaxDirectorNotes = 32;
const int kMaxDirectorNoteLength = 200;

const List<sdk.DirectorMode> kDirectorModeOrder = <sdk.DirectorMode>[
  sdk.DirectorMode.stagehand,
  sdk.DirectorMode.gentle,
  sdk.DirectorMode.director,
  sdk.DirectorMode.arc,
];

String directorModeLabel(sdk.DirectorMode mode) => switch (mode) {
  sdk.DirectorMode.stagehand => '纯场记',
  sdk.DirectorMode.gentle => '微澜',
  sdk.DirectorMode.director => '变奏',
  sdk.DirectorMode.arc => '命轨',
};

String directorModeBrief(sdk.DirectorMode mode) => switch (mode) {
  sdk.DirectorMode.stagehand => '省钱预装与代跑工具，零剧情插手',
  sdk.DirectorMode.gentle => '生活日常与人物暗流，禁危机',
  sdk.DirectorMode.director => '事件压力、危机门控与四段事件弧',
  sdk.DirectorMode.arc => '紧扣主线关注点与连续推进',
};

String arcStageLabel(sdk.ArcStage stage) => switch (stage) {
  sdk.ArcStage.opening => '开端',
  sdk.ArcStage.core => '核心',
  sdk.ArcStage.development => '深化',
  sdk.ArcStage.closing => '收束',
};

VelaBadgeTone arcStageTone(sdk.ArcStage stage) => switch (stage) {
  sdk.ArcStage.opening => VelaBadgeTone.entity,
  sdk.ArcStage.core => VelaBadgeTone.gold,
  sdk.ArcStage.development => VelaBadgeTone.loop,
  sdk.ArcStage.closing => VelaBadgeTone.terracotta,
};

/// 四档导演风格胶囊切换器（纯场记 / 微澜 / 变奏 / 命轨）。
class DirectorModeSelector extends StatelessWidget {
  const DirectorModeSelector({
    super.key,
    required this.value,
    required this.onChanged,
    this.keyPrefix = 'vela_director_mode',
    this.showDescription = false,
  });

  final sdk.DirectorMode value;
  final ValueChanged<sdk.DirectorMode> onChanged;
  final String keyPrefix;
  final bool showDescription;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final duration = velaDuration(context, VelaMotion.microMs);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        DecoratedBox(
          decoration: BoxDecoration(
            color: theme.surfaceAlt,
            borderRadius: VelaRadius.pillAll,
            border: Border.all(color: theme.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              children: kDirectorModeOrder
                  .map((mode) {
                    final selected = mode == value;
                    return Expanded(
                      child: Tooltip(
                        message: directorModeBrief(mode),
                        child: Semantics(
                          button: true,
                          selected: selected,
                          child: GestureDetector(
                            key: Key('${keyPrefix}_${mode.value}'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              if (!selected) {
                                VelaHaptics.selection();
                                onChanged(mode);
                              }
                            },
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: AnimatedContainer(
                                duration: duration,
                                curve: VelaMotion.curve,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 5.5,
                                ),
                                decoration: BoxDecoration(
                                  color: selected
                                      ? theme.surface
                                      : Colors.transparent,
                                  borderRadius: VelaRadius.pillAll,
                                  border: Border.all(
                                    color: selected
                                        ? theme.teaGoldBorder
                                        : Colors.transparent,
                                  ),
                                  boxShadow: selected
                                      ? <BoxShadow>[
                                          BoxShadow(
                                            color: theme.shadowColor,
                                            blurRadius: 6,
                                            offset: const Offset(0, 1),
                                          ),
                                        ]
                                      : null,
                                ),
                                child: Text(
                                  directorModeLabel(mode),
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: VelaTypography.ui(
                                    fontSize: 12,
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    height: 1.2,
                                    color: selected ? theme.ink : theme.inkSoft,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  })
                  .toList(growable: false),
            ),
          ),
        ),
        if (showDescription) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            directorModeBrief(value),
            key: Key('${keyPrefix}_brief'),
            style: VelaTypography.ui(
              fontSize: 11.5,
              height: 1.35,
              color: theme.inkFaint,
            ),
          ),
        ],
      ],
    );
  }
}

/// 事件压力时钟分格进度条（用于导演席与世界线索板，满格亮「已就绪」微标）。
class EventPressureMeter extends StatelessWidget {
  const EventPressureMeter({
    super.key,
    required this.pressure,
    required this.pressureMax,
    this.compact = false,
  });

  final int pressure;
  final int pressureMax;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final total = pressureMax <= 0 ? 4 : pressureMax;
    final filled = pressure.clamp(0, total);
    final ready = filled >= total;
    final segmentCount = total.clamp(1, 12);
    final filledSegments = total <= 12
        ? filled
        : ((filled / total) * segmentCount).round().clamp(0, segmentCount);
    final activeColor = ready ? theme.terracotta : theme.teaGold;

    return Row(
      children: <Widget>[
        Expanded(
          child: Row(
            children: List<Widget>.generate(segmentCount, (i) {
              final isFilled = i < filledSegments;
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    right: i == segmentCount - 1 ? 0 : 3,
                  ),
                  child: Container(
                    height: compact ? 5 : 6,
                    decoration: BoxDecoration(
                      color: isFilled
                          ? activeColor
                          : theme.border.withValues(alpha: 0.7),
                      borderRadius: VelaRadius.pillAll,
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '压力 $filled/$total',
          style: VelaTypography.tabular(
            fontSize: compact ? 11 : 11.5,
            fontWeight: ready ? FontWeight.w600 : FontWeight.w500,
            color: ready ? theme.terracotta : theme.teaGold,
          ),
        ),
        if (ready) ...<Widget>[
          const SizedBox(width: 6),
          const VelaStatusBadge(
            label: '已就绪',
            tone: VelaBadgeTone.terracotta,
            dot: true,
          ),
        ],
      ],
    );
  }
}

String stageBeatLabel(sdk.StageBeat beat) => switch (beat) {
  sdk.StageBeat.liveScene => '深挖当下',
  sdk.StageBeat.turn => '顺势转折',
  sdk.StageBeat.decelerate => '正向降速',
  sdk.StageBeat.climaxYield => '高潮让戏',
  sdk.StageBeat.adjudicate => '动作裁定',
};

VelaBadgeTone stageBeatTone(sdk.StageBeat beat) => switch (beat) {
  sdk.StageBeat.liveScene => VelaBadgeTone.neutral,
  sdk.StageBeat.turn => VelaBadgeTone.gold,
  sdk.StageBeat.decelerate => VelaBadgeTone.success,
  sdk.StageBeat.climaxYield => VelaBadgeTone.terracotta,
  sdk.StageBeat.adjudicate => VelaBadgeTone.loop,
};

String directorModelMetaLabel(sdk.DirectorBrief brief) {
  final model = brief.usedModel?.trim();
  final source = brief.degraded
      ? '规则预装（降级）'
      : (model == null || model.isEmpty ? '本地规则预装' : model);
  if (brief.elapsedMs > 0) {
    return '$source · ${brief.elapsedMs}ms';
  }
  return source;
}

String avoidanceAnchorLabel(sdk.AvoidanceAnchor anchor) {
  final remain = (anchor.ttlTurns - anchor.turnsElapsed).clamp(
    0,
    anchor.ttlTurns,
  );
  final kind = switch (anchor.reason.trim().toLowerCase()) {
    'rewrite' => '删改避雷',
    'regenerate' => '连刷避雷',
    _ => '避雷',
  };
  return '$kind · 剩余 $remain 轮';
}

/// 避雷便签编辑区（全局 / 剧本 / 单局复用，最多 32 条、单条 ≤ 200 字）。
class DirectorNotesEditor extends StatefulWidget {
  const DirectorNotesEditor({
    super.key,
    required this.notes,
    required this.onChanged,
    this.title = '避雷便签',
    this.keyPrefix = 'director',
    this.collapsible = true,
    this.initiallyExpanded,
  });

  final List<sdk.DirectorNote> notes;
  final ValueChanged<List<sdk.DirectorNote>> onChanged;
  final String title;
  final String keyPrefix;
  final bool collapsible;
  final bool? initiallyExpanded;

  @override
  State<DirectorNotesEditor> createState() => _DirectorNotesEditorState();
}

class _DirectorNotesEditorState extends State<DirectorNotesEditor> {
  final TextEditingController _input = TextEditingController();
  late bool _expanded;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _expanded =
        !widget.collapsible ||
        (widget.initiallyExpanded ?? widget.notes.isNotEmpty);
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _addNote() {
    final trimmed = _input.text.trim();
    if (trimmed.isEmpty ||
        trimmed.runes.length > kMaxDirectorNoteLength ||
        widget.notes.length >= kMaxDirectorNotes) {
      return;
    }
    VelaHaptics.selection();
    _seq += 1;
    final id = 'dn_${DateTime.now().microsecondsSinceEpoch}_$_seq';
    widget.onChanged(<sdk.DirectorNote>[
      ...widget.notes,
      sdk.DirectorNote(id: id, text: trimmed, enabled: true),
    ]);
    _input.clear();
  }

  void _toggleNote(int index) {
    VelaHaptics.selection();
    final next = List<sdk.DirectorNote>.of(widget.notes);
    final item = next[index];
    next[index] = sdk.DirectorNote(
      id: item.id,
      text: item.text,
      enabled: !item.enabled,
    );
    widget.onChanged(next);
  }

  void _removeNote(int index) {
    VelaHaptics.light();
    final next = List<sdk.DirectorNote>.of(widget.notes)..removeAt(index);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final count = widget.notes.length;
    final atLimit = count >= kMaxDirectorNotes;

    final header = InkWell(
      key: Key('vela_${widget.keyPrefix}_director_notes_header'),
      borderRadius: VelaRadius.smAll,
      onTap: widget.collapsible
          ? () => setState(() => _expanded = !_expanded)
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: <Widget>[
            Icon(Icons.push_pin_outlined, size: 15, color: theme.teaGold),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                widget.title,
                style: VelaTypography.ui(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: theme.ink,
                ),
              ),
            ),
            Text(
              '$count/$kMaxDirectorNotes',
              style: VelaTypography.tabular(
                fontSize: 11.5,
                color: atLimit ? theme.terracotta : theme.inkFaint,
              ),
            ),
            if (widget.collapsible) ...<Widget>[
              const SizedBox(width: 4),
              Icon(
                _expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 18,
                color: theme.inkSoft,
              ),
            ],
          ],
        ),
      ),
    );

    return Column(
      key: Key('vela_${widget.keyPrefix}_director_notes'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        header,
        if (_expanded) ...<Widget>[
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: Key('vela_${widget.keyPrefix}_director_note_input'),
                  controller: _input,
                  enabled: !atLimit,
                  maxLength: kMaxDirectorNoteLength,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _addNote(),
                  style: VelaTypography.ui(fontSize: 12.5, color: theme.ink),
                  decoration: InputDecoration(
                    isDense: true,
                    counterText: '',
                    hintText: atLimit
                        ? '已达 32 条上限'
                        : '添加避雷便签（≤200字，如：禁替主角抢答）',
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              VelaPillButton(
                key: Key('vela_${widget.keyPrefix}_director_note_add'),
                label: '添加',
                size: VelaButtonSize.sm,
                variant: VelaButtonVariant.secondary,
                onPressed: atLimit ? null : _addNote,
              ),
            ],
          ),
          if (widget.notes.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            ...widget.notes.asMap().entries.map((entry) {
              final idx = entry.key;
              final note = entry.value;
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: DecoratedBox(
                  key: Key(
                    'vela_${widget.keyPrefix}_director_note_item_${note.id.isNotEmpty ? note.id : idx}',
                  ),
                  decoration: BoxDecoration(
                    color: theme.surfaceAlt.withValues(
                      alpha: theme.isDark ? 0.45 : 0.65,
                    ),
                    borderRadius: VelaRadius.smAll,
                    border: Border.all(color: theme.border),
                  ),
                  child: Row(
                    children: <Widget>[
                      IconButton(
                        key: Key(
                          'vela_${widget.keyPrefix}_director_note_toggle_$idx',
                        ),
                        tooltip: note.enabled ? '暂停此条' : '启用此条',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          note.enabled
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 17,
                          color: note.enabled ? theme.teaGold : theme.inkFaint,
                        ),
                        onPressed: () => _toggleNote(idx),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            note.text,
                            style: VelaTypography.ui(
                              fontSize: 12.5,
                              color: note.enabled ? theme.ink : theme.inkFaint,
                            ).copyWith(
                              decoration: note.enabled
                                  ? TextDecoration.none
                                  : TextDecoration.lineThrough,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        key: Key(
                          'vela_${widget.keyPrefix}_director_note_delete_$idx',
                        ),
                        tooltip: '删除便签',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: theme.inkSoft,
                        ),
                        onPressed: () => _removeNote(idx),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ],
      ],
    );
  }
}

/// 段落极轻 1 行可折叠「导演场记」微标与展开卡片。
class DirectorLogStrip extends StatefulWidget {
  const DirectorLogStrip({
    super.key,
    required this.passageId,
    required this.brief,
    this.diceCount = 0,
  });

  final String passageId;
  final sdk.DirectorBrief brief;
  final int diceCount;

  @override
  State<DirectorLogStrip> createState() => _DirectorLogStripState();
}

class _DirectorLogStripState extends State<DirectorLogStrip> {
  bool _expanded = false;

  String _summaryLine() {
    final parts = <String>['场记 · ${stageBeatLabel(widget.brief.beat)}'];
    if (widget.brief.preloadedSkills.isNotEmpty) {
      parts.add('${widget.brief.preloadedSkills.length}技艺');
    }
    if (widget.diceCount > 0) {
      parts.add('${widget.diceCount}骰点');
    }
    if (widget.brief.trackerSummary.isNotEmpty) {
      parts.add('${widget.brief.trackerSummary.length}轨道');
    }
    if (widget.brief.degraded) {
      parts.add('已降级');
    }
    return parts.join(' · ');
  }

  Widget _kvRow(VelaTheme theme, String label, String value) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 64,
          child: Text(
            label,
            style: VelaTypography.ui(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: theme.inkFaint,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: VelaTypography.ui(
              fontSize: 12,
              height: 1.45,
              color: theme.inkSoft,
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final brief = widget.brief;

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: Key('vela_director_log_toggle_${widget.passageId}'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                VelaHaptics.selection();
                setState(() => _expanded = !_expanded);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.movie_filter_outlined,
                      size: 13,
                      color: theme.inkFaint,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        _summaryLine(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: VelaTypography.ui(
                          fontSize: 11.5,
                          color: theme.inkFaint,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      _expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 15,
                      color: theme.inkFaint,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: VelaPaperCard(
                key: Key('vela_director_log_card_${widget.passageId}'),
                padding: const EdgeInsets.all(11),
                borderRadius: VelaRadius.md,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        VelaStatusBadge(
                          label: stageBeatLabel(brief.beat),
                          tone: stageBeatTone(brief.beat),
                        ),
                        Text(
                          directorModelMetaLabel(brief),
                          style: VelaTypography.tabular(
                            fontSize: 11,
                            color: theme.inkFaint,
                          ),
                        ),
                      ],
                    ),
                    if (brief.sceneAnchor.trim().isNotEmpty)
                      _kvRow(theme, '现状锚点', brief.sceneAnchor.trim()),
                    if (brief.dramaticFocus.trim().isNotEmpty)
                      _kvRow(theme, '戏眼', brief.dramaticFocus.trim()),
                    if (brief.adjudication.trim().isNotEmpty)
                      _kvRow(theme, '裁定', brief.adjudication.trim()),
                    if (brief.riskGuards.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            SizedBox(
                              width: 64,
                              child: Text(
                                '防穿帮',
                                style: VelaTypography.ui(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: theme.inkFaint,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: brief.riskGuards
                                    .map(
                                      (g) => Text(
                                        '· $g',
                                        style: VelaTypography.ui(
                                          fontSize: 12,
                                          height: 1.4,
                                          color: theme.inkSoft,
                                        ),
                                      ),
                                    )
                                    .toList(growable: false),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (brief.preloadedSkills.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: brief.preloadedSkills
                              .map(
                                (s) => VelaStatusBadge(
                                  label: '技艺 · $s',
                                  tone: VelaBadgeTone.entity,
                                ),
                              )
                              .toList(growable: false),
                        ),
                      ),
                    if (brief.trackerSummary.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: brief.trackerSummary
                              .map(
                                (t) => VelaStatusBadge(
                                  label: '轨道 · $t',
                                  tone: VelaBadgeTone.gold,
                                ),
                              )
                              .toList(growable: false),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 舞台输入舱上方的「本轮导演台本」预审卡（含加载态、微调、开拍、换一版、取消）。
class DirectorPreviewCard extends StatefulWidget {
  const DirectorPreviewCard({
    super.key,
    required this.isLoading,
    required this.directorMode,
    this.result,
    this.errorMessage,
    this.previewInvalidated = false,
    this.pendingText,
    required this.onConfirm,
    required this.onReroll,
    this.onRetryPreview,
    this.onSkipPreview,
    required this.onCancel,
  });

  final bool isLoading;
  final sdk.DirectorMode directorMode;
  final sdk.DirectorPreviewResult? result;
  final String? errorMessage;
  final bool previewInvalidated;
  final String? pendingText;
  final ValueChanged<sdk.DirectorBriefPatch?> onConfirm;
  final ValueChanged<String?> onReroll;
  final VoidCallback? onRetryPreview;
  final VoidCallback? onSkipPreview;
  final VoidCallback onCancel;

  @override
  State<DirectorPreviewCard> createState() => _DirectorPreviewCardState();
}

class _DirectorPreviewCardState extends State<DirectorPreviewCard> {
  final TextEditingController _focusController = TextEditingController();
  final TextEditingController _adjudicationController = TextEditingController();
  String? _syncedPreviewId;

  @override
  void initState() {
    super.initState();
    _syncFromResult();
  }

  @override
  void didUpdateWidget(covariant DirectorPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncFromResult();
  }

  void _syncFromResult() {
    final res = widget.result;
    if (res == null) {
      _syncedPreviewId = null;
      return;
    }
    if (_syncedPreviewId != res.previewId) {
      _syncedPreviewId = res.previewId;
      _focusController.text = res.brief.dramaticFocus;
      _adjudicationController.text = res.brief.adjudication;
    }
  }

  @override
  void dispose() {
    _focusController.dispose();
    _adjudicationController.dispose();
    super.dispose();
  }

  sdk.DirectorBriefPatch? _buildOverridePatch() {
    final brief = widget.result?.brief;
    if (brief == null) return null;
    final hideFocus = widget.directorMode == sdk.DirectorMode.stagehand;
    final editedFocus = _focusController.text.trim();
    final editedAdjudication = _adjudicationController.text.trim();
    final focusChanged = !hideFocus && editedFocus != brief.dramaticFocus.trim();
    final adjChanged = editedAdjudication != brief.adjudication.trim();
    if (widget.previewInvalidated) {
      return sdk.DirectorBriefPatch(
        dramaticFocus: hideFocus ? null : editedFocus,
        adjudication: editedAdjudication,
      );
    }
    if (!focusChanged && !adjChanged) return null;
    return sdk.DirectorBriefPatch(
      dramaticFocus: focusChanged ? editedFocus : null,
      adjudication: adjChanged ? editedAdjudication : null,
    );
  }

  String? _buildAvoidSummary() {
    final parts = <String>[
      if (widget.directorMode != sdk.DirectorMode.stagehand)
        _focusController.text.trim(),
      _adjudicationController.text.trim(),
    ].where((s) => s.isNotEmpty).toList(growable: false);
    if (parts.isEmpty) return null;
    return parts.join('；');
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);

    final pendingText = widget.pendingText?.trim();
    final errorMsg = widget.errorMessage?.trim();
    final hasError = errorMsg != null && errorMsg.isNotEmpty;

    if (widget.result == null) {
      if (widget.isLoading || !hasError) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: VelaPaperCard(
            key: const Key('vela_director_preview_loading'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            borderRadius: VelaRadius.md,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: theme.teaGold,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '导演准备台本中…',
                        style: VelaTypography.ui(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: theme.inkSoft,
                        ),
                      ),
                    ),
                    VelaPillButton(
                      key: const Key('vela_director_preview_cancel_loading'),
                      label: '取消',
                      size: VelaButtonSize.sm,
                      variant: VelaButtonVariant.ghost,
                      onPressed: widget.onCancel,
                    ),
                  ],
                ),
                if (pendingText != null && pendingText.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    '待发内容：$pendingText',
                    key: const Key('vela_director_preview_pending_text'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 12,
                      height: 1.35,
                      color: theme.inkSoft,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: VelaPaperCard(
          key: const Key('vela_director_preview_error'),
          padding: const EdgeInsets.all(12),
          borderRadius: VelaRadius.md,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.error_outline_rounded,
                    size: 15,
                    color: theme.terracotta,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '导演预审失败',
                      style: VelaTypography.ui(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: theme.ink,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                errorMsg,
                key: const Key('vela_director_preview_error_text'),
                style: VelaTypography.ui(
                  fontSize: 12,
                  height: 1.35,
                  color: theme.terracotta,
                ),
              ),
              if (pendingText != null && pendingText.isNotEmpty) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  '待发内容：$pendingText',
                  key: const Key('vela_director_preview_pending_text'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 12,
                    height: 1.35,
                    color: theme.inkSoft,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  VelaPillButton(
                    key: const Key('vela_director_preview_retry_btn'),
                    label: '重试预审',
                    icon: Icons.refresh_rounded,
                    variant: VelaButtonVariant.primary,
                    size: VelaButtonSize.sm,
                    onPressed: widget.onRetryPreview == null
                        ? null
                        : () {
                            VelaHaptics.selection();
                            widget.onRetryPreview!();
                          },
                  ),
                  if (widget.onSkipPreview != null)
                    VelaPillButton(
                      key: const Key('vela_director_preview_skip_btn'),
                      label: '跳过预审直接开拍',
                      icon: Icons.play_arrow_rounded,
                      variant: VelaButtonVariant.secondary,
                      size: VelaButtonSize.sm,
                      onPressed: () {
                        VelaHaptics.light();
                        widget.onSkipPreview!();
                      },
                    ),
                  VelaPillButton(
                    key: const Key('vela_director_preview_cancel_error'),
                    label: '取消',
                    variant: VelaButtonVariant.ghost,
                    size: VelaButtonSize.sm,
                    onPressed: () {
                      VelaHaptics.light();
                      widget.onCancel();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final result = widget.result!;
    final brief = result.brief;
    final skills = result.matchedSkills.isNotEmpty
        ? result.matchedSkills
        : brief.preloadedSkills;
    final trackers = result.pendingTrackers.isNotEmpty
        ? result.pendingTrackers
        : brief.trackerSummary;
    final hideFocus = widget.directorMode == sdk.DirectorMode.stagehand;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: VelaPaperCard(
        key: const Key('vela_director_preview_card'),
        padding: const EdgeInsets.all(12),
        borderRadius: VelaRadius.md,
        highlighted: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.movie_filter_outlined,
                      size: 15,
                      color: theme.teaGold,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '本轮导演台本',
                      style: VelaTypography.ui(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: theme.ink,
                      ),
                    ),
                    const SizedBox(width: 8),
                    VelaStatusBadge(
                      key: const Key('vela_director_preview_beat'),
                      label: stageBeatLabel(brief.beat),
                      tone: stageBeatTone(brief.beat),
                    ),
                    const Spacer(),
                    Flexible(
                      child: Text(
                        directorModelMetaLabel(brief),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: VelaTypography.tabular(
                          fontSize: 11,
                          color: theme.inkFaint,
                        ),
                      ),
                    ),
                  ],
                ),
                if (pendingText != null && pendingText.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    '待发内容：$pendingText',
                    key: const Key('vela_director_preview_pending_text'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 12,
                      height: 1.35,
                      color: theme.ink,
                    ),
                  ),
                ],
                if (brief.sceneAnchor.trim().isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    '现状锚点：${brief.sceneAnchor.trim()}',
                    style: VelaTypography.ui(
                      fontSize: 12,
                      height: 1.4,
                      color: theme.inkSoft,
                    ),
                  ),
                ],
                if (skills.isNotEmpty ||
                    result.dice.isNotEmpty ||
                    trackers.isNotEmpty ||
                    result.tools.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: <Widget>[
                      for (final s in skills)
                        VelaStatusBadge(
                          label: '技艺 · $s',
                          tone: VelaBadgeTone.entity,
                        ),
                      for (final d in result.dice)
                        VelaStatusBadge(
                          label:
                              '🎲 ${d.expression}=${d.total}${d.outcome != null && d.outcome!.isNotEmpty ? ' · ${d.outcome}' : ''}',
                          tone: VelaBadgeTone.gold,
                        ),
                      for (final t in trackers)
                        VelaStatusBadge(
                          label: '轨道 · $t',
                          tone: VelaBadgeTone.gold,
                        ),
                      for (final tool in result.tools)
                        VelaStatusBadge(
                          label: tool.summary.isEmpty
                              ? '工具 · ${tool.name}'
                              : '${tool.name} · ${tool.summary}',
                          tone: VelaBadgeTone.neutral,
                        ),
                    ],
                  ),
                ],
                if (brief.riskGuards.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.surfaceAlt.withValues(
                        alpha: theme.isDark ? 0.4 : 0.65,
                      ),
                      borderRadius: VelaRadius.smAll,
                      border: Border.all(color: theme.border),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 6,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '防穿帮核查',
                            style: VelaTypography.ui(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: theme.inkFaint,
                            ),
                          ),
                          const SizedBox(height: 2),
                          for (final g in brief.riskGuards)
                            Text(
                              '· $g',
                              style: VelaTypography.ui(
                                fontSize: 12,
                                height: 1.35,
                                color: theme.inkSoft,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                if (!hideFocus) ...<Widget>[
                  TextField(
                    key: const Key('vela_director_preview_focus_input'),
                    controller: _focusController,
                    minLines: 1,
                    maxLines: 2,
                    style: VelaTypography.ui(fontSize: 12.5, color: theme.ink),
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: '戏眼',
                      hintText: '本轮聚焦与切入方向（可微调）',
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                TextField(
                  key: const Key('vela_director_preview_adjudication_input'),
                  controller: _adjudicationController,
                  minLines: 1,
                  maxLines: 2,
                  style: VelaTypography.ui(fontSize: 12.5, color: theme.ink),
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: '裁定',
                    hintText: '行动结果、检定或规则边界（可微调）',
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    VelaPillButton(
                      key: const Key('vela_director_preview_confirm_btn'),
                      label: '开拍',
                      icon: Icons.play_arrow_rounded,
                      variant: VelaButtonVariant.primary,
                      size: VelaButtonSize.sm,
                      onPressed: widget.isLoading
                          ? null
                          : () {
                              VelaHaptics.light();
                              widget.onConfirm(_buildOverridePatch());
                            },
                    ),
                    const SizedBox(width: 8),
                    VelaPillButton(
                      key: const Key('vela_director_preview_reroll_btn'),
                      label: widget.isLoading ? '换一版中…' : '换一版',
                      icon: Icons.refresh_rounded,
                      variant: VelaButtonVariant.secondary,
                      size: VelaButtonSize.sm,
                      onPressed: widget.isLoading
                          ? null
                          : () {
                              VelaHaptics.selection();
                              widget.onReroll(_buildAvoidSummary());
                            },
                    ),
                    const Spacer(),
                    VelaPillButton(
                      key: const Key('vela_director_preview_cancel_btn'),
                      label: '取消',
                      variant: VelaButtonVariant.ghost,
                      size: VelaButtonSize.sm,
                      onPressed: () {
                        VelaHaptics.light();
                        widget.onCancel();
                      },
                    ),
                  ],
                ),
                if (hasError && !widget.isLoading) ...<Widget>[
                  const SizedBox(height: 8),
                  Row(
                    key: const Key('vela_director_preview_reroll_error'),
                    children: <Widget>[
                      Icon(
                        Icons.error_outline_rounded,
                        size: 13.5,
                        color: theme.terracotta,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          errorMsg,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: VelaTypography.ui(
                            fontSize: 11.5,
                            height: 1.35,
                            color: theme.terracotta,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          key: const Key(
                            'vela_director_preview_reroll_retry_btn',
                          ),
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            VelaHaptics.selection();
                            widget.onReroll(_buildAvoidSummary());
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            child: Text(
                              '重试',
                              style: VelaTypography.ui(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: theme.teaGold,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
