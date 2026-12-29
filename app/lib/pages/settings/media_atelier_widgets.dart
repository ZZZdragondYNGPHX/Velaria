import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../../design/vela_haptics.dart';

/// 暖沙纸页 × 琥珀茶金视觉色板（高还原 SceneWeave 温和纸感，同时自动适配黑曜石深色工坊）。
@immutable
class AtelierPalette {
  const AtelierPalette({
    required this.paperBg,
    required this.fieldFill,
    required this.fieldBorder,
    required this.trayFill,
    required this.activeTileBg,
    required this.activeTileShadow,
    required this.ink,
    required this.labelInk,
    required this.mutedInk,
    required this.amber,
    required this.amberSoft,
    required this.amberBorder,
    required this.amberCtaBg,
    required this.amberCtaFg,
    required this.pillFill,
    required this.divider,
  });

  final Color paperBg;
  final Color fieldFill;
  final Color fieldBorder;
  final Color trayFill;
  final Color activeTileBg;
  final Color activeTileShadow;
  final Color ink;
  final Color labelInk;
  final Color mutedInk;
  final Color amber;
  final Color amberSoft;
  final Color amberBorder;
  final Color amberCtaBg;
  final Color amberCtaFg;
  final Color pillFill;
  final Color divider;

  static AtelierPalette of(BuildContext context) {
    final theme = VelaTheme.of(context);
    if (theme.isDark) {
      return AtelierPalette(
        paperBg: theme.surface,
        fieldFill: const Color(0xFF1C202D),
        fieldBorder: const Color(0xFF2D3345),
        trayFill: const Color(0xFF191D28),
        activeTileBg: const Color(0xFF272D3F),
        activeTileShadow: const Color(0x40000000),
        ink: theme.ink,
        labelInk: const Color(0xFFC5BEB4),
        mutedInk: theme.inkSoft,
        amber: theme.teaGold,
        amberSoft: theme.teaGoldSoft,
        amberBorder: theme.teaGoldBorder,
        amberCtaBg: const Color(0xFFC28E36),
        amberCtaFg: const Color(0xFF15120C),
        pillFill: const Color(0xFF242938),
        divider: theme.border,
      );
    }
    return const AtelierPalette(
      paperBg: Color(0xFFF6F2E9),
      fieldFill: Color(0xFFEBE4D7),
      fieldBorder: Color(0xFFDAD0BE),
      trayFill: Color(0xFFEAE3D5),
      activeTileBg: Color(0xFFFCFBF7),
      activeTileShadow: Color(0x16292116),
      ink: Color(0xFF241E17),
      labelInk: Color(0xFF4F463B),
      mutedInk: Color(0xFF7D7469),
      amber: Color(0xFF9F6E17),
      amberSoft: Color(0x1FA6752D),
      amberBorder: Color(0x5CA6752D),
      amberCtaBg: Color(0xFF9F6E17),
      amberCtaFg: Color(0xFFFFFDF8),
      pillFill: Color(0xFFE6DEC9),
      divider: Color(0xFFE0D7C7),
    );
  }
}

/// 顶部分栏标签条目（如 `模型方案 (3)` · `提示词预设 (8)` · `画风预设 (4)`）。
class AtelierTabItem {
  const AtelierTabItem({
    required this.id,
    required this.label,
    required this.count,
  });

  final String id;
  final String label;
  final int count;
}

/// 带计数胶囊与琥珀茶金底部指示线的清爽三分栏标签栏。
class AtelierTopTabBar extends StatelessWidget {
  const AtelierTopTabBar({
    super.key,
    required this.tabs,
    required this.activeIndex,
    required this.onChanged,
    this.trailing,
  });

