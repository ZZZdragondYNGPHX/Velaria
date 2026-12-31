import 'dart:async';

import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/vela_controls.dart';
import '../../design/vela_haptics.dart';
import '../../design/vela_surface.dart';
import '../../state/models.dart' show PassageCardVm;
import '../director_widgets.dart';
import 'annotatable_story_text.dart';
import 'game_hud_widgets.dart';
import 'karaoke_sweep_text.dart';
import 'lightbox_curtain_view.dart';

/// 一体化舞台段落语义类型。
enum StoryPassageKind {
  /// 旁白与叙述：精装书页舒朗排版（680–720px）
  narration,

  /// 角色发言：极轻克制的纸面/暗幕轻气泡 + 茶金微边头像
  dialogue,

  /// 玩家发言：右对齐暖赤陶微边纸卡
  player,
}

/// 段落生成结束原因（仅非正常结束态在轻眉区展示轻标，`stop / toolCalls / null` 零占位）。
enum FinishReasonKind {
  stop,
  length,
  contentFilter,
  toolCalls,
  cancelled,
  other,
}

/// 段落侧边静默演化摘要模型（后台史官记录的变化与掷骰/工具轨迹）。
@immutable
class PassageEvolutionSummary {
  const PassageEvolutionSummary({
    this.worldChangesCount = 0,
    this.toolCallCount = 0,
    this.diceRolls = const <DiceRollRecord>[],
    this.changeHighlights = const <String>[],
    this.chronicleStatus,
    this.chronicleError,
    this.isEvolving = false,
  });

  final int worldChangesCount;
  final int toolCallCount;
  final List<DiceRollRecord> diceRolls;
  final List<String> changeHighlights;

  /// 史官抽取状态：`pending | done | stale | failed`。
  final String? chronicleStatus;

  /// 最近一次史官失败原因（`done` + 非空表示本次重抽失败、原记录保留）。
  final String? chronicleError;

  /// 当前是否正在进行史官抽取/补抽。
  final bool isEvolving;

  bool get needsBackfill =>
      chronicleStatus == 'stale' || chronicleStatus == 'failed';
  bool get isBackfillFailed => chronicleStatus == 'failed';
  bool get hasChronicleError =>
      chronicleError != null && chronicleError!.trim().isNotEmpty;
  bool get hasChronicleFailure => isBackfillFailed || hasChronicleError;

  bool get hasActivity =>
      worldChangesCount > 0 ||
      toolCallCount > 0 ||
      diceRolls.isNotEmpty ||
      isEvolving ||
      chronicleStatus != null ||
      hasChronicleError;
}

/// 段落侧边静默演化微标：
/// - 无变化且无史官状态时彻底隐身；
/// - 抽取中呈柔和脉冲态；
/// - 有世界/轨道/伏笔/掷骰变化或已抽取时亮起极轻微点；
/// - 失败/存在 `chronicleError` 时在微标旁显示极轻可点胶囊「史官失败 · 重试」。
class EvolutionMicroGlyph extends StatefulWidget {
  const EvolutionMicroGlyph({
    super.key,
    required this.summary,
    this.passageId,
    this.onTap,
    this.onRetryChronicle,
  });

  final PassageEvolutionSummary summary;
  final String? passageId;
  final VoidCallback? onTap;
  final VoidCallback? onRetryChronicle;

  @override
  State<EvolutionMicroGlyph> createState() => _EvolutionMicroGlyphState();
}

