import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/theme.dart';
import 'vela_haptics.dart';
import 'vela_rail_shell.dart';

export 'vela_rail_shell.dart' show VelaIslandKind;

/// 灵动岛单条活动或最近完成记录视图模型。
@immutable
class VelaIslandActivity {
  const VelaIslandActivity({
    required this.id,
    required this.kind,
    required this.title,
    this.detail,
    this.progress,
    this.isActive = true,
    this.onCancel,
  });

  final String id;
  final VelaIslandKind kind;
  final String title;
  final String? detail;

  /// `0.0..1.0`；为 null 表示不确定进度。
  final double? progress;
  final bool isActive;
  final VoidCallback? onCancel;
}

/// 灵动岛完成轻闪提示模型。
@immutable
class VelaIslandNotice {
  const VelaIslandNotice({
    required this.id,
    required this.kind,
    required this.message,
  });

  final String id;
  final VelaIslandKind kind;
  final String message;
}

VelaIslandKind classifyVelaIslandKind(VelaRailTaskItem task) => task.kind;

/// 归类后默认收起胶囊展示的精简标题。
String compactIslandTitleFor(VelaRailTaskItem task, VelaIslandKind kind) {
  final raw = task.title.trim();
  if (raw.isNotEmpty) {
    return switch (kind) {
      VelaIslandKind.generating => raw == '舞台正在演绎' ? '正在演绎…' : raw,
      VelaIslandKind.memory => raw,
      VelaIslandKind.image => raw == '正在生成插画' ? '绘制插画中…' : raw,
      VelaIslandKind.audio => raw,
      VelaIslandKind.system => raw,
    };
  }
  return switch (kind) {
    VelaIslandKind.generating => '正在演绎…',
    VelaIslandKind.memory => '史官归档中…',
    VelaIslandKind.image => '绘制插画中…',
    VelaIslandKind.audio => '合成语音中…',
    VelaIslandKind.system => '后台处理中…',
  };
}

/// Velaria 灵动岛实时运行胶囊：
/// - 空闲且无完成轻闪时返回 `SizedBox.shrink()`（零像素、不拦截顶部点击）；
/// - 运行态居中悬浮于顶部安全区下方 6px，严格单一 `AnimationController` 并尊重 `velaReduceMotion`；
/// - 任务完成时原地切换翠绿 `✓` 轻闪态，自动收回；
/// - 轻点平滑展开紧凑黑曜石详情卡，展示所有活跃任务、最近记录、停止生成与「查看完整运行日志」。
class VelaDynamicIsland extends StatefulWidget {
  const VelaDynamicIsland({
    super.key,
    required this.activities,
    required this.onOpenLogs,
    this.recentRecords = const <VelaIslandActivity>[],
    this.flashNotice,
    this.onShowScrim,
    this.canStopGenerating = false,
    this.onStopGenerating,
  });

  final List<VelaIslandActivity> activities;
  final List<VelaIslandActivity> recentRecords;
  final VelaIslandNotice? flashNotice;
  final bool canStopGenerating;
  final VoidCallback? onStopGenerating;
  final VoidCallback onOpenLogs;

  /// 遮罩移除时调用返回的释放函数，包括任务结束导致的自动收起。
  final VoidCallback Function()? onShowScrim;

  @override
  State<VelaDynamicIsland> createState() => _VelaDynamicIslandState();
}