  final List<AtelierTabItem> tabs;
  final int activeIndex;
  final ValueChanged<int> onChanged;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 420;
        final tabStrip = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: List<Widget>.generate(tabs.length, (i) {
              final tab = tabs[i];
              final selected = i == activeIndex;
              return Padding(
                padding: EdgeInsets.only(right: compact ? 12 : 18),
                child: InkWell(
                  key: Key('vela_atelier_tab_${tab.id}'),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(8),
                  ),
                  onTap: () {
                    if (!selected) onChanged(i);
                  },
                  child: Container(
                    padding: EdgeInsets.fromLTRB(
                      compact ? 2 : 4,
                      10,
                      compact ? 2 : 4,
                      10,
                    ),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: selected ? p.amber : Colors.transparent,
                          width: 2.2,
                        ),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          tab.label,
                          style: VelaTypography.ui(
                            fontSize: compact ? 13 : 13.5,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: selected ? p.amber : p.labelInk,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: selected ? p.amberSoft : p.pillFill,
                            borderRadius: VelaRadius.pillAll,
                          ),
                          child: Text(
                            '${tab.count}',
                            style: VelaTypography.tabular(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: selected ? p.amber : p.mutedInk,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        );

        return Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.divider)),
          ),
          child: compact && trailing != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Align(alignment: Alignment.centerRight, child: trailing!),
                    const SizedBox(height: 2),
                    tabStrip,
                  ],
                )
              : Row(
                  children: <Widget>[
                    Expanded(child: tabStrip),
                    if (trailing != null) ...<Widget>[
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: trailing!,
                      ),
                    ],
                  ],
                ),
        );
      },
    );
  }
}

/// 表单字段眉标（左标题 + 右可选快捷操作）。
class AtelierFieldLabel extends StatelessWidget {
  const AtelierFieldLabel({
    super.key,
    required this.label,
    this.trailing,
  });

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: VelaTypography.ui(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: p.labelInk,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// 暖沙柔和凹陷输入框（还原截图里的温暖纸面输入手感与下方小注）。
class AtelierTextField extends StatelessWidget {
  const AtelierTextField({
    super.key,
    this.fieldKey,
    required this.label,
    required this.controller,
    this.hintText,
    this.helperText,
    this.obscureText = false,
    this.maxLines = 1,
    this.minLines = 1,
    this.monospace = false,
    this.keyboardType,
    this.inputFormatters,
    this.trailing,
    this.onChanged,
  });

  final Key? fieldKey;
  final String label;
  final TextEditingController controller;
  final String? hintText;
  final String? helperText;
  final bool obscureText;
  final int maxLines;
  final int minLines;
  final bool monospace;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final Widget? trailing;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        AtelierFieldLabel(label: label, trailing: trailing),
        TextField(
          key: fieldKey,
          controller: controller,
          obscureText: obscureText,
          maxLines: obscureText ? 1 : maxLines,
          minLines: obscureText ? 1 : minLines,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          onChanged: onChanged,
          style: monospace
              ? VelaTypography.mono(fontSize: 12.5, color: p.ink)
              : VelaTypography.ui(fontSize: 14, color: p.ink),
          decoration: InputDecoration(
            filled: true,
            fillColor: p.fieldFill,
            hintText: hintText,
            hintStyle: VelaTypography.ui(fontSize: 13.5, color: p.mutedInk),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: VelaRadius.mdAll,
              borderSide: BorderSide(color: p.fieldBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: VelaRadius.mdAll,
              borderSide: BorderSide(color: p.fieldBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: VelaRadius.mdAll,
              borderSide: BorderSide(color: p.amber, width: 1.4),
            ),
          ),
        ),
        if (helperText != null && helperText!.isNotEmpty) ...<Widget>[
          const SizedBox(height: 5),
          Text(
            helperText!,
            style: VelaTypography.ui(fontSize: 12, color: p.mutedInk),
          ),
        ],
      ],
    );
  }
}

/// 暖沙凹陷下拉选择框（还原 `拼车 ⌄` / `标签型 ⌄` / `NAI V5 Full ⌄` 质感）。
class AtelierDropdownField<T> extends StatelessWidget {
  const AtelierDropdownField({
    super.key,
    this.fieldKey,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.trailing,
    this.helperText,
    this.hintText,
  });

