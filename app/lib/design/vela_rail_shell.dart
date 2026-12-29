import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/l10n.dart';
import '../app/theme.dart';
import 'vela_haptics.dart';
import 'vela_sheet.dart';
import 'vela_surface.dart';

/// Velaria 3 域极简稳态顶层导航域：舞台 · 资源库 · 设置。
enum VelaDestination {
  stage,
  library,
  settings,
}

/// 顶层脉冲任务视图模型（纯 Dart，零外部 SDK 依赖）。
/// Velaria 灵动岛活动类型。
enum VelaIslandKind {
  /// 生文 / 工具调用
  generating,

  /// 静默史官 / 记忆归档
  memory,

  /// 生图 / 局部重绘
  image,

  /// 语音合成 / 朗读
  audio,

  /// 云同步 / 备份 / 清理等系统后台任务
  system,
}

@immutable
class VelaRailTaskItem {
  const VelaRailTaskItem({
    required this.id,
    this.sessionId,
    required this.title,
    this.detail,
    this.progress,
    this.isActive = true,
    this.kind = VelaIslandKind.system,
    this.onCancel,
  });

  final String id;
  final String? sessionId;
  final String title;
  final String? detail;

  /// `0.0..1.0`；为 null 时表示不确定进度。
  final double? progress;
  final bool isActive;
  final VelaIslandKind kind;
  final VoidCallback? onCancel;
}

/// Velaria 几何徽标：以纯矢量绘制星盘环与星光。
class VelaEmblem extends StatelessWidget {
  const VelaEmblem({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _VelaEmblemPainter(
          ringColor: theme.teaGold,
          coreColor: theme.terracotta,
        ),
      ),
    );
  }
}

class _VelaEmblemPainter extends CustomPainter {
  const _VelaEmblemPainter({
    required this.ringColor,
    required this.coreColor,
  });

  final Color ringColor;
  final Color coreColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final unit = size.shortestSide / 24.0;

    // 外圈虚线星盘环
    final outerRadius = 9.4 * unit;
    final outerPaint = Paint()
      ..color = ringColor.withValues(alpha: 0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.45 * unit
      ..strokeCap = StrokeCap.round;

    const dashCount = 12;
    const sweep = (math.pi * 2 / dashCount) * 0.52;
    final outerRect = Rect.fromCircle(center: center, radius: outerRadius);
    for (var i = 0; i < dashCount; i++) {
      final startAngle = i * (math.pi * 2 / dashCount);
      canvas.drawArc(outerRect, startAngle, sweep, false, outerPaint);
    }

    // 内圈实线环与弧线
    final innerPaint = Paint()
      ..color = ringColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.55 * unit
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, 5.5 * unit, innerPaint);

    // 四象限刻度线
    void tick(Offset a, Offset b) {
      canvas.drawLine(center + a * unit, center + b * unit, innerPaint);
    }

    tick(const Offset(0, -9.2), const Offset(0, -6.4));
    tick(const Offset(0, 6.4), const Offset(0, 9.2));
    tick(const Offset(-9.2, 0), const Offset(-6.4, 0));
    tick(const Offset(6.4, 0), const Offset(9.2, 0));

    // 中央赤陶星核与两颗茶金星点
    canvas.drawCircle(center, 2.0 * unit, Paint()..color = coreColor);
    canvas.drawCircle(
      center + Offset(5.2 * unit, -4.8 * unit),
      1.25 * unit,
      Paint()..color = ringColor,
    );
    canvas.drawCircle(
      center + Offset(-4.8 * unit, 4.6 * unit),
      1.1 * unit,
      Paint()..color = ringColor.withValues(alpha: 0.85),
    );
  }

  @override
  bool shouldRepaint(_VelaEmblemPainter oldDelegate) =>
      ringColor != oldDelegate.ringColor || coreColor != oldDelegate.coreColor;
}

/// 壳层响应式度量单一真相源：由 `VelaRailShell` 根据窗口总宽统一计算并向下广播，
/// 防止桌面窄窗（如 760–928px）扣减侧栏宽度后，子页面误判为移动端而叠加双重导航入口。
class VelaShellMetrics extends InheritedWidget {
  const VelaShellMetrics({
    super.key,
    required this.isNarrow,
    required this.shellWidth,
    required super.child,
  });