class _VelaDynamicIslandState extends State<VelaDynamicIsland>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  bool _reducedMotion = false;
  VoidCallback? _releaseScrim;
  bool _expanded = false;

  void _setExpanded(bool expanded) {
    _expanded = expanded;
    _releaseScrim?.call();
    _releaseScrim = expanded ? widget.onShowScrim?.call() : null;
  }

  bool get _hasActive => widget.activities.isNotEmpty;
  bool get _isVisible => _hasActive || widget.flashNotice != null;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
  }

  void _syncPulse() {
    final shouldAnimate = _hasActive && !_reducedMotion;
    if (shouldAnimate) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else {
      if (_pulseController.isAnimating) {
        _pulseController.stop();
      }
      if (_pulseController.value != 0) {
        _pulseController.value = 0;
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = velaReduceMotion(context);
    _syncPulse();
  }

  @override
  void didUpdateWidget(VelaDynamicIsland oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isVisible && _expanded) {
      _setExpanded(false);
    }
    _syncPulse();
  }

  @override
  void dispose() {
    _releaseScrim?.call();
    _pulseController.dispose();
    super.dispose();
  }

  void _collapse() {
    if (!_expanded) return;
    setState(() => _setExpanded(false));
  }

  void _toggleExpanded() {
    if (!_isVisible) return;
    if (!_expanded) {
      VelaHaptics.light();
    }
    setState(() => _setExpanded(!_expanded));
  }

  void _handleOpenLogs() {
    _collapse();
    widget.onOpenLogs();
  }

  Color _accentColorFor(VelaIslandKind kind) => switch (kind) {
    VelaIslandKind.generating => const Color(0xFFE06D44),
    VelaIslandKind.memory => const Color(0xFFDDA958),
    VelaIslandKind.image => const Color(0xFF4DB6AC),
    VelaIslandKind.audio => const Color(0xFFDDA958),
    VelaIslandKind.system => const Color(0xFF63A4E6),
  };

  Widget _buildLeadingGlyph(VelaIslandKind kind, {required bool active}) {
    const successGreen = Color(0xFF4EA67B);
    if (!active) {
      return const Icon(
        Icons.check_circle_rounded,
        size: 15,
        color: successGreen,
      );
    }
    final accent = _accentColorFor(kind);
    final animate = !_reducedMotion;

    Widget buildIconOrDot(double pulse) {
      switch (kind) {
        case VelaIslandKind.generating:
          return SizedBox(
            width: 14,
            height: 14,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Container(
                  width: 7 + pulse * 6,
                  height: 7 + pulse * 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent.withValues(alpha: (1 - pulse) * 0.42),
                  ),
                ),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color.lerp(accent, const Color(0xFFDDA958), pulse),
                  ),
                ),
              ],
            ),
          );
        case VelaIslandKind.memory:
          return Icon(
            Icons.auto_awesome_rounded,
            size: 14.5,
            color: Color.lerp(accent, const Color(0xFFF2C66D), pulse),
          );
        case VelaIslandKind.image:
          return SizedBox(
            width: 15,
            height: 15,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Container(
                  width: 10 + pulse * 5,
                  height: 10 + pulse * 5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent.withValues(alpha: (1 - pulse) * 0.28),
                  ),
                ),
                Icon(Icons.brush_rounded, size: 13.5, color: accent),
              ],
            ),
          );
        case VelaIslandKind.audio:
          return Icon(
            Icons.graphic_eq_rounded,
            size: 15,
            color: Color.lerp(accent, const Color(0xFFF2C66D), pulse),
          );
        case VelaIslandKind.system:
          return SizedBox(
            width: 14,
            height: 14,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Container(
                  width: 7 + pulse * 6,
                  height: 7 + pulse * 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent.withValues(alpha: (1 - pulse) * 0.38),
                  ),
                ),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accent,
                  ),
                ),
              ],
            ),
          );
      }
    }

    if (!animate) {
      return buildIconOrDot(0);
    }
    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, _) => buildIconOrDot(_pulseController.value),
    );
  }

  Widget _buildPill(BuildContext context, VelaTheme theme, double screenWidth) {
    final bgColor = theme.isDark
        ? const Color(0xFF232631)
        : const Color(0xFF17181E);
    final borderColor = const Color(0xFFDDA958).withValues(
      alpha: theme.isDark ? 0.34 : 0.42,
    );
    const inkPrimary = Color(0xFFF5F1E9);
    const goldInk = Color(0xFFDDA958);
    final maxWidth = math.max(140.0, math.min(screenWidth - 40, 290.0));

    final hasActive = _hasActive;
    final primary = hasActive ? widget.activities.first : null;
    final notice = widget.flashNotice;
    final extraCount = hasActive ? widget.activities.length - 1 : 0;

    final label = primary != null
        ? primary.title
        : (notice?.message ?? '');
    final progress = primary?.progress;
    final kind = primary?.kind ?? notice?.kind ?? VelaIslandKind.system;

    return ConstrainedBox(
      key: const ValueKey<String>('vela_dynamic_island_pill_shell'),
      constraints: BoxConstraints(
        minHeight: 33,
        maxHeight: 34,
        maxWidth: maxWidth,
      ),
      child: Material(
        key: const Key('vela_dynamic_island_pill'),
        color: bgColor,
        elevation: 0,
        shape: StadiumBorder(side: BorderSide(color: borderColor, width: 1)),
        clipBehavior: Clip.antiAlias,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: VelaRadius.pillAll,
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: theme.isDark ? 0.42 : 0.24),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: InkWell(
            onTap: _toggleExpanded,
            borderRadius: VelaRadius.pillAll,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _buildLeadingGlyph(kind, active: hasActive),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VelaTypography.ui(
                        fontSize: 12.5,
                        height: 1.2,
                        fontWeight: FontWeight.w500,
                        color: inkPrimary,
                      ),
                    ),
                  ),
                  if (hasActive && progress != null) ...<Widget>[
                    const SizedBox(width: 6),
                    Text(
                      '${(progress.clamp(0.0, 1.0) * 100).round()}%',
                      style: VelaTypography.tabular(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: goldInk,
                      ),
                    ),
                  ],
                  if (extraCount > 0) ...<Widget>[
                    const SizedBox(width: 6),
                    Container(
                      key: const Key('vela_dynamic_island_more_badge'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: goldInk.withValues(alpha: 0.18),
                        borderRadius: VelaRadius.pillAll,
                        border: Border.all(
                          color: goldInk.withValues(alpha: 0.45),
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        '+$extraCount',
                        style: VelaTypography.tabular(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: goldInk,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedCard(
    BuildContext context,
    VelaTheme theme,
    double screenWidth,
  ) {
    final bgColor = theme.isDark
        ? const Color(0xFF20232E)
        : const Color(0xFF17181E);
    final surfaceAlt = theme.isDark
        ? const Color(0xFF2A2E3B)
        : const Color(0xFF22242D);
    final borderColor = const Color(0xFFDDA958).withValues(alpha: 0.38);
    const inkPrimary = Color(0xFFF5F1E9);
    const inkMuted = Color(0xFFA7A198);
    const goldInk = Color(0xFFDDA958);
    const dangerInk = Color(0xFFE06D44);
    final cardWidth = math.max(240.0, math.min(screenWidth - 28, 340.0));

    final recent = widget.recentRecords
        .where((r) => !widget.activities.any((a) => a.id == r.id))
        .take(3)
        .toList(growable: false);

    return ConstrainedBox(
      key: const ValueKey<String>('vela_dynamic_island_expanded_shell'),
      constraints: BoxConstraints(maxWidth: cardWidth, maxHeight: 380),
      child: Material(
        key: const Key('vela_dynamic_island_expanded'),
        color: bgColor,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: borderColor, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.36),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // 顶栏
                Row(
                  children: <Widget>[
                    const Icon(
                      Icons.sensors_rounded,
                      size: 15,
                      color: goldInk,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '实时运行动态',
                        style: VelaTypography.ui(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: inkPrimary,
                        ),
                      ),
                    ),
                    InkWell(
                      key: const Key('vela_dynamic_island_collapse_btn'),
                      onTap: _collapse,
                      borderRadius: VelaRadius.pillAll,
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(
                          Icons.keyboard_arrow_up_rounded,
                          size: 18,
                          color: inkMuted,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // 活跃任务与最近完成列表
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (widget.activities.isEmpty &&
                            widget.flashNotice != null)
                          _ExpandedActivityRow(
                            leading: _buildLeadingGlyph(
                              widget.flashNotice!.kind,
                              active: false,
                            ),
                            title: widget.flashNotice!.message,
                            surfaceColor: surfaceAlt,
                            inkPrimary: inkPrimary,
                            inkMuted: inkMuted,
                            goldInk: goldInk,
                            isActive: false,
                          )
                        else
                          for (var i = 0; i < widget.activities.length; i++) ...<Widget>[
                            if (i > 0) const SizedBox(height: 7),
                            _ExpandedActivityRow(
                              leading: _buildLeadingGlyph(
                                widget.activities[i].kind,
                                active: true,
                              ),
                              title: widget.activities[i].title,
                              onCancel: widget.activities[i].onCancel,
                              detail: widget.activities[i].detail,
                              progress: widget.activities[i].progress,
                              surfaceColor: surfaceAlt,
                              inkPrimary: inkPrimary,
                              inkMuted: inkMuted,
                              goldInk: goldInk,
                              isActive: true,
                            ),
                          ],
                        if (recent.isNotEmpty) ...<Widget>[
                          Padding(
                            padding: const EdgeInsets.only(top: 10, bottom: 6),
                            child: Text(
                              '最近完成',
                              style: VelaTypography.ui(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: inkMuted,
                              ),
                            ),
                          ),
                          for (var i = 0; i < recent.length; i++) ...<Widget>[
                            if (i > 0) const SizedBox(height: 5),
                            _ExpandedActivityRow(
                              leading: _buildLeadingGlyph(
                                recent[i].kind,
                                active: false,
                              ),
                              title: recent[i].title,
                              detail: recent[i].detail,
                              surfaceColor: surfaceAlt.withValues(alpha: 0.65),
                              inkPrimary: inkPrimary.withValues(alpha: 0.86),
                              inkMuted: inkMuted,
                              goldInk: goldInk,
                              isActive: false,
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 10),

                // 底部操作按钮
                Row(
                  children: <Widget>[
                    if (widget.canStopGenerating &&
                        widget.onStopGenerating != null) ...<Widget>[
                      Expanded(
                        child: _IslandActionButton(
                          key: const Key('vela_dynamic_island_stop_gen'),
                          icon: Icons.stop_rounded,
                          label: '停止生成',
                          background: dangerInk.withValues(alpha: 0.16),
                          border: dangerInk.withValues(alpha: 0.45),
                          foreground: dangerInk,
                          onTap: () {
                            VelaHaptics.medium();
                            widget.onStopGenerating?.call();
                            _collapse();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      flex: 2,
                      child: _IslandActionButton(
                        key: const Key('vela_dynamic_island_open_logs'),
                        icon: Icons.terminal_rounded,
                        label: '查看完整运行日志',
                        background: goldInk.withValues(alpha: 0.14),
                        border: goldInk.withValues(alpha: 0.42),
                        foreground: goldInk,
                        onTap: _handleOpenLogs,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_isVisible) {
      return const SizedBox.shrink();
    }
    final theme = VelaTheme.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final duration = velaDuration(context, VelaMotion.drawerMs);

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (_expanded)
          Positioned.fill(
            child: GestureDetector(
              key: const Key('vela_dynamic_island_scrim'),
              behavior: HitTestBehavior.opaque,
              onTap: _collapse,
              child: ColoredBox(
                color: Colors.black.withValues(
                  alpha: theme.isDark ? 0.34 : 0.16,
                ),
              ),
            ),
          ),
        SafeArea(
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: AnimatedPadding(
              duration: duration,
              curve: VelaMotion.curve,
              // 收起胶囊悬停在 56px 顶栏下方 6px，绝不压字截断顶栏标题；展开后上浮覆盖全宽
              padding: EdgeInsets.only(top: _expanded ? 10 : 62),
              child: AnimatedSwitcher(
                duration: velaDuration(context, VelaMotion.fadeThroughMs),
                reverseDuration: velaDuration(
                  context,
                  VelaMotion.fadeThroughReverseMs,
                ),
                switchInCurve: VelaMotion.fadeThroughInCurve,
                switchOutCurve: VelaMotion.fadeThroughOutCurve,
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.topCenter,
                  children: <Widget>[
                    for (final child in previousChildren)
                      IgnorePointer(child: child),
                    ?currentChild,
                  ],
                ),
                transitionBuilder: (child, animation) {
                  if (velaReduceMotion(context)) return child;
                  return VelaMotion.guardTransparentPointer(
                    animation: animation,
                    child: FadeTransition(opacity: animation, child: child),
                  );
                },
                child: _expanded
                    ? _buildExpandedCard(context, theme, screenWidth)
                    : _buildPill(context, theme, screenWidth),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ExpandedActivityRow extends StatelessWidget {
  const _ExpandedActivityRow({
    required this.leading,
    this.onCancel,
    required this.title,
    required this.surfaceColor,
    required this.inkPrimary,
    required this.inkMuted,
    required this.goldInk,
    required this.isActive,
    this.detail,
    this.progress,
  });

  final Widget leading;
  final VoidCallback? onCancel;
  final String title;
  final String? detail;
  final double? progress;
  final Color surfaceColor;
  final Color inkPrimary;
  final Color inkMuted;
  final Color goldInk;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: VelaRadius.mdAll,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              leading,
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: inkPrimary,
                  ),
                ),
              ),
              if (onCancel != null)
                IconButton(
                  tooltip: '取消任务',
                  onPressed: onCancel,
                  icon: Icon(Icons.close_rounded, size: 17, color: inkPrimary),
              ),
              if (isActive && progress != null) ...<Widget>[
                const SizedBox(width: 6),
                Text(
                  '${(progress!.clamp(0.0, 1.0) * 100).round()}%',
                  style: VelaTypography.tabular(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: goldInk,
                  ),
                ),
              ],
            ],
          ),
          if (detail != null && detail!.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 3),
            Padding(
              padding: const EdgeInsets.only(left: 22),
              child: Text(
                detail!.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: VelaTypography.ui(fontSize: 11.5, color: inkMuted),
              ),
            ),
          ],
          if (isActive && progress != null) ...<Widget>[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: VelaRadius.pillAll,
              child: LinearProgressIndicator(
                value: progress!.clamp(0.0, 1.0),
                minHeight: 3,
                backgroundColor: Colors.white.withValues(alpha: 0.08),
                valueColor: AlwaysStoppedAnimation<Color>(goldInk),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _IslandActionButton extends StatelessWidget {
  const _IslandActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.background,
    required this.border,
    required this.foreground,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color background;
  final Color border;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      shape: RoundedRectangleBorder(
        borderRadius: VelaRadius.pillAll,
        side: BorderSide(color: border, width: 0.9),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 14, color: foreground),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