  final Key? fieldKey;
  final String label;
  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;
  final Widget? trailing;
  final String? helperText;
  final String? hintText;

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    final validValue =
        items.any((item) => item.value == value) ? value : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        AtelierFieldLabel(label: label, trailing: trailing),
        Container(
          decoration: BoxDecoration(
            color: p.fieldFill,
            borderRadius: VelaRadius.mdAll,
            border: Border.all(color: p.fieldBorder),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              key: fieldKey,
              value: validValue,
              isExpanded: true,
              dropdownColor: p.activeTileBg,
              borderRadius: VelaRadius.mdAll,
              icon: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 20,
                color: p.mutedInk,
              ),
              hint: hintText == null
                  ? null
                  : Text(
                      hintText!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VelaTypography.ui(
                        fontSize: 13.5,
                        color: p.mutedInk,
                      ),
                    ),
              style: VelaTypography.ui(fontSize: 14, color: p.ink),
              items: items,
              onChanged: onChanged,
            ),
          ),
        ),
        if (helperText != null && helperText!.isNotEmpty) ...<Widget>[
          const SizedBox(height: 5),
          Text(
            helperText!,
            style: VelaTypography.ui(fontSize: 12, color: p.mutedInk),
          ),
        ],
      ],
    );
  }
}

/// 暖沙托盘内的卡片选项条目。
class AtelierCardChoice<T> {
  const AtelierCardChoice({
    required this.value,
    required this.title,
    this.subtitle,
    this.key,
  });

  final T value;
  final String title;
  final String? subtitle;
  final Key? key;
}

/// 暖沙托盘卡片选择器（支持 2×2 画幅网格或自适应多段后端切换，选中项如纸卡浮起并点亮琥珀茶金）。
class AtelierCardTraySelector<T> extends StatelessWidget {
  const AtelierCardTraySelector({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
    this.twoColumnGrid = false,
  });

  final String label;
  final List<AtelierCardChoice<T>> options;
  final T value;
  final ValueChanged<T> onChanged;
  final bool twoColumnGrid;

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    final duration = velaDuration(context, VelaMotion.microMs);

    Widget buildTile(AtelierCardChoice<T> opt, {required bool expand}) {
      final selected = opt.value == value;
      final tile = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: opt.key,
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!selected) onChanged(opt.value);
          },
          child: AnimatedContainer(
            duration: duration,
            curve: VelaMotion.curve,
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? p.activeTileBg : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? p.fieldBorder : Colors.transparent,
              ),
              boxShadow: selected
                  ? <BoxShadow>[
                      BoxShadow(
                        color: p.activeTileShadow,
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: opt.subtitle == null
                ? Text(
                    opt.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? p.amber : p.labelInk,
                    ),
                  )
                : Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text(
                        opt.title,
                        style: VelaTypography.ui(
                          fontSize: 13.5,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected ? p.amber : p.labelInk,
                        ),
                      ),
                      Text(
                        opt.subtitle!,
                        style: VelaTypography.tabular(
                          fontSize: 12,
                          color: p.mutedInk,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      );
      return expand ? Expanded(child: tile) : tile;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        AtelierFieldLabel(label: label),
        Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: p.trayFill,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.fieldBorder),
          ),
          child: twoColumnGrid
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (var i = 0; i < options.length; i += 2) ...<Widget>[
                      if (i > 0) const SizedBox(height: 5),
                      Row(
                        children: <Widget>[
                          buildTile(options[i], expand: true),
                          const SizedBox(width: 5),
                          if (i + 1 < options.length)
                            buildTile(options[i + 1], expand: true)
                          else
                            const Expanded(child: SizedBox.shrink()),
                        ],
                      ),
                    ],
                  ],
                )
              : Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: options
                      .map((opt) => buildTile(opt, expand: false))
                      .toList(growable: false),
                ),
        ),
      ],
    );
  }
}