  final bool isNarrow;
  final double shellWidth;

  static VelaShellMetrics? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<VelaShellMetrics>();
  }

  @override
  bool updateShouldNotify(VelaShellMetrics oldWidget) =>
      isNarrow != oldWidget.isNarrow || shellWidth != oldWidget.shellWidth;
}

/// 稳态极简 3 域外壳（舞台 · 资源库 · 设置）：
/// - 桌面端（>= 720px）：纤细可折叠左侧边栏（默认收起 64px / 展开 208px），底角内嵌脉冲任务指示点；
/// - 窄屏（< 720px）：自动平滑切换为居中对称 3-Tab MD3 底栏；进入具体舞台时可自动隐藏底栏。
class VelaRailShell extends StatefulWidget {
  const VelaRailShell({
    super.key,
    required this.destination,
    required this.onDestinationSelected,
    required this.child,
    this.tasks = const <VelaRailTaskItem>[],
    this.initiallyExpanded = false,
    this.narrowBreakpoint = 720,
    this.hideNarrowBottomBar = false,
    this.immersiveActive = false,
    this.onTaskSheetRequested,
    this.footerExtra,
    this.narrowTrailingExtra,
  });

  final VelaDestination destination;
  final ValueChanged<VelaDestination> onDestinationSelected;
  final Widget child;
  final List<VelaRailTaskItem> tasks;
  final bool initiallyExpanded;
  final double narrowBreakpoint;
  final bool hideNarrowBottomBar;
  final bool immersiveActive;
  final VoidCallback? onTaskSheetRequested;
  final Widget? footerExtra;
  final Widget? narrowTrailingExtra;

  static const double collapsedWidth = 64;
  static const double expandedWidth = 208;

  /// 读取壳层统一计算的窄屏状态；无 `VelaRailShell` 祖先时（如覆盖层抽屉或独立单测）回退窗口总宽判定。
  static bool isNarrowOf(
    BuildContext context, {
    double fallbackBreakpoint = 720,
  }) {
    final metrics = VelaShellMetrics.maybeOf(context);
    if (metrics != null) return metrics.isNarrow;
    return MediaQuery.sizeOf(context).width < fallbackBreakpoint;
  }

  static void showTasksSheet(
    BuildContext context,
    List<VelaRailTaskItem> tasks,
  ) {
    final activeCount = tasks.where((t) => t.isActive).length;
    showVelaSideSheet<void>(
      context: context,
      title: VelaL10n.nav.tasksTitle,
      subtitle: activeCount > 0
          ? VelaL10n.nav.activeTasksCount(activeCount)
          : VelaL10n.nav.tasksIdle,
      width: 340,
      builder: (sheetContext) => _VelaTasksSheetBody(tasks: tasks),
    );
  }

  @override
  State<VelaRailShell> createState() => _VelaRailShellState();
}

/// 移动端 AppBar 专用活跃任务脉冲徽标：有活跃任务时优雅浮现，空闲时零占位。
class VelaMobileTaskPulseAction extends StatelessWidget {
  const VelaMobileTaskPulseAction({
    super.key,
    required this.tasks,
    this.onTap,
  });

  final List<VelaRailTaskItem> tasks;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final activeCount = tasks.where((t) => t.isActive).length;
    if (activeCount <= 0) {
      return const SizedBox.shrink();
    }
    final theme = VelaTheme.of(context);
    return _TaskPulseTrigger(
      key: const Key('vela_task_pulse'),
      expanded: false,
      hasActiveTasks: true,
      activeCount: activeCount,
      theme: theme,
      onTap: onTap ?? () => VelaRailShell.showTasksSheet(context, tasks),
    );
  }
}

class _VelaRailShellState extends State<VelaRailShell> {
  late bool _expanded = widget.initiallyExpanded;

  bool get _hasActiveTasks => widget.tasks.any((t) => t.isActive);

  static String _labelFor(VelaDestination dest) => switch (dest) {
    VelaDestination.stage => VelaL10n.nav.stage,
    VelaDestination.library => VelaL10n.nav.library,
    VelaDestination.settings => VelaL10n.nav.settings,
  };

