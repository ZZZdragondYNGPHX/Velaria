import 'dart:ui';

import 'package:flutter/material.dart';

import '../app/theme.dart';

/// 精装书页 / 剧幕卡片容器：1px 细边与克制暖影层次。
class VelaPaperCard extends StatefulWidget {
  const VelaPaperCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.margin = EdgeInsets.zero,
    this.borderRadius = VelaRadius.lg,
    this.highlighted = false,
    this.color,
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final double borderRadius;
  final bool highlighted;
  final Color? color;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  State<VelaPaperCard> createState() => _VelaPaperCardState();
}

class _VelaPaperCardState extends State<VelaPaperCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final radius = BorderRadius.circular(widget.borderRadius);
    final baseColor = widget.color ?? theme.surface;
    final interactive = widget.onTap != null || widget.onLongPress != null;
    final effectiveBg = _hovered && interactive
        ? Color.alphaBlend(
            theme.teaGold.withValues(alpha: theme.isDark ? 0.05 : 0.03),
            baseColor,
          )
        : baseColor;
    final borderColor = widget.highlighted
        ? theme.teaGoldBorder
        : (_hovered && interactive ? theme.borderStrong : theme.border);

    Widget content = AnimatedContainer(
      duration: velaDuration(context, VelaMotion.microMs),
      curve: VelaMotion.curve,
      decoration: BoxDecoration(
        color: effectiveBg,
        borderRadius: radius,
        border: Border.all(
          color: borderColor,
          width: widget.highlighted ? 1.2 : 1.0,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: theme.shadowColor,
            blurRadius: theme.isDark ? 20 : 14,
            offset: const Offset(0, 4),
          ),
          if (widget.highlighted)
            BoxShadow(
              color: theme.teaGold.withValues(alpha: theme.isDark ? 0.14 : 0.10),
              blurRadius: 16,
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Material(
          type: MaterialType.transparency,
          child: !interactive
              ? Padding(padding: widget.padding, child: widget.child)
              : InkWell(
                  borderRadius: radius,
                  splashColor: theme.teaGoldSoft,
                  highlightColor: theme.surfaceHover.withValues(alpha: 0.45),
                  onTap: widget.onTap,
                  onLongPress: widget.onLongPress,
                  child: Padding(padding: widget.padding, child: widget.child),
                ),
        ),
      ),
    );

    if (interactive) {
      content = MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: content,
      );
    }

    if (widget.margin != EdgeInsets.zero) {
      return Padding(padding: widget.margin, child: content);
    }
    return content;
  }
}

/// 冷静石膏 / 黑曜石工坊面板：更高信息密度、克制细边与清晰分区。
class VelaWorkshopPanel extends StatelessWidget {
  const VelaWorkshopPanel({
    super.key,
    required this.child,
    this.title,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.all(16),
    this.margin = EdgeInsets.zero,
    this.borderRadius = VelaRadius.md,
  });

  final Widget child;
  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final radius = BorderRadius.circular(borderRadius);
    final hasHeader = title != null || trailing != null;

    Widget panel = Material(
      color: theme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: theme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (hasHeader) ...<Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 14, 11),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (title != null)
                          Text(
                            title!,
                            style: VelaTypography.ui(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: theme.ink,
                            ),
                          ),
                        if (subtitle != null) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            style: VelaTypography.ui(
                              fontSize: 12,
                              color: theme.inkSoft,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) ...<Widget>[
                    const SizedBox(width: 12),
                    trailing!,
                  ],
                ],
              ),
            ),
            const VelaHairlineDivider(),
          ],
          Padding(padding: padding, child: child),
        ],
      ),
    );

    if (margin != EdgeInsets.zero) {
      panel = Padding(padding: margin, child: panel);
    }
    return panel;
  }
}

/// 克制磨砂操作栏：用于悬浮工具条、划词确认胶囊与舞台顶/底栏。
class VelaFrostedBar extends StatelessWidget {
  const VelaFrostedBar({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    this.borderRadius = VelaRadius.lg,
    this.blurSigma = 12,
    this.backgroundColor,
    this.borderColor,
    this.border,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final double blurSigma;
  final Color? backgroundColor;
  final Color? borderColor;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final radius = BorderRadius.circular(borderRadius);
    final bg = backgroundColor ?? theme.frosted;
    final resolvedBorder =
        border ?? Border.all(color: borderColor ?? theme.border);

    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: radius,
            border: resolvedBorder,
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: theme.shadowColor,
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// 比例锁定、支持减动效的慢速流光骨架屏。
class VelaShimmerBox extends StatefulWidget {
  const VelaShimmerBox({
    super.key,
    this.width,
    this.height,
    this.aspectRatio,
    this.borderRadius = VelaRadius.md,
  });

  final double? width;
  final double? height;
  final double? aspectRatio;
  final double borderRadius;

  @override
  State<VelaShimmerBox> createState() => _VelaShimmerBoxState();
}

class _VelaShimmerBoxState extends State<VelaShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = velaReduceMotion(context);
    _reducedMotion = reduced;
    if (reduced) {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      if (_controller.value != 0) {
        _controller.value = 0;
      }
    } else {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final radius = BorderRadius.circular(widget.borderRadius);
    final baseColor = theme.surfaceAlt;
    final highlightColor = theme.isDark
        ? theme.surfaceHover.withValues(alpha: 0.9)
        : theme.surface;

    Widget box;
    if (_reducedMotion) {
      box = DecoratedBox(
        decoration: BoxDecoration(
          color: baseColor,
          borderRadius: radius,
          border: Border.all(color: theme.border),
        ),
      );
    } else {
      box = AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final slide = _controller.value * 2.4 - 1.2;
          return DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(color: theme.border),
              gradient: LinearGradient(
                begin: Alignment(slide - 0.8, -0.2),
                end: Alignment(slide + 0.8, 0.2),
                colors: <Color>[baseColor, highlightColor, baseColor],
                stops: const <double>[0.1, 0.5, 0.9],
              ),
            ),
          );
        },
      );
    }

    if (widget.aspectRatio != null) {
      box = AspectRatio(aspectRatio: widget.aspectRatio!, child: box);
    }
    if (widget.width != null || widget.height != null) {
      box = SizedBox(width: widget.width, height: widget.height, child: box);
    }
    return Semantics(
      label: '加载中',
      excludeSemantics: true,
      child: box,
    );
  }
}

/// 1px 精致细线分割，支持横向 / 纵向与可选中间文字。
class VelaHairlineDivider extends StatelessWidget {
  const VelaHairlineDivider({
    super.key,
    this.axis = Axis.horizontal,
    this.indent = 0,
    this.endIndent = 0,
    this.label,
    this.color,
  });

  final Axis axis;
  final double indent;
  final double endIndent;
  final String? label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final lineColor = color ?? theme.border;

    if (axis == Axis.vertical) {
      return Padding(
        padding: EdgeInsets.only(top: indent, bottom: endIndent),
        child: SizedBox(
          width: 1,
          child: ColoredBox(color: lineColor),
        ),
      );
    }

    if (label != null && label!.isNotEmpty) {
      return Padding(
        padding: EdgeInsets.only(left: indent, right: endIndent),
        child: Row(
          children: <Widget>[
            Expanded(child: Container(height: 1, color: lineColor)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                label!,
                style: VelaTypography.ui(
                  fontSize: 11.5,
                  color: theme.inkFaint,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            Expanded(child: Container(height: 1, color: lineColor)),
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(left: indent, right: endIndent),
      child: SizedBox(
        height: 1,
        width: double.infinity,
        child: ColoredBox(color: lineColor),
      ),
    );
  }
}
