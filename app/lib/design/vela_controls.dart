import 'package:flutter/material.dart';

import '../app/theme.dart';
import 'vela_haptics.dart';

/// 肖像/封面框形态。
enum VelaPortraitShape {
  /// 精装书封比例与圆角
  bookCover,

  /// 方形肖像框（如角色轻气泡头像）
  square,

  /// 圆形徽章肖像
  circle,
}

/// 带 1px 琥珀茶金微边与光影层次的角色肖像/封面框。
/// 无图片或加载失败时呈现精致的「精装书封 / 篆印首字」排版占位。
class VelaPortraitFrame extends StatelessWidget {
  const VelaPortraitFrame({
    super.key,
    required this.name,
    this.image,
    this.subtitle,
    this.width = 72,
    this.height = 72,
    this.shape = VelaPortraitShape.square,
    this.borderRadius,
    this.goldRim = true,
    this.onTap,
  });

  final String name;
  final ImageProvider? image;
  final String? subtitle;
  final double width;
  final double height;
  final VelaPortraitShape shape;
  final double? borderRadius;
  final bool goldRim;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final effectiveRadius = switch (shape) {
      VelaPortraitShape.circle => VelaRadius.pill,
      VelaPortraitShape.square => borderRadius ?? VelaRadius.md,
      VelaPortraitShape.bookCover => borderRadius ?? VelaRadius.md,
    };
    final radius = BorderRadius.circular(effectiveRadius);
    final rimColor = goldRim ? theme.teaGoldBorder : theme.border;

    Widget content = image != null
        ? Image(
            image: image!,
            width: width,
            height: height,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => _EditorialCoverPlaceholder(
              name: name,
              subtitle: subtitle,
              width: width,
              height: height,
              shape: shape,
            ),
          )
        : _EditorialCoverPlaceholder(
            name: name,
            subtitle: subtitle,
            width: width,
            height: height,
            shape: shape,
          );

    Widget frame = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: shape == VelaPortraitShape.circle ? null : radius,
        shape: shape == VelaPortraitShape.circle
            ? BoxShape.circle
            : BoxShape.rectangle,
        border: Border.all(color: rimColor, width: 1.0),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: theme.shadowColor,
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
          if (goldRim)
            BoxShadow(
              color: theme.teaGold.withValues(alpha: theme.isDark ? 0.16 : 0.12),
              blurRadius: 8,
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape == VelaPortraitShape.circle
            ? VelaRadius.pillAll
            : BorderRadius.circular((effectiveRadius - 1).clamp(0, 999)),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            content,
            // 极克制的顶部光学微高光，增强精装质感
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      Colors.white.withValues(alpha: theme.isDark ? 0.08 : 0.16),
                      Colors.transparent,
                      Colors.black.withValues(alpha: theme.isDark ? 0.18 : 0.05),
                    ],
                    stops: const <double>[0.0, 0.28, 1.0],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (onTap != null) {
      frame = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(onTap: onTap, child: frame),
      );
    }

    return Semantics(
      image: true,
      label: name.trim().isEmpty ? '肖像' : name,
      child: frame,
    );
  }
}

class _EditorialCoverPlaceholder extends StatelessWidget {
  const _EditorialCoverPlaceholder({
    required this.name,
    required this.subtitle,
    required this.width,
    required this.height,
    required this.shape,
  });

  final String name;
  final String? subtitle;
  final double width;
  final double height;
  final VelaPortraitShape shape;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final trimmed = name.trim();
    final initial = trimmed.isEmpty
        ? '幕'
        : trimmed.characters.first.toUpperCase();