  static IconData _iconFor(VelaDestination dest, bool selected) =>
      switch (dest) {
        VelaDestination.stage =>
          selected ? Icons.auto_stories_rounded : Icons.auto_stories_outlined,
        VelaDestination.library => selected
            ? Icons.collections_bookmark_rounded
            : Icons.collections_bookmark_outlined,
        VelaDestination.settings =>
          selected ? Icons.tune_rounded : Icons.tune_outlined,
      };

  void _openTasksOverlay(BuildContext context) {
    if (widget.onTaskSheetRequested != null) {
      widget.onTaskSheetRequested!();
      return;
    }
    VelaRailShell.showTasksSheet(context, widget.tasks);
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = VelaTheme.of(context);
    final isWorkshopDest = widget.destination == VelaDestination.settings;
    // 始终保持相同的 VelaWorkshopScope 祖先层级，切换 3 域时绝不销毁 IndexedStack 与子页面状态
    final body = VelaWorkshopScope(
      enabled: isWorkshopDest,
      child: widget.child,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < widget.narrowBreakpoint;
        final railWidth = _expanded
            ? VelaRailShell.expandedWidth
            : VelaRailShell.collapsedWidth;
        final railTheme = isWorkshopDest ? baseTheme.toWorkshop() : baseTheme;

        return VelaShellMetrics(
          isNarrow: isNarrow,
          shellWidth: constraints.maxWidth,
          child: Scaffold(
            backgroundColor: widget.immersiveActive ? kImmersiveCanvas : railTheme.canvas,
            bottomNavigationBar: !isNarrow || widget.hideNarrowBottomBar
                ? null
                : _VelaNarrowBottomBar(
                    key: const Key('vela_narrow_bottom_bar'),
                    destination: widget.destination,
                    onSelect: widget.onDestinationSelected,
                  ),
            // 保持页面子树在同一层，切换导航布局时保留各分区的编辑状态。
            body: Row(
              children: <Widget>[
                if (!isNarrow && !widget.immersiveActive)
                  AnimatedContainer(
                  key: const Key('vela_desktop_rail'),
                  duration: velaDuration(context, VelaMotion.drawerMs),
                  curve: VelaMotion.curve,
                  width: railWidth,
                  decoration: BoxDecoration(
                    color: railTheme.surface,
                    border: Border(right: BorderSide(color: railTheme.border)),
                  ),
                  child: SafeArea(
                    right: false,
                    child: ClipRect(
                      child: LayoutBuilder(
                        builder: (context, railConstraints) {
                          final showExpandedLabels =
                              _expanded && railConstraints.maxWidth >= 148;
                          return Column(
                            children: <Widget>[
                              _RailHeader(
                                expanded: showExpandedLabels,
                                theme: railTheme,
                                onToggle: () =>
                                    setState(() => _expanded = !_expanded),
                              ),
                              const SizedBox(height: 8),
                              Expanded(
                                child: ListView(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  children: VelaDestination.values
                                      .map((dest) {
                                        final selected =
                                            dest == widget.destination;
                                        return _RailNavItem(
                                          key: Key('vela_nav_${dest.name}'),
                                          label: _labelFor(dest),
                                          icon: _iconFor(dest, selected),
                                          selected: selected,
                                          expanded: showExpandedLabels,
                                          theme: railTheme,
                                          onTap: () =>
                                              widget.onDestinationSelected(dest),
                                        );
                                      })
                                      .toList(growable: false),
                                ),
                              ),
                              if (widget.footerExtra != null) ...<Widget>[
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  child: widget.footerExtra!,
                                ),
                                const SizedBox(height: 6),
                              ],
                              const VelaHairlineDivider(
                                indent: 12,
                                endIndent: 12,
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  10,
                                  10,
                                  10,
                                  12,
                                ),
                                child: _TaskPulseTrigger(
                                  key: const Key('vela_task_pulse'),
                                  expanded: showExpandedLabels,
                                  hasActiveTasks: _hasActiveTasks,
                                  activeCount: widget.tasks
                                      .where((t) => t.isActive)
                                      .length,
                                  theme: railTheme,
                                  onTap: () => _openTasksOverlay(context),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: SafeArea(
                    top: isNarrow,
                    left: isNarrow,
                    right: isNarrow,
                    bottom: false,
                    child: body,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _RailHeader extends StatelessWidget {
  const _RailHeader({
    required this.expanded,
    required this.theme,
    required this.onToggle,
  });

  final bool expanded;
  final VelaTheme theme;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 14, 10, 6),
      child: Row(
        mainAxisAlignment: expanded
            ? MainAxisAlignment.spaceBetween
            : MainAxisAlignment.center,
        children: <Widget>[
          if (expanded)
            Expanded(
              child: Row(
                children: <Widget>[
                  const SizedBox(width: 4),
                  const VelaEmblem(size: 24),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      VelaL10n.brandName,
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: VelaTypography.editorialTitle(
                        fontSize: 17,
                        color: theme.ink,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Tooltip(
              message: VelaL10n.nav.expandRail,
              child: InkWell(
                key: const Key('vela_rail_toggle'),
                borderRadius: VelaRadius.mdAll,
                onTap: onToggle,
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: VelaEmblem(size: 24),
                ),
              ),
            ),
          if (expanded)
            IconButton(
              key: const Key('vela_rail_toggle'),
              tooltip: VelaL10n.nav.collapseRail,
              onPressed: onToggle,
              icon: Icon(
                Icons.chevron_left_rounded,
                size: 18,
                color: theme.inkSoft,
              ),
              style: IconButton.styleFrom(
                minimumSize: const Size(30, 30),
                padding: EdgeInsets.zero,
              ),
            ),
        ],
      ),
    );
  }
}

class _RailNavItem extends StatefulWidget {
  const _RailNavItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.expanded,
    required this.theme,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool expanded;
  final VelaTheme theme;
  final VoidCallback onTap;

  @override
  State<_RailNavItem> createState() => _RailNavItemState();
}

class _RailNavItemState extends State<_RailNavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final bg = widget.selected
        ? theme.teaGoldSoft
        : (_hovered ? theme.surfaceHover.withValues(alpha: 0.65) : Colors.transparent);
    final fg = widget.selected ? theme.ink : theme.inkSoft;
    final iconColor = widget.selected ? theme.terracotta : theme.inkSoft;

    final item = Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: velaDuration(context, VelaMotion.microMs),
          curve: VelaMotion.curve,
          height: 42,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: VelaRadius.mdAll,
            border: widget.selected
                ? Border.all(color: theme.teaGoldBorder)
                : Border.all(color: Colors.transparent),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: VelaRadius.mdAll,
              onTap: widget.onTap,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: widget.expanded ? 12 : 0,
                ),
                child: Row(
                  mainAxisAlignment: widget.expanded
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(widget.icon, size: 19, color: iconColor),
                    if (widget.expanded) ...<Widget>[
                      const SizedBox(width: 11),
                      Expanded(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VelaTypography.ui(
                            fontSize: 13.5,
                            fontWeight: widget.selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: fg,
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
      ),
    );

    if (!widget.expanded) {
      return Tooltip(message: widget.label, child: item);
    }
    return item;
  }
}

class _VelaNarrowBottomBar extends StatelessWidget {
  const _VelaNarrowBottomBar({
    super.key,
    required this.destination,
    required this.onSelect,
  });

  final VelaDestination destination;
  final ValueChanged<VelaDestination> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final duration = velaDuration(context, VelaMotion.microMs);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.surface,
        border: Border(top: BorderSide(color: theme.border)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: VelaDestination.values.map((dest) {
              final selected = dest == destination;
              final label = _VelaRailShellState._labelFor(dest);
              final icon = _VelaRailShellState._iconFor(dest, selected);
              return Expanded(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: Key('vela_nav_${dest.name}'),
                    onTap: () {
                      if (!selected) VelaHaptics.selection();
                      onSelect(dest);
                    },
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        AnimatedContainer(
                          duration: duration,
                          curve: VelaMotion.curve,
                          width: 64,
                          height: 32,
                          decoration: BoxDecoration(
                            color: selected
                                ? theme.teaGoldSoft
                                : Colors.transparent,
                            borderRadius: VelaRadius.pillAll,
                            border: Border.all(
                              color: selected
                                  ? theme.teaGoldBorder
                                  : Colors.transparent,
                            ),
                          ),
                          child: Center(
                            child: Icon(
                              icon,
                              size: 21,
                              color: selected
                                  ? theme.terracotta
                                  : theme.inkSoft,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VelaTypography.ui(
                            fontSize: 11.5,
                            height: 1.1,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: selected ? theme.ink : theme.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(growable: false),
          ),
        ),
      ),
    );
  }
}

class _TaskPulseTrigger extends StatefulWidget {
  const _TaskPulseTrigger({
    super.key,
    required this.expanded,
    required this.hasActiveTasks,
    required this.activeCount,
    required this.theme,
    required this.onTap,
  });

  final bool expanded;
  final bool hasActiveTasks;
  final int activeCount;
  final VelaTheme theme;
  final VoidCallback onTap;

  @override
  State<_TaskPulseTrigger> createState() => _TaskPulseTriggerState();
}

class _TaskPulseTriggerState extends State<_TaskPulseTrigger>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
  }

  void _syncPulse() {
    final shouldAnimate = widget.hasActiveTasks && !_reducedMotion;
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
  void didUpdateWidget(_TaskPulseTrigger oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hasActiveTasks != widget.hasActiveTasks) {
      _syncPulse();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final dotColor = widget.hasActiveTasks ? theme.teaGold : theme.inkFaint;
    final tooltipText = widget.hasActiveTasks
        ? VelaL10n.nav.activeTasksCount(widget.activeCount)
        : VelaL10n.nav.tasksIdle;
    final animating = widget.hasActiveTasks && !_reducedMotion;

    Widget dot = SizedBox(
      width: 18,
      height: 18,
      child: Center(
        child: animating
            ? AnimatedBuilder(
                animation: _pulseController,
                builder: (context, _) {
                  final v = _pulseController.value;
                  return Stack(
                    alignment: Alignment.center,
                    children: <Widget>[
                      Container(
                        width: 8 + v * 9,
                        height: 8 + v * 9,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: dotColor.withValues(alpha: (1 - v) * 0.35),
                        ),
                      ),
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: dotColor,
                        ),
                      ),
                    ],
                  );
                },
              )
            : Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: dotColor,
                ),
              ),
      ),
    );

    return Tooltip(
      message: tooltipText,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: VelaRadius.mdAll,
          onTap: widget.onTap,
          child: SizedBox(
            height: 38,
            width: widget.expanded ? double.infinity : 40,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.expanded ? 12 : 0,
              ),
              child: Row(
                mainAxisAlignment: widget.expanded
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: <Widget>[
                  dot,
                  if (widget.expanded) ...<Widget>[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        tooltipText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: VelaTypography.tabular(
                          fontSize: 12.5,
                          color: widget.hasActiveTasks
                              ? theme.ink
                              : theme.inkSoft,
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
}

class _VelaTasksSheetBody extends StatelessWidget {
  const _VelaTasksSheetBody({required this.tasks});

  final List<VelaRailTaskItem> tasks;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    if (tasks.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          VelaL10n.nav.noActiveTasks,
          style: VelaTypography.ui(fontSize: 13.5, color: theme.inkSoft),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      shrinkWrap: true,
      itemCount: tasks.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final task = tasks[index];
        return VelaPaperCard(
          padding: const EdgeInsets.all(14),
          borderRadius: VelaRadius.md,
          highlighted: task.isActive,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: task.isActive ? theme.teaGold : theme.success,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      task.title,
                      style: VelaTypography.ui(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: theme.ink,
                      ),
                    ),
                  ),
                  if (task.progress != null)
                    Text(
                      '${(task.progress!.clamp(0.0, 1.0) * 100).round()}%',
                      style: VelaTypography.tabular(
                        fontSize: 12,
                        color: theme.teaGold,
                      ),
                    ),
                ],
              ),
              if (task.detail != null && task.detail!.isNotEmpty) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  task.detail!,
                  style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
                ),
              ],
              if (task.isActive && task.progress != null) ...<Widget>[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: VelaRadius.pillAll,
                  child: LinearProgressIndicator(
                    value: task.progress!.clamp(0.0, 1.0),
                    minHeight: 3,
                    backgroundColor: theme.surfaceAlt,
                    valueColor: AlwaysStoppedAnimation<Color>(theme.teaGold),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