/// 折叠摘要胶囊（如 `后端高级参数 · 23 步 · CFG 6 · Euler A · Karras · 多角色 ⌄`）。
class AtelierDisclosureCapsule extends StatelessWidget {
  const AtelierDisclosureCapsule({
    super.key,
    this.toggleKey,
    required this.summary,
    this.subtitle,
    required this.expanded,
    required this.onToggle,
    required this.child,
  });

  final Key? toggleKey;
  final String summary;
  final String? subtitle;
  final bool expanded;
  final VoidCallback onToggle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    final hasSubtitle = subtitle != null && subtitle!.trim().isNotEmpty;
    return Material(
      color: p.fieldFill,
      shape: RoundedRectangleBorder(
        borderRadius: VelaRadius.mdAll,
        side: BorderSide(color: p.fieldBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          InkWell(
            key: toggleKey,
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: hasSubtitle
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                summary,
                                style: VelaTypography.ui(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitle!,
                                style: VelaTypography.tabular(
                                  fontSize: 12,
                                  color: p.mutedInk,
                                ),
                              ),
                            ],
                          )
                        : Text(
                            summary,
                            style: VelaTypography.ui(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: p.ink,
                            ),
                          ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 19,
                    color: p.mutedInk,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...<Widget>[
            Divider(height: 1, color: p.divider),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              color: p.paperBg.withValues(alpha: 0.72),
              child: child,
            ),
          ],
        ],
      ),
    );
  }
}

/// 柔和茶金开关行（替代笨重默认 Material SwitchListTile）。
class AtelierSwitchRow extends StatelessWidget {
  const AtelierSwitchRow({
    super.key,
    this.switchKey,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final Key? switchKey;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  title,
                  style: VelaTypography.ui(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: p.ink,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 1),
                  Text(
                    subtitle!,
                    style: VelaTypography.ui(fontSize: 11.5, color: p.mutedInk),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Switch.adaptive(
            key: switchKey,
            value: value,
            activeTrackColor: p.amber,
            onChanged: (v) {
              VelaHaptics.selection();
              onChanged(v);
            },
          ),
        ],
      ),
    );
  }
}

/// 窄屏（< breakpoint）自动纵向堆叠、宽屏等宽横向排布的响应式表单行，杜绝 390px 窄屏挤压溢出。
class AtelierResponsiveRow extends StatelessWidget {
  const AtelierResponsiveRow({
    super.key,
    required this.children,
    this.spacing = 12,
    this.runSpacing = 12,
    this.breakpoint = 440,
  });

  final List<Widget> children;
  final double spacing;
  final double runSpacing;
  final double breakpoint;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < breakpoint) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (var i = 0; i < children.length; i++) ...<Widget>[
                if (i > 0) SizedBox(height: runSpacing),
                children[i],
              ],
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (var i = 0; i < children.length; i++) ...<Widget>[
              if (i > 0) SizedBox(width: spacing),
              Expanded(child: children[i]),
            ],
          ],
        );
      },
    );
  }
}

/// 琥珀茶金主操作按钮（对应截图右下角 `保存方案`）。
class AtelierGoldActionButton extends StatelessWidget {
  const AtelierGoldActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final p = AtelierPalette.of(context);
    final enabled = onPressed != null && !loading;
    return Material(
      color: enabled ? p.amberCtaBg : p.amberCtaBg.withValues(alpha: 0.45),
      borderRadius: VelaRadius.mdAll,
      child: InkWell(
        borderRadius: VelaRadius.mdAll,
        onTap: enabled ? onPressed : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (loading) ...<Widget>[
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: p.amberCtaFg,
                  ),
                ),
                const SizedBox(width: 8),
              ] else if (icon != null) ...<Widget>[
                Icon(icon, size: 16, color: p.amberCtaFg),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: VelaTypography.ui(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: p.amberCtaFg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