    // 按角色名稳定映射矿物色相，给每位角色独特的精装书封气质
    final hash = trimmed.codeUnits.fold<int>(17, (acc, c) => acc * 31 + c);
    final pigments = <Color>[
      theme.entity,
      theme.event,
      theme.teaGold,
      theme.rift,
      theme.terracotta,
    ];
    final pigment = pigments[hash.abs() % pigments.length];
    final bgStart = Color.alphaBlend(
      pigment.withValues(alpha: theme.isDark ? 0.24 : 0.13),
      theme.surfaceAlt,
    );
    final bgEnd = Color.alphaBlend(
      pigment.withValues(alpha: theme.isDark ? 0.10 : 0.05),
      theme.surface,
    );
    final isTallBook =
        shape == VelaPortraitShape.bookCover && height >= 110 && width >= 84;
    final isMicro = width < 40 || height < 40;
    final glyphSize = isMicro
        ? (width * 0.44).clamp(11.0, 16.0)
        : (width * (isTallBook ? 0.34 : 0.40)).clamp(16.0, 44.0);

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[bgStart, bgEnd],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // 精装书脊线与双层细框装饰
          if (shape != VelaPortraitShape.circle && !isMicro)
            Padding(
              padding: EdgeInsets.all(width >= 80 ? 6 : 4),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(
                    width >= 80 ? VelaRadius.sm - 2 : 4,
                  ),
                  border: Border.all(
                    color: pigment.withValues(alpha: theme.isDark ? 0.34 : 0.28),
                    width: 0.8,
                  ),
                ),
              ),
            ),
          if (isTallBook)
            Positioned(
              left: 11,
              top: 6,
              bottom: 6,
              child: Container(
                width: 1,
                color: pigment.withValues(alpha: 0.24),
              ),
            ),
          // 居中篆印首字徽章
          Center(
            child: isMicro
                ? Text(
                    initial,
                    style: VelaTypography.editorialTitle(
                      fontSize: glyphSize,
                      fontWeight: FontWeight.w600,
                      color: theme.ink,
                    ).copyWith(height: 1.0),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: glyphSize * 0.26,
                          vertical: glyphSize * 0.10,
                        ),
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: theme.teaGoldBorder.withValues(alpha: 0.72),
                            width: 0.9,
                          ),
                          borderRadius: BorderRadius.circular(4),
                          color: theme.surface.withValues(
                            alpha: theme.isDark ? 0.32 : 0.52,
                          ),
                        ),
                        child: Text(
                          initial,
                          style: VelaTypography.editorialTitle(
                            fontSize: glyphSize,
                            fontWeight: FontWeight.w600,
                            color: theme.ink,
                          ),
                        ),
                      ),
                      if (isTallBook && trimmed.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 10),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Text(
                            trimmed,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: VelaTypography.ui(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: theme.inkSoft,
                            ),
                          ),
                        ),
                        if (subtitle != null &&
                            subtitle!.trim().isNotEmpty) ...<Widget>[
                          const SizedBox(height: 2),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Text(
                              subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: VelaTypography.ui(
                                fontSize: 10.5,
                                color: theme.inkFaint,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// 胶囊按钮风格。
enum VelaButtonVariant { primary, gold, secondary, ghost, danger }

/// 胶囊按钮尺寸。
enum VelaButtonSize { sm, md, lg }

/// 统一胶囊按钮：赤陶丝绒主按钮 / 琥珀茶金点睛按钮 / 细边次按钮 / 幽灵按钮。
class VelaPillButton extends StatefulWidget {
  const VelaPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.trailingIcon,
    this.variant = VelaButtonVariant.secondary,
    this.size = VelaButtonSize.md,
    this.loading = false,
    this.tooltip,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final IconData? trailingIcon;
  final VelaButtonVariant variant;
  final VelaButtonSize size;
  final bool loading;
  final String? tooltip;

  @override
  State<VelaPillButton> createState() => _VelaPillButtonState();
}

class _VelaPillButtonState extends State<VelaPillButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final enabled = widget.onPressed != null && !widget.loading;

    final (bg, fg, borderColor) = switch (widget.variant) {
      VelaButtonVariant.primary => (
        theme.terracotta,
        theme.terracottaInk,
        Colors.transparent,
      ),
      VelaButtonVariant.gold => (
        theme.teaGoldSoft,
        theme.teaGold,
        theme.teaGoldBorder,
      ),
      VelaButtonVariant.secondary => (
        theme.surface,
        theme.ink,
        theme.border,
      ),
      VelaButtonVariant.ghost => (
        Colors.transparent,
        theme.inkSoft,
        Colors.transparent,
      ),
      VelaButtonVariant.danger => (
        theme.danger.withValues(alpha: theme.isDark ? 0.18 : 0.10),
        theme.danger,
        theme.danger.withValues(alpha: 0.35),
      ),
    };

    final (hPad, vPad, fontSize, iconSize) = switch (widget.size) {
      VelaButtonSize.sm => (12.0, 6.0, 12.5, 14.0),
      VelaButtonSize.md => (16.0, 9.0, 13.5, 16.0),
      VelaButtonSize.lg => (20.0, 11.0, 14.5, 18.0),
    };

    final effectiveBg = !enabled
        ? bg.withValues(alpha: bg.a * 0.45)
        : (_hovered
              ? Color.alphaBlend(
                  (widget.variant == VelaButtonVariant.primary
                          ? Colors.white
                          : theme.ink)
                      .withValues(alpha: theme.isDark ? 0.08 : 0.05),
                  bg,
                )
              : bg);
    final effectiveFg = enabled ? fg : fg.withValues(alpha: 0.45);

    Widget button = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: velaDuration(context, VelaMotion.microMs),
        curve: VelaMotion.curve,
        decoration: BoxDecoration(
          color: effectiveBg,
          borderRadius: VelaRadius.pillAll,
          border: borderColor == Colors.transparent
              ? null
              : Border.all(
                  color: enabled
                      ? borderColor
                      : borderColor.withValues(alpha: 0.4),
                ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: VelaRadius.pillAll,
            onTap: enabled ? widget.onPressed : null,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  if (widget.loading) ...<Widget>[
                    SizedBox(
                      width: iconSize,
                      height: iconSize,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: effectiveFg,
                      ),
                    ),
                    const SizedBox(width: 7),
                  ] else if (widget.icon != null) ...<Widget>[
                    Icon(widget.icon, size: iconSize, color: effectiveFg),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VelaTypography.ui(
                        fontSize: fontSize,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                        color: effectiveFg,
                      ),
                    ),
                  ),
                  if (widget.trailingIcon != null) ...<Widget>[
                    const SizedBox(width: 5),
                    Icon(
                      widget.trailingIcon,
                      size: iconSize,
                      color: effectiveFg,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }
    return Semantics(button: true, enabled: enabled, child: button);
  }
}

/// 分段选项条目。
class VelaSegmentOption<T> {
  const VelaSegmentOption({
    required this.value,
    required this.label,
    this.icon,
  });

  final T value;
  final String label;
  final IconData? icon;
}

/// 胶囊分段切换器。
class VelaSegmentedSwitch<T> extends StatelessWidget {
  const VelaSegmentedSwitch({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.compact = false,
  });

  final List<VelaSegmentOption<T>> options;
  final T value;
  final ValueChanged<T> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final duration = velaDuration(context, VelaMotion.microMs);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.surfaceAlt,
        borderRadius: VelaRadius.pillAll,
        border: Border.all(color: theme.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: options.map((opt) {
            final selected = opt.value == value;
            return Semantics(
              button: true,
              selected: selected,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (!selected) {
                    VelaHaptics.selection();
                    onChanged(opt.value);
                  }
                },
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: AnimatedContainer(
                    duration: duration,
                    curve: VelaMotion.curve,
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 10 : 13,
                      vertical: compact ? 5 : 6.5,
                    ),
                    decoration: BoxDecoration(
                      color: selected ? theme.surface : Colors.transparent,
                      borderRadius: VelaRadius.pillAll,
                      border: selected
                          ? Border.all(color: theme.teaGoldBorder)
                          : Border.all(color: Colors.transparent),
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
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (opt.icon != null) ...<Widget>[
                          Icon(
                            opt.icon,
                            size: compact ? 13 : 14,
                            color: selected ? theme.teaGold : theme.inkSoft,
                          ),
                          const SizedBox(width: 5),
                        ],
                        Text(
                          opt.label,
                          style: VelaTypography.ui(
                            fontSize: compact ? 12 : 12.5,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            height: 1.2,
                            color: selected ? theme.ink : theme.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(growable: false),
        ),
      ),
    );
  }
}

/// 语义徽标色系（与星盘矿物语义色一致）。
enum VelaBadgeTone {
  neutral,
  terracotta,
  gold,
  entity,
  event,
  loop,
  rift,
  success,
  danger,
}

/// 精致语义微标，数字自动启用等宽排版。
class VelaStatusBadge extends StatelessWidget {
  const VelaStatusBadge({
    super.key,
    required this.label,
    this.tone = VelaBadgeTone.neutral,
    this.icon,
    this.dot = false,
  });

  final String label;
  final VelaBadgeTone tone;
  final IconData? icon;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final color = switch (tone) {
      VelaBadgeTone.neutral => theme.inkSoft,
      VelaBadgeTone.terracotta => theme.terracotta,
      VelaBadgeTone.gold => theme.teaGold,
      VelaBadgeTone.entity => theme.entity,
      VelaBadgeTone.event => theme.event,
      VelaBadgeTone.loop => theme.loop,
      VelaBadgeTone.rift => theme.rift,
      VelaBadgeTone.success => theme.success,
      VelaBadgeTone.danger => theme.danger,
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: theme.isDark ? 0.16 : 0.10),
        borderRadius: VelaRadius.pillAll,
        border: Border.all(
          color: color.withValues(alpha: theme.isDark ? 0.38 : 0.28),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (dot) ...<Widget>[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 5),
            ] else if (icon != null) ...<Widget>[
              Icon(icon, size: 12, color: color),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: VelaTypography.tabular(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 安静的书页空态组件。
class VelaEmptyState extends StatelessWidget {
  const VelaEmptyState({
    super.key,
    required this.title,
    this.description,
    this.icon = Icons.auto_stories_outlined,
    this.action,
  });

  final String title;
  final String? description;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: theme.teaGoldSoft,
                  borderRadius: VelaRadius.mdAll,
                  border: Border.all(color: theme.teaGoldBorder),
                ),
                child: Icon(icon, size: 22, color: theme.teaGold),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: VelaTypography.editorialTitle(
                  fontSize: 16.5,
                  color: theme.ink,
                ),
              ),
              if (description != null && description!.isNotEmpty) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  description!,
                  textAlign: TextAlign.center,
                  style: VelaTypography.ui(
                    fontSize: 13,
                    height: 1.55,
                    color: theme.inkSoft,
                  ),
                ),
              ],
              if (action != null) ...<Widget>[
                const SizedBox(height: 16),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 章节 / 分区标题栏。
class VelaSectionTitle extends StatelessWidget {
  const VelaSectionTitle({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.count,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final int? count;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        if (icon != null) ...<Widget>[
          Icon(icon, size: 16, color: theme.teaGold),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VelaTypography.editorialTitle(
                        fontSize: 15.5,
                        color: theme.ink,
                      ),
                    ),
                  ),
                  if (count != null) ...<Widget>[
                    const SizedBox(width: 8),
                    VelaStatusBadge(
                      label: '$count',
                      tone: VelaBadgeTone.neutral,
                    ),
                  ],
                ],
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(fontSize: 12, color: theme.inkSoft),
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
    );
  }
}