class _EvolutionMicroGlyphState extends State<EvolutionMicroGlyph>
    with SingleTickerProviderStateMixin {
  bool _hovered = false;
  AnimationController? _pulseController;

  void _syncPulseAnimation() {
    final shouldPulse =
        widget.summary.isEvolving && !velaReduceMotion(context);
    if (shouldPulse) {
      _pulseController ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1100),
      );
      if (!_pulseController!.isAnimating) {
        _pulseController!.repeat(reverse: true);
      }
    } else {
      _pulseController?.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulseAnimation();
  }

  @override
  void didUpdateWidget(covariant EvolutionMicroGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.summary.isEvolving != widget.summary.isEvolving) {
      _syncPulseAnimation();
    }
  }

  @override
  void dispose() {
    _pulseController?.dispose();
    super.dispose();
  }

  String get _tooltipText {
    if (widget.summary.isEvolving) {
      return VelaL10n.stage.chronicleEvolving;
    }
    final parts = <String>[];
    if (widget.summary.hasChronicleFailure) {
      final err = widget.summary.chronicleError?.trim();
      parts.add(
        err != null && err.isNotEmpty
            ? '${VelaL10n.stage.chronicleFailed}：$err'
            : VelaL10n.stage.chronicleFailed,
      );
    } else if (widget.summary.needsBackfill) {
      parts.add(VelaL10n.stage.chronicleStale);
    }
    if (widget.summary.worldChangesCount > 0) {
      parts.add(
        VelaL10n.stage.evolutionSummary(widget.summary.worldChangesCount),
      );
    } else if (widget.summary.chronicleStatus == 'done' &&
        !widget.summary.hasChronicleFailure) {
      parts.add(VelaL10n.stage.chronicleDone);
    }
    if (widget.summary.diceRolls.isNotEmpty) {
      parts.add(
        widget.summary.diceRolls.map((d) => d.formulaSummary).join(' · '),
      );
    } else if (widget.summary.toolCallCount > 0) {
      parts.add(VelaL10n.stage.diceAndTools);
    }
    return parts.isEmpty ? VelaL10n.stage.worldUpdated : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.summary.hasActivity) {
      return const SizedBox.shrink();
    }

    final theme = VelaTheme.of(context);
    final isEvolving = widget.summary.isEvolving;
    final hasFailure = widget.summary.hasChronicleFailure;
    final isBackfill = !isEvolving && (widget.summary.needsBackfill || hasFailure);
    final isStaleOnly = isBackfill && !hasFailure;
    final isQuietDone =
        !isEvolving &&
        !isBackfill &&
        widget.summary.worldChangesCount == 0 &&
        widget.summary.toolCallCount == 0 &&
        widget.summary.diceRolls.isEmpty;

    final coreColor = isEvolving
        ? theme.teaGold
        : isBackfill
        ? (hasFailure ? theme.terracotta : theme.loop)
        : theme.teaGold;

    Widget buildDot(double pulse) {
      final haloAlpha = isEvolving
          ? (0.14 + pulse * 0.24)
          : isBackfill
          ? (_hovered ? 0.30 : 0.18)
          : isQuietDone
          ? (_hovered ? 0.22 : 0.10)
          : (_hovered ? 0.28 : 0.16);
      final ringAlpha = isEvolving
          ? (0.38 + pulse * 0.44)
          : isBackfill
          ? (_hovered ? 0.68 : 0.46)
          : isQuietDone
          ? (_hovered ? 0.48 : 0.26)
          : (_hovered ? 0.58 : 0.34);
      final size = isEvolving
          ? (13.0 + pulse * 3.0)
          : (_hovered ? 16.0 : 14.0);
      final dotKey = isEvolving
          ? const Key('vela_evolution_evolving_dot')
          : isBackfill
          ? const Key('vela_evolution_backfill_dot')
          : const Key('vela_evolution_gold_dot');

      return SizedBox(
        width: 24,
        height: 24,
        child: Center(
          child: AnimatedContainer(
            key: dotKey,
            duration: velaDuration(context, VelaMotion.microMs),
            curve: VelaMotion.curve,
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: coreColor.withValues(alpha: haloAlpha),
              border: Border.all(
                color: coreColor.withValues(alpha: ringAlpha),
                width: isStaleOnly || isEvolving ? 1.15 : 0.9,
              ),
            ),
            child: Center(
              child: Container(
                width: isStaleOnly ? 4.5 : 5.5,
                height: isStaleOnly ? 4.5 : 5.5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isStaleOnly
                      ? Colors.transparent
                      : coreColor.withValues(
                          alpha: isEvolving
                              ? (0.65 + pulse * 0.35)
                              : isQuietDone
                              ? (_hovered ? 0.85 : 0.55)
                              : (_hovered ? 1.0 : 0.88),
                        ),
                  border: isStaleOnly
                      ? Border.all(
                          color: coreColor.withValues(
                            alpha: _hovered ? 1.0 : 0.92,
                          ),
                          width: 1.2,
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final dotCore = isEvolving && _pulseController != null
        ? AnimatedBuilder(
            animation: _pulseController!,
            builder: (_, _) => buildDot(_pulseController!.value),
          )
        : buildDot(isEvolving ? 0.5 : 0.0);

    final glyphTap = Tooltip(
      message: _tooltipText,
      child: Semantics(
        button: true,
        label: isEvolving
            ? VelaL10n.stage.chronicleEvolving
            : isBackfill
            ? (hasFailure
                  ? VelaL10n.stage.chronicleFailed
                  : VelaL10n.stage.chronicleStale)
            : widget.summary.worldChangesCount > 0
            ? VelaL10n.stage.evolutionLabel
            : VelaL10n.stage.diceAndTools,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            key: Key(
              widget.passageId != null
                  ? 'vela_evolution_glyph_${widget.passageId}'
                  : 'vela_evolution_glyph',
            ),
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: dotCore,
          ),
        ),
      ),
    );

    final showRetryPill =
        hasFailure && !isEvolving && widget.onRetryChronicle != null;
    if (!showRetryPill) return glyphTap;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        glyphTap,
        const SizedBox(width: 4),
        Tooltip(
          message: widget.summary.chronicleError?.trim().isNotEmpty == true
              ? widget.summary.chronicleError!.trim()
              : VelaL10n.stage.chronicleFailed,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: Key(
                widget.passageId != null
                    ? 'vela_chronicle_retry_pill_${widget.passageId}'
                    : 'vela_chronicle_retry_pill',
              ),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onRetryChronicle,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.terracottaSoft.withValues(
                    alpha: theme.isDark ? 0.45 : 0.72,
                  ),
                  borderRadius: VelaRadius.pillAll,
                  border: Border.all(
                    color: theme.terracotta.withValues(
                      alpha: theme.isDark ? 0.48 : 0.34,
                    ),
                    width: 0.8,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  child: Text(
                    VelaL10n.stage.chronicleFailedRetry,
                    style: VelaTypography.ui(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                      height: 1.25,
                      color: theme.terracotta,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 段落下方内嵌插画卡纯视图模型。
@immutable
class InlineIllustrationData {
  const InlineIllustrationData({
    required this.id,
    this.anchorId,
    this.quote,
    this.candidates = const <LightboxImageItem>[],
    this.activeIndex = 0,
    this.aspectRatio = 16 / 10,
    this.isGenerating = false,
  });

  final String id;
  final String? anchorId;
  final String? quote;
  final List<LightboxImageItem> candidates;
  final int activeIndex;
  final double aspectRatio;
  final bool isGenerating;

  int get safeActiveIndex =>
      candidates.isEmpty ? 0 : activeIndex.clamp(0, candidates.length - 1);

  LightboxImageItem? get activeCandidate =>
      candidates.isEmpty ? null : candidates[safeActiveIndex];
}

/// 正文下方满幅无边框内嵌插画画框：
/// - 左上极简磨砂引文胶囊（点击触发原文 1.2s 茶金脉冲）
/// - 右下等宽数字候选计数（如 `2/4`）
/// - 悬浮磨砂微条（切候选 / 收藏 / 全屏灯箱）
/// - 折叠态 `NsfwFrostedVeil`（零解码护栏），点击直进 `LightboxCurtainView`
class InlineIllustrationCard extends StatefulWidget {
  const InlineIllustrationCard({
    super.key,
    required this.data,
    this.onQuoteTap,
    this.onOpenLightbox,
    this.onOpenWorkshop,
    this.onCandidateChanged,
    this.onToggleFavorite,
  });

  final InlineIllustrationData data;
  final ValueChanged<InlineIllustrationData>? onQuoteTap;
  final void Function(InlineIllustrationData card, int index)? onOpenLightbox;
  final void Function(InlineIllustrationData card, int index)? onOpenWorkshop;
  final ValueChanged<int>? onCandidateChanged;
  final ValueChanged<LightboxImageItem>? onToggleFavorite;

  @override
  State<InlineIllustrationCard> createState() => _InlineIllustrationCardState();
}

class _InlineIllustrationCardState extends State<InlineIllustrationCard> {
  bool _hovered = false;
  late int _localIndex = widget.data.safeActiveIndex;
  final Map<String, bool> _nsfwRevealed = <String, bool>{};

  @override
  void didUpdateWidget(InlineIllustrationCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data.id != widget.data.id ||
        oldWidget.data.activeIndex != widget.data.activeIndex ||
        oldWidget.data.candidates.length != widget.data.candidates.length) {
      _localIndex = widget.data.safeActiveIndex;
    } else if (widget.data.candidates.isNotEmpty) {
      _localIndex = _localIndex.clamp(0, widget.data.candidates.length - 1);
    } else {
      _localIndex = 0;
    }
  }

  void _stepCandidate(int delta) {
    final len = widget.data.candidates.length;
    if (len <= 1) return;
    final next = (_localIndex + delta + len) % len;
    setState(() => _localIndex = next);
    widget.onCandidateChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final candidates = widget.data.candidates;

    if (widget.data.isGenerating || candidates.isEmpty) {
      return VelaShimmerBox(
        key: Key('vela_inline_illus_shimmer_${widget.data.id}'),
        aspectRatio: widget.data.aspectRatio,
        borderRadius: VelaRadius.md,
      );
    }

    final safeIndex = _localIndex.clamp(0, candidates.length - 1);
    final item = candidates[safeIndex];
    final quoteText = (widget.data.quote ?? item.quote ?? '').trim();
    final isFolded = item.isNsfw && !(_nsfwRevealed[item.id] ?? false);

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 460),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: AspectRatio(
            key: Key('vela_inline_illus_${widget.data.id}'),
            aspectRatio: widget.data.aspectRatio,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: VelaRadius.mdAll,
                border: Border.all(
                  color: _hovered ? theme.teaGoldBorder : theme.border,
                ),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: theme.shadowColor,
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: VelaRadius.mdAll,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                NsfwFrostedVeil(
                  folded: isFolded,
                  showRefoldButton: item.isNsfw,
                  borderRadius: VelaRadius.md,
                  onFoldChanged: (folded) =>
                      setState(() => _nsfwRevealed[item.id] = !folded),
                  childBuilder: (_) => MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      key: Key('vela_inline_illus_image_${widget.data.id}'),
                      onTap: () =>
                          widget.onOpenLightbox?.call(widget.data, safeIndex),
                      child: Image(
                        image: item.image,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                ),
                // 左上极简引文胶囊：点击回跳触发原文 1.2s 茶金呼吸脉冲
                if (quoteText.isNotEmpty)
                  Positioned(
                    top: 10,
                    left: 10,
                    right: item.isNsfw && !isFolded ? 96 : 16,
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Tooltip(
                        message: VelaL10n.stage.jumpToQuote,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            key: Key(
                              'vela_inline_illus_quote_${widget.data.id}',
                            ),
                            onTap: () => widget.onQuoteTap?.call(widget.data),
                            child: VelaFrostedBar(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              borderRadius: VelaRadius.pill,
                              blurSigma: 10,
                              backgroundColor: const Color(0xB3141316),
                              borderColor: const Color(0x47DDA958),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  const Icon(
                                    Icons.format_quote_rounded,
                                    size: 13,
                                    color: Color(0xFFDDA958),
                                  ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      quoteText,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: VelaTypography.ui(
                                        fontSize: 11.5,
                                        height: 1.25,
                                        color: const Color(0xFFEFEAE1),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                // 底部磨砂微条（切候选 / 收藏 / 单图工坊 / 灯箱）：常驻轻柔显露，纯触控端无需悬停亦可直达
                if (!isFolded)
                  Positioned(
                    left: 10,
                    right: candidates.length > 1 ? 66 : 10,
                    bottom: 10,
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: AnimatedOpacity(
                        duration: velaDuration(context, VelaMotion.microMs),
                        curve: VelaMotion.curve,
                        opacity: _hovered ? 1.0 : 0.86,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: VelaFrostedBar(
                            key: Key(
                              'vela_inline_illus_toolbar_${widget.data.id}',
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            borderRadius: VelaRadius.pill,
                            blurSigma: 10,
                            backgroundColor: const Color(0xBD141316),
                            borderColor: const Color(0x2EFFFFFF),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                if (candidates.length > 1) ...<Widget>[
                                  _IllusMiniIconButton(
                                    icon: Icons.chevron_left_rounded,
                                    tooltip: VelaL10n.stage.prevCandidate,
                                    onTap: () => _stepCandidate(-1),
                                  ),
                                  _IllusMiniIconButton(
                                    icon: Icons.chevron_right_rounded,
                                    tooltip: VelaL10n.stage.nextCandidate,
                                    onTap: () => _stepCandidate(1),
                                  ),
                                ],
                                if (widget.onToggleFavorite != null)
                                  _IllusMiniIconButton(
                                    icon: item.isStarred
                                        ? Icons.star_rounded
                                        : Icons.star_outline_rounded,
                                    tooltip: item.isStarred
                                        ? VelaL10n.gallery.favorited
                                        : VelaL10n.gallery.favorite,
                                    active: item.isStarred,
                                    onTap: () => widget.onToggleFavorite!(item),
                                  ),
                                if (widget.onOpenWorkshop != null)
                                  _IllusMiniIconButton(
                                    key: Key(
                                      'vela_inline_illus_workshop_${widget.data.id}',
                                    ),
                                    icon: Icons.auto_fix_high_outlined,
                                    tooltip: VelaL10n.stage.imageWorkshop,
                                    onTap: () => widget.onOpenWorkshop!(
                                      widget.data,
                                      safeIndex,
                                    ),
                                  ),
                                _IllusMiniIconButton(
                                  icon: Icons.open_in_full_rounded,
                                  tooltip: VelaL10n.stage.openLightbox,
                                  onTap: () => widget.onOpenLightbox?.call(
                                    widget.data,
                                    safeIndex,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                // 右下角候选计数胶囊（如 2/4）
                if (candidates.length > 1)
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: GestureDetector(
                      key: Key('vela_inline_illus_counter_${widget.data.id}'),
                      onTap: () => _stepCandidate(1),
                      child: VelaFrostedBar(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        borderRadius: VelaRadius.pill,
                        blurSigma: 10,
                        backgroundColor: const Color(0xBF141316),
                        borderColor: const Color(0x47DDA958),
                        child: Text(
                          VelaL10n.gallery.compactCounter(
                            safeIndex + 1,
                            candidates.length,
                          ),
                          style: VelaTypography.tabular(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFFEFEAE1),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
      ),
    );
  }
}

class _IllusMiniIconButton extends StatelessWidget {
  const _IllusMiniIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: VelaRadius.pillAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(
            icon,
            size: 15,
            color: active
                ? const Color(0xFFDDA958)
                : const Color(0xFFEFEAE1),
          ),
        ),
      ),
    );
  }
}

/// 一体化「文学书页 + 轻量气泡」原位舞台段落组件（零模式切换）：
/// - 旁白采用 680–720px 精装书页舒朗排版（17px / 1.82 人文衬线）
/// - 角色对话呈现克制纸面/暗幕轻气泡 + 茶金微边头像与说话人眉标
/// - 玩家发言右对齐暖赤陶微边纸卡
/// - 原位无感切换 `AnnotatableStoryText`（划词/引文脉冲）与 `KaraokeSweepText`（60fps 扫光朗读）
/// - 折叠态「思考过程」轻条 + 满幅无边框 `InlineIllustrationCard` + 极轻悬浮动作条 + 静默 `EvolutionMicroGlyph`
class StoryPassageTile extends StatefulWidget {
  const StoryPassageTile({
    super.key,
    required this.id,
    required this.kind,
    required this.content,
    this.speakerName,
    this.speakerSubtitle,
    this.speakerAvatar,
    this.thinking,
    this.initiallyThinkingExpanded = false,
    this.maxReadingWidth = 700,
    this.useSerif = true,
    this.fontScale = 1.0,
    this.lineHeight = 1.85,
    this.startChar,
    this.endChar,
    this.isLastPassage = false,
    this.annotationMode = false,
    this.savedAnchors = const <StoryAnnotationAnchor>[],
    this.pendingSelections = const <StoryAnnotationAnchor>[],
    this.activeSelectionId,
    this.highlightedAnchorId,
    this.onAddSelection,
    this.onUpdateSelection,
    this.onSelectAnchor,
    this.onBlockedNotice,
    this.isSpeaking = false,
    this.karaokeController,
    this.karaokePosition,
    this.karaokeDuration,
    this.karaokeDiagnostics,
    this.cards = const [],
    this.illustrations = const <InlineIllustrationData>[],
    this.onIllustrationQuoteTap,
    this.onIllustrationOpenLightbox,
    this.onIllustrationOpenWorkshop,
    this.onIllustrationCandidateChanged,
    this.onIllustrationToggleFavorite,
    this.evolution,
    this.onEvolutionTap,
    this.onRetryChronicle,
    this.directorBrief,
    this.finishReason,
    this.onContinueTurn,
    this.onQuickReroll,
    this.onCopy,
    this.onSpeak,
    this.onIllustrate,
    this.onReroll,
    this.onRerollWithGuidance,
    this.rerollDisabled = false,
    this.replyVariantIndex,
    this.replyVariantCount = 0,
    this.replyVariantDisabled = false,
    this.replyVariantSwitching = false,
    this.onPrevReplyVariant,
    this.onNextReplyVariant,
    this.onBranch,
    this.onEdit,
    this.editDisabled = false,
    this.onDelete,
    this.deleteDisabled = false,
    this.actionsExpanded,
    this.onToggleActions,
    this.alwaysShowActions = false,
  });

  final String id;
  final StoryPassageKind kind;
  bool get isUser => kind == StoryPassageKind.player;
  final String content;
  final String? speakerName;
  final String? speakerSubtitle;
  final ImageProvider? speakerAvatar;
  final String? thinking;
  final bool initiallyThinkingExpanded;
  final double maxReadingWidth;
  final bool useSerif;
  final double fontScale, lineHeight;
  final int? startChar, endChar;
  final bool isLastPassage;

  final bool annotationMode;
  final List<StoryAnnotationAnchor> savedAnchors;
  final List<StoryAnnotationAnchor> pendingSelections;
  final String? activeSelectionId;
  final String? highlightedAnchorId;
  final ValueChanged<StoryTextRange>? onAddSelection;
  final void Function(String selectionId, StoryTextRange range)?
  onUpdateSelection;
  final ValueChanged<String>? onSelectAnchor;
  final ValueChanged<String>? onBlockedNotice;

  final bool isSpeaking;
  final KaraokeClockController? karaokeController;
  final Duration? karaokePosition;
  final Duration? karaokeDuration;
  final KaraokeSweepDiagnostics? karaokeDiagnostics;

  final List<PassageCardVm> cards;
  final List<InlineIllustrationData> illustrations;
  final ValueChanged<InlineIllustrationData>? onIllustrationQuoteTap;
  final void Function(InlineIllustrationData card, int index)?
  onIllustrationOpenLightbox;
  final void Function(InlineIllustrationData card, int index)?
  onIllustrationOpenWorkshop;
  final void Function(InlineIllustrationData card, int nextIndex)?
  onIllustrationCandidateChanged;
  final ValueChanged<LightboxImageItem>? onIllustrationToggleFavorite;

  final PassageEvolutionSummary? evolution;
  final VoidCallback? onEvolutionTap;
  final VoidCallback? onRetryChronicle;
  final sdk.DirectorBrief? directorBrief;

  final FinishReasonKind? finishReason;
  final VoidCallback? onContinueTurn;
  final VoidCallback? onQuickReroll;

  final VoidCallback? onCopy;
  final VoidCallback? onSpeak;
  final VoidCallback? onIllustrate;
  final VoidCallback? onReroll;
  final VoidCallback? onRerollWithGuidance;
  final bool rerollDisabled;
  final int? replyVariantIndex;
  final int replyVariantCount;
  final bool replyVariantDisabled;
  final bool replyVariantSwitching;
  final VoidCallback? onPrevReplyVariant;
  final VoidCallback? onNextReplyVariant;
  final VoidCallback? onBranch;
  final VoidCallback? onEdit;
  final bool editDisabled;
  final VoidCallback? onDelete;
  final bool deleteDisabled;
  final bool? actionsExpanded;
  final VoidCallback? onToggleActions;
  final bool alwaysShowActions;

  @override
  State<StoryPassageTile> createState() => _StoryPassageTileState();
}

class _StoryPassageTileState extends State<StoryPassageTile> {
  bool _hovered = false;
  bool _tappedActions = false;
  late bool _thinkingExpanded = widget.initiallyThinkingExpanded;
  String? _localHighlightedAnchorId;
  Timer? _pulseTimer;

  bool get _canShowReroll =>
      widget.isLastPassage && !widget.isUser && widget.onReroll != null;

  bool get _showReplyVariantSwitcher =>
      widget.isLastPassage &&
      !widget.isUser &&
      widget.replyVariantCount > 1 &&
      widget.replyVariantIndex != null;

  bool get _hasAnyAction =>
      widget.onCopy != null ||
      widget.onSpeak != null ||
      widget.onIllustrate != null ||
      _canShowReroll ||
      widget.onBranch != null ||
      widget.onEdit != null ||
      widget.onDelete != null;

  bool get _isExpanded => widget.actionsExpanded ?? _tappedActions;

  bool get _showActions =>
      _hasAnyAction &&
      !widget.annotationMode &&
      (widget.alwaysShowActions || _hovered || _isExpanded);

  void _toggleActions({bool withHaptic = false}) {
    if (withHaptic) {
      VelaHaptics.selection();
    }
    if (widget.onToggleActions != null) {
      widget.onToggleActions!();
    } else {
      setState(() => _tappedActions = !_tappedActions);
    }
  }

  String? get _effectiveHighlightedAnchorId =>
      widget.highlightedAnchorId ?? _localHighlightedAnchorId;

  @override
  void dispose() {
    _pulseTimer?.cancel();
    super.dispose();
  }

  void _handleIllustrationQuoteTap(InlineIllustrationData card) {
    final anchorId = card.anchorId;
    if (anchorId != null && anchorId.isNotEmpty) {
      _pulseTimer?.cancel();
      setState(() => _localHighlightedAnchorId = anchorId);
      _pulseTimer = Timer(
        const Duration(milliseconds: VelaMotion.anchorPulseMs),
        () {
          if (mounted && _localHighlightedAnchorId == anchorId) {
            setState(() => _localHighlightedAnchorId = null);
          }
        },
      );
    }
    widget.onIllustrationQuoteTap?.call(card);
  }

  Widget _buildStoryText(BuildContext context, VelaTheme theme) {
    final style = VelaTypography.reading(
      serif: widget.useSerif,
      scale: widget.fontScale,
      color: theme.ink,
    ).copyWith(height: widget.lineHeight);

    if (widget.isSpeaking && !widget.annotationMode) {
      return KaraokeSweepText(
        key: Key('vela_passage_karaoke_${widget.id}'),
        text: widget.content,
        startChar: widget.startChar,
        endChar: widget.endChar,
        style: style,
        active: true,
        controller: widget.karaokeController,
        position: widget.karaokePosition,
        duration: widget.karaokeDuration,
        diagnostics: widget.karaokeDiagnostics,
      );
    }

    return AnnotatableStoryText(
      key: Key('vela_passage_annotatable_${widget.id}'),
      text: widget.content,
      style: style,
      annotationMode: widget.annotationMode,
      savedAnchors: widget.savedAnchors,
      pendingSelections: widget.pendingSelections,
      activeSelectionId: widget.activeSelectionId,
      highlightedAnchorId: _effectiveHighlightedAnchorId,
      onAddSelection: widget.onAddSelection,
      onUpdateSelection: widget.onUpdateSelection,
      onSelectAnchor: widget.onSelectAnchor,
      onBlockedNotice: widget.onBlockedNotice,
    );
  }

  Widget _buildThinkingStrip(BuildContext context, VelaTheme theme) {
    final thinkingText = widget.thinking?.trim();
    if (thinkingText == null || thinkingText.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: Key('vela_passage_thinking_toggle_${widget.id}'),
              onTap: () =>
                  setState(() => _thinkingExpanded = !_thinkingExpanded),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.surfaceAlt.withValues(
                    alpha: theme.isDark ? 0.55 : 0.65,
                  ),
                  borderRadius: VelaRadius.pillAll,
                  border: Border.all(color: theme.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.auto_awesome_outlined,
                        size: 13,
                        color: theme.teaGold,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        VelaL10n.stage.thinkingTitle,
                        style: VelaTypography.ui(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: theme.inkSoft,
                        ),
                      ),
                      const SizedBox(width: 3),
                      Icon(
                        _thinkingExpanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 15,
                        color: theme.inkFaint,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: velaDuration(context, VelaMotion.microMs),
            curve: VelaMotion.curve,
            alignment: Alignment.topCenter,
            child: _thinkingExpanded
                ? Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Container(
                      key: Key('vela_passage_thinking_body_${widget.id}'),
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      decoration: BoxDecoration(
                        color: theme.surfaceAlt.withValues(
                          alpha: theme.isDark ? 0.36 : 0.45,
                        ),
                        borderRadius: VelaRadius.smAll,
                        border: Border(
                          left: BorderSide(
                            color: theme.teaGoldBorder,
                            width: 2,
                          ),
                        ),
                      ),
                      child: Text(
                        thinkingText,
                        style: VelaTypography.ui(
                          fontSize: 12.5,
                          height: 1.62,
                          color: theme.inkSoft,
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildIllustrations(BuildContext context) {
    if (widget.illustrations.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: List<Widget>.generate(widget.illustrations.length, (i) {
          final card = widget.illustrations[i];
          return Padding(
            padding: EdgeInsets.only(
              bottom: i == widget.illustrations.length - 1 ? 0 : 12,
            ),
            child: InlineIllustrationCard(
              data: card,
              onQuoteTap: _handleIllustrationQuoteTap,
              onOpenLightbox: widget.onIllustrationOpenLightbox,
              onOpenWorkshop: widget.onIllustrationOpenWorkshop,
              onCandidateChanged: widget.onIllustrationCandidateChanged == null
                  ? null
                  : (next) => widget.onIllustrationCandidateChanged!(card, next),
              onToggleFavorite: widget.onIllustrationToggleFavorite,
            ),
          );
        }),
      ),
    );
  }

  Widget _buildActionBar(
    BuildContext context,
    VelaTheme theme, {
    required bool isNarrow,
  }) {
    if (!_hasAnyAction) {
      return const SizedBox.shrink();
    }
    final show = _showActions;
    final alignRight = widget.kind == StoryPassageKind.player;

    return AnimatedSize(
      key: Key('vela_passage_actions_${widget.id}'),
      duration: velaDuration(context, VelaMotion.microMs),
      curve: VelaMotion.curve,
      alignment: alignRight ? Alignment.topRight : Alignment.topLeft,
      child: show
          ? Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Align(
                alignment: alignRight
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.surface.withValues(
                      alpha: theme.isDark ? 0.92 : 0.96,
                    ),
                    borderRadius: VelaRadius.pillAll,
                    border: Border.all(color: theme.border),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: theme.shadowColor,
                        blurRadius: 10,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: VelaRadius.pillAll,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: _buildActionButtons(isNarrow: isNarrow),
                      ),
                    ),
                  ),
                ),
              ),
            )
          : const SizedBox.shrink(),
    );
  }

  List<Widget> _buildActionButtons({required bool isNarrow}) {
    final copyBtn = widget.onCopy == null
        ? null
        : _PassageActionButton(
            key: Key('vela_action_copy_${widget.id}'),
            icon: Icons.copy_rounded,
            label: VelaL10n.common.copy,
            compact: isNarrow,
            onTap: widget.onCopy!,
          );
    final speakBtn = widget.onSpeak == null
        ? null
        : _PassageActionButton(
            key: Key('vela_action_speak_${widget.id}'),
            icon: widget.isSpeaking
                ? Icons.stop_rounded
                : Icons.volume_up_outlined,
            label: widget.isSpeaking
                ? VelaL10n.stage.stopReading
                : VelaL10n.stage.readAloud,
            highlighted: widget.isSpeaking,
            compact: isNarrow,
            onTap: widget.onSpeak!,
          );
    final illustrateBtn = widget.onIllustrate == null
        ? null
        : _PassageActionButton(
            key: Key('vela_action_illustrate_${widget.id}'),
            icon: Icons.brush_outlined,
            label: VelaL10n.stage.illustrate,
            compact: isNarrow,
            onTap: widget.onIllustrate!,
          );
    final rerollBtn = _canShowReroll
        ? _PassageActionButton(
            key: Key('vela_action_reroll_${widget.id}'),
            icon: Icons.refresh_rounded,
            label: VelaL10n.stage.reroll,
            tooltip: widget.onRerollWithGuidance != null
                ? VelaL10n.stage.rerollHint
                : VelaL10n.stage.reroll,
            compact: isNarrow,
            onTap: widget.rerollDisabled ? null : widget.onReroll,
            onLongPress:
                widget.rerollDisabled || widget.onRerollWithGuidance == null
                ? null
                : () {
                    VelaHaptics.selection();
                    widget.onRerollWithGuidance!();
                  },
          )
        : null;
    final rerollGuidedBtn =
        (_canShowReroll && widget.onRerollWithGuidance != null)
        ? _PassageIconActionButton(
            key: Key('vela_action_reroll_guided_${widget.id}'),
            icon: Icons.tune_rounded,
            tooltip: VelaL10n.stage.rerollWithGuidance,
            semanticsLabel: VelaL10n.stage.rerollWithGuidance,
            compact: isNarrow,
            onTap: widget.rerollDisabled ? null : widget.onRerollWithGuidance,
          )
        : null;
    final branchBtn = widget.onBranch == null
        ? null
        : _PassageActionButton(
            key: Key('vela_action_branch_${widget.id}'),
            icon: Icons.call_split_rounded,
            label: VelaL10n.stage.branchWorldline,
            compact: isNarrow,
            onTap: widget.onBranch!,
          );
    final editBtn = widget.onEdit == null
        ? null
        : _PassageActionButton(
            key: Key('vela_action_edit_${widget.id}'),
            icon: Icons.edit_outlined,
            label: VelaL10n.stage.edit,
            compact: isNarrow,
            onTap: widget.editDisabled ? null : widget.onEdit,
          );
    final deleteBtn = widget.onDelete == null
        ? null
        : _PassageActionButton(
            key: Key('vela_action_delete_${widget.id}'),
            icon: Icons.delete_outline_rounded,
            label: VelaL10n.common.delete,
            danger: true,
            compact: isNarrow,
            onTap: widget.deleteDisabled ? null : widget.onDelete,
          );

    // 用户气泡优先把「复制 → 编辑 → 删除 → 分叉」排在最前面，360px 窄屏无需横滑直达。
    final ordered = widget.isUser
        ? <Widget?>[
            copyBtn,
            editBtn,
            deleteBtn,
            branchBtn,
            speakBtn,
            illustrateBtn,
          ]
        : <Widget?>[
            copyBtn,
            speakBtn,
            illustrateBtn,
            rerollBtn,
            rerollGuidedBtn,
            branchBtn,
            editBtn,
            deleteBtn,
          ];
    return ordered.whereType<Widget>().toList(growable: false);
  }

  Widget _buildReplyVariantBar(
    BuildContext context,
    VelaTheme theme, {
    required bool isNarrow,
  }) {
    if (!_showReplyVariantSwitcher) {
      return const SizedBox.shrink();
    }
    final count = widget.replyVariantCount;
    final index = widget.replyVariantIndex!.clamp(0, count - 1);
    final disabled =
        widget.replyVariantDisabled || widget.replyVariantSwitching;
    final canPrev = !disabled && index > 0 && widget.onPrevReplyVariant != null;
    final canNext =
        !disabled && index < count - 1 && widget.onNextReplyVariant != null;
    final leftIndent =
        (!isNarrow && widget.kind == StoryPassageKind.dialogue) ? 52.0 : 0.0;

    return Padding(
      padding: EdgeInsets.only(top: 6, left: leftIndent),
      child: Align(
        alignment: Alignment.centerLeft,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: DecoratedBox(
            key: const Key('vela_reply_variant_switcher'),
            decoration: BoxDecoration(
              color: theme.surfaceAlt.withValues(
                alpha: theme.isDark ? 0.62 : 0.78,
              ),
              borderRadius: VelaRadius.pillAll,
              border: Border.all(
                color: widget.replyVariantSwitching
                    ? theme.teaGoldBorder
                    : theme.border,
                width: 0.9,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _ReplyVariantStepButton(
                    key: const Key('vela_reply_variant_prev'),
                    icon: Icons.chevron_left_rounded,
                    tooltip: VelaL10n.stage.prevReplyVariant,
                    semanticsLabel: VelaL10n.stage.prevReplyVariant,
                    onTap: canPrev ? widget.onPrevReplyVariant : null,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (widget.replyVariantSwitching) ...<Widget>[
                          SizedBox(
                            key: const Key('vela_reply_variant_loading'),
                            width: 10,
                            height: 10,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: theme.teaGold,
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          VelaL10n.gallery.compactCounter(index + 1, count),
                          key: const Key('vela_reply_variant_counter'),
                          style: VelaTypography.tabular(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: disabled ? theme.inkFaint : theme.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _ReplyVariantStepButton(
                    key: const Key('vela_reply_variant_next'),
                    icon: Icons.chevron_right_rounded,
                    tooltip: VelaL10n.stage.nextReplyVariant,
                    semanticsLabel: VelaL10n.stage.nextReplyVariant,
                    onTap: canNext ? widget.onNextReplyVariant : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool get _hasAbnormalFinishReason => switch (widget.finishReason) {
    FinishReasonKind.length ||
    FinishReasonKind.contentFilter ||
    FinishReasonKind.cancelled ||
    FinishReasonKind.other => true,
    FinishReasonKind.stop || FinishReasonKind.toolCalls || null => false,
  };

  List<Widget> _buildFinishReasonChips(BuildContext context, VelaTheme theme) {
    final reason = widget.finishReason;
    if (!_hasAbnormalFinishReason || reason == null) {
      return const <Widget>[];
    }

    final (String label, Color fg, Color bg, Color borderColor) =
        switch (reason) {
          FinishReasonKind.length => (
            '达到输出上限',
            theme.teaGold,
            theme.teaGoldSoft,
            theme.teaGoldBorder,
          ),
          FinishReasonKind.contentFilter => (
            '服务商中途终止了回应',
            theme.terracotta,
            theme.terracottaSoft,
            theme.terracotta.withValues(alpha: theme.isDark ? 0.42 : 0.32),
          ),
          FinishReasonKind.cancelled => (
            '已停止',
            theme.inkSoft,
            theme.surfaceAlt.withValues(alpha: theme.isDark ? 0.55 : 0.72),
            theme.border,
          ),
          FinishReasonKind.other => (
            '非正常结束',
            theme.inkSoft,
            theme.surfaceAlt.withValues(alpha: theme.isDark ? 0.55 : 0.72),
            theme.border,
          ),
          FinishReasonKind.stop || FinishReasonKind.toolCalls => (
            '',
            theme.inkSoft,
            Colors.transparent,
            Colors.transparent,
          ),
        };

    final showContinue =
        reason == FinishReasonKind.length &&
        widget.isLastPassage &&
        widget.onContinueTurn != null;
    final rerollAction = widget.onQuickReroll ?? widget.onReroll;
    final showReroll =
        (reason == FinishReasonKind.cancelled ||
            reason == FinishReasonKind.contentFilter ||
            reason == FinishReasonKind.other) &&
        widget.isLastPassage &&
        !widget.isUser &&
        rerollAction != null &&
        !widget.rerollDisabled;

    return <Widget>[
      DecoratedBox(
        key: Key('vela_finish_reason_${widget.id}'),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: VelaRadius.pillAll,
          border: Border.all(color: borderColor, width: 0.8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          child: Text(
            label,
            style: VelaTypography.ui(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              height: 1.25,
              color: fg,
            ),
          ),
        ),
      ),
      if (showContinue)
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: Key('vela_finish_continue_${widget.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.onContinueTurn,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                VelaL10n.stage.nextTurn,
                style: VelaTypography.ui(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                  color: theme.teaGold,
                ),
              ),
            ),
          ),
        ),
      if (showReroll)
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: Key('vela_finish_reroll_${widget.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: rerollAction,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                VelaL10n.stage.reroll,
                style: VelaTypography.ui(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                  color: theme.teaGold,
                ),
              ),
            ),
          ),
        ),
    ];
  }

  Widget _buildNarrationBody(
    BuildContext context,
    VelaTheme theme,
    bool isNarrow,
    bool hasEvolution,
  ) {
    final finishChips = _buildFinishReasonChips(context, theme);
    final showTopRow =
        finishChips.isNotEmpty || (isNarrow && hasEvolution);
    return Column(
      key: Key('vela_passage_narration_${widget.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (showTopRow)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                if (finishChips.isNotEmpty)
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: finishChips,
                    ),
                  )
                else
                  const Spacer(),
                if (isNarrow && hasEvolution)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: EvolutionMicroGlyph(
                      summary: widget.evolution!,
                      passageId: widget.id,
                      onTap: widget.onEvolutionTap,
                      onRetryChronicle: widget.onRetryChronicle,
                    ),
                  ),
              ],
            ),
          ),
        _buildThinkingStrip(context, theme),
        _buildStoryText(context, theme),
        _buildIllustrations(context),
        if (widget.directorBrief != null)
          DirectorLogStrip(
            passageId: widget.id,
            brief: widget.directorBrief!,
            diceCount: widget.evolution?.diceRolls.length ?? 0,
          ),
      ],
    );
  }

  Widget _buildDialogueBody(
    BuildContext context,
    VelaTheme theme,
    bool isNarrow,
    bool hasEvolution,
  ) {
    final name = (widget.speakerName ?? '').trim();
    final subtitle = (widget.speakerSubtitle ?? '').trim();
    final finishChips = _buildFinishReasonChips(context, theme);

    if (isNarrow) {
      return Column(
        key: Key('vela_passage_dialogue_${widget.id}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                VelaPortraitFrame(
                  name: name.isEmpty ? VelaL10n.brandName : name,
                  image: widget.speakerAvatar,
                  width: 26,
                  height: 26,
                  shape: VelaPortraitShape.square,
                  borderRadius: 7,
                  goldRim: true,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      if (name.isNotEmpty)
                        Text(
                          name,
                          style: VelaTypography.editorialTitle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: theme.ink,
                          ),
                        ),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          style: VelaTypography.ui(
                            fontSize: 11.5,
                            color: theme.inkFaint,
                          ),
                        ),
                      ...finishChips,
                    ],
                  ),
                ),
                if (hasEvolution)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: EvolutionMicroGlyph(
                      summary: widget.evolution!,
                      passageId: widget.id,
                      onTap: widget.onEvolutionTap,
                      onRetryChronicle: widget.onRetryChronicle,
                    ),
                  ),
              ],
            ),
          ),
          _buildThinkingStrip(context, theme),
          DecoratedBox(
            key: Key('vela_passage_dialogue_card_${widget.id}'),
            decoration: BoxDecoration(
              color: theme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: widget.isSpeaking ? theme.teaGoldBorder : theme.border,
                width: widget.isSpeaking ? 1.2 : 1.0,
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: theme.shadowColor,
                  blurRadius: theme.isDark ? 14 : 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
              child: _buildStoryText(context, theme),
            ),
          ),
          _buildIllustrations(context),
          if (widget.directorBrief != null)
            DirectorLogStrip(
              passageId: widget.id,
              brief: widget.directorBrief!,
              diceCount: widget.evolution?.diceRolls.length ?? 0,
            ),
        ],
      );
    }

    const avatarSize = 40.0;
    return Row(
      key: Key('vela_passage_dialogue_${widget.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: VelaPortraitFrame(
            name: name.isEmpty ? VelaL10n.brandName : name,
            image: widget.speakerAvatar,
            width: avatarSize,
            height: avatarSize,
            shape: VelaPortraitShape.square,
            borderRadius: VelaRadius.sm + 2,
            goldRim: true,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (name.isNotEmpty ||
                  subtitle.isNotEmpty ||
                  finishChips.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 2, bottom: 5),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      if (name.isNotEmpty)
                        Text(
                          name,
                          style: VelaTypography.editorialTitle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: theme.ink,
                          ),
                        ),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          style: VelaTypography.ui(
                            fontSize: 11.5,
                            color: theme.inkFaint,
                          ),
                        ),
                      ...finishChips,
                    ],
                  ),
                ),
              _buildThinkingStrip(context, theme),
              DecoratedBox(
                key: Key('vela_passage_dialogue_card_${widget.id}'),
                decoration: BoxDecoration(
                  color: theme.surface,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(6),
                    topRight: Radius.circular(VelaRadius.lg),
                    bottomLeft: Radius.circular(VelaRadius.lg),
                    bottomRight: Radius.circular(VelaRadius.lg),
                  ),
                  border: Border.all(
                    color: widget.isSpeaking
                        ? theme.teaGoldBorder
                        : theme.border,
                    width: widget.isSpeaking ? 1.2 : 1.0,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: theme.shadowColor,
                      blurRadius: theme.isDark ? 16 : 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 13,
                  ),
                  child: _buildStoryText(context, theme),
                ),
              ),
              _buildIllustrations(context),
              if (widget.directorBrief != null)
                DirectorLogStrip(
                  passageId: widget.id,
                  brief: widget.directorBrief!,
                  diceCount: widget.evolution?.diceRolls.length ?? 0,
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPlayerBody(
    BuildContext context,
    VelaTheme theme,
    double maxWidth,
    bool isNarrow,
    bool hasEvolution,
  ) {
    final name = (widget.speakerName ?? '').trim();
    final finishChips = _buildFinishReasonChips(context, theme);
    final bg = Color.alphaBlend(theme.terracottaSoft, theme.surface);
    final rim = theme.terracotta.withValues(alpha: theme.isDark ? 0.42 : 0.30);
    final bubbleFraction = isNarrow ? 0.84 : 0.80;

    return Align(
      key: Key('vela_passage_player_${widget.id}'),
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth * bubbleFraction),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (name.isNotEmpty ||
                finishChips.isNotEmpty ||
                (isNarrow && hasEvolution))
              Padding(
                padding: const EdgeInsets.only(right: 4, bottom: 4),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    if (isNarrow && hasEvolution)
                      EvolutionMicroGlyph(
                        summary: widget.evolution!,
                        passageId: widget.id,
                        onTap: widget.onEvolutionTap,
                        onRetryChronicle: widget.onRetryChronicle,
                      ),
                    ...finishChips,
                    if (name.isNotEmpty)
                      Text(
                        name,
                        style: VelaTypography.ui(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: theme.terracotta,
                        ),
                      ),
                  ],
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: bg,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(VelaRadius.lg),
                  topRight: Radius.circular(6),
                  bottomLeft: Radius.circular(VelaRadius.lg),
                  bottomRight: Radius.circular(VelaRadius.lg),
                ),
                border: Border.all(color: rim),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: theme.shadowColor,
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: isNarrow ? 14 : 16,
                  vertical: 11,
                ),
                child: _buildStoryText(context, theme),
              ),
            ),
            _buildIllustrations(context),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final hasEvolution = widget.evolution?.hasActivity ?? false;

    return LayoutBuilder(
      builder: (context, constraints) {
        final availWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : widget.maxReadingWidth;
        final isNarrow =
            availWidth < 600 || MediaQuery.sizeOf(context).width < 720;
        final horizontalPad = isNarrow
            ? (widget.kind == StoryPassageKind.narration ? 16.0 : 12.0)
            : 16.0;
        final innerWidth = (availWidth - horizontalPad * 2).clamp(
          0.0,
          widget.maxReadingWidth,
        );

        final body = switch (widget.kind) {
          StoryPassageKind.narration => _buildNarrationBody(
            context,
            theme,
            isNarrow,
            hasEvolution,
          ),
          StoryPassageKind.dialogue => _buildDialogueBody(
            context,
            theme,
            isNarrow,
            hasEvolution,
          ),
          StoryPassageKind.player => _buildPlayerBody(
            context,
            theme,
            innerWidth,
            isNarrow,
            hasEvolution,
          ),
        };

        final contentColumn = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            body,
            for (final card in widget.cards)
              _PassageCard(
                key: ValueKey((widget.id, card.pluginId, card.id)),
                card: card,
              ),
            if (_showReplyVariantSwitcher)
              _buildReplyVariantBar(context, theme, isNarrow: isNarrow),
            _buildActionBar(context, theme, isNarrow: isNarrow),
          ],
        );

        Widget passageRow = isNarrow
            ? contentColumn
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(child: contentColumn),
                  if (hasEvolution) ...<Widget>[
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: EvolutionMicroGlyph(
                        summary: widget.evolution!,
                        passageId: widget.id,
                        onTap: widget.onEvolutionTap,
                        onRetryChronicle: widget.onRetryChronicle,
                      ),
                    ),
                  ],
                ],
              );

        if (!widget.annotationMode && _hasAnyAction) {
          passageRow = GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => _toggleActions(),
            onLongPress: () => _toggleActions(withHaptic: true),
            child: passageRow,
          );
        }

        return MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: widget.maxReadingWidth),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: horizontalPad,
                  vertical: 8,
                ),
                child: passageRow,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PassageActionButton extends StatelessWidget {
  const _PassageActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.tooltip,
    this.highlighted = false,
    this.danger = false,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? tooltip;
  final bool highlighted;
  final bool danger;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final enabled = onTap != null;
    final baseFg = danger
        ? theme.terracotta
        : (highlighted ? theme.teaGold : theme.inkSoft);
    final fg = enabled ? baseFg : baseFg.withValues(alpha: 0.4);

    final button = Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: VelaRadius.pillAll,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 6.5 : 8,
            vertical: 5,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 13.5, color: fg),
              SizedBox(width: compact ? 3 : 4),
              Text(
                label,
                style: VelaTypography.ui(
                  fontSize: 11.5,
                  fontWeight: highlighted ? FontWeight.w600 : FontWeight.w500,
                  height: 1.2,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

class _PassageIconActionButton extends StatelessWidget {
  const _PassageIconActionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.semanticsLabel,
    required this.onTap,
    this.compact = false,
  });

  final IconData icon;
  final String tooltip;
  final String semanticsLabel;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final enabled = onTap != null;
    final fg = enabled ? theme.inkSoft : theme.inkSoft.withValues(alpha: 0.4);

    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticsLabel,
      child: Tooltip(
        message: tooltip,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: VelaRadius.pillAll,
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 4.5 : 5.5,
                vertical: 5,
              ),
              child: Icon(icon, size: 13.5, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReplyVariantStepButton extends StatelessWidget {
  const _ReplyVariantStepButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.semanticsLabel,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final String semanticsLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final enabled = onTap != null;
    final fg = enabled
        ? theme.inkSoft
        : theme.inkFaint.withValues(alpha: 0.35);

    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticsLabel,
      child: Tooltip(
        message: tooltip,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: VelaRadius.pillAll,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(icon, size: 15, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

class _PassageCard extends StatefulWidget {
  const _PassageCard({super.key, required this.card});
  final PassageCardVm card;

  @override
  State<_PassageCard> createState() => _PassageCardState();
}

class _PassageCardState extends State<_PassageCard> {
  late bool _expanded = !widget.card.collapsed;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final card = widget.card;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: theme.surfaceAlt.withValues(alpha: 0.6),
        shape: RoundedRectangleBorder(
          borderRadius: VelaRadius.mdAll,
          side: BorderSide(color: theme.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: _expanded,
              child: InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          card.title,
                          style: VelaTypography.ui(
                            fontSize: 13,
                            color: theme.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (card.badge.isNotEmpty)
                        Flexible(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              card.badge,
                              style: VelaTypography.ui(
                                fontSize: 11,
                                color: theme.teaGold,
                              ),
                            ),
                          ),
                        ),
                      Icon(
                        _expanded ? Icons.expand_less : Icons.expand_more,
                        size: 18,
                        color: theme.inkSoft,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_expanded)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: SelectableText(
                  card.body,
                  style: VelaTypography.ui(
                    fontSize: 13,
                    height: 1.6,
                    color: theme.inkSoft,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
