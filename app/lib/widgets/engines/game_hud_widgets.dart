import 'package:flutter/material.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/vela_controls.dart';
import '../../design/vela_surface.dart';

/// 玩法轨道条目类型。
enum TrackerKind {
  /// 数值进度条（如生命、好感、理智、金钱）
  numeric,

  /// 文本状态卡（如当前伤势、所处地点、天气）
  text,
}

/// A 层原生玩法轨道纯视图模型（零外部 SDK 依赖）。
@immutable
class TrackerItemData {
  const TrackerItemData.numeric({
    required this.id,
    required this.label,
    required this.value,
    this.min = 0,
    this.max = 100,
    this.unit,
    this.delta,
    this.tone = VelaBadgeTone.gold,
    this.icon,
  }) : kind = TrackerKind.numeric,
       textValue = null,
       deltaLabel = null;

  const TrackerItemData.text({
    required this.id,
    required this.label,
    required String this.textValue,
    this.deltaLabel,
    this.tone = VelaBadgeTone.entity,
    this.icon,
  }) : kind = TrackerKind.text,
       value = 0,
       min = 0,
       max = 0,
       unit = null,
       delta = null;

  final String id;
  final String label;
  final TrackerKind kind;
  final double value;
  final double min;
  final double max;
  final String? unit;
  final double? delta;
  final String? textValue;
  final String? deltaLabel;
  final VelaBadgeTone tone;
  final IconData? icon;

  double get normalizedProgress {
    if (kind != TrackerKind.numeric) return 0;
    final span = max - min;
    if (span <= 0) return 0;
    return ((value - min) / span).clamp(0.0, 1.0);
  }

  static String formatNumber(double n) {
    final rounded = n.roundToDouble();
    if ((n - rounded).abs() < 1e-6) {
      return rounded.toInt().toString();
    }
    return n.toStringAsFixed(1);
  }

  String get formattedNumericSummary {
    final currentStr = formatNumber(value);
    final suffix = unit != null && unit!.isNotEmpty ? ' $unit' : '';
    if (max <= min) {
      return '$currentStr$suffix';
    }
    final maxStr = formatNumber(max);
    return '$currentStr / $maxStr$suffix';
  }

  String? get formattedDelta {
    if (kind == TrackerKind.text) {
      final trimmed = deltaLabel?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    }
    final d = delta;
    if (d == null || d.abs() < 1e-6) return null;
    final prefix = d > 0 ? '+' : '';
    return '$prefix${formatNumber(d)}';
  }

  bool get isPositiveDelta => delta != null && delta! > 1e-6;
  bool get isNegativeDelta => delta != null && delta! < -1e-6;
}

Color _toneColor(VelaTheme theme, VelaBadgeTone tone) => switch (tone) {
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

/// 单条精致玩法轨道卡片（数值进度条 / 文本状态卡 + 等宽数字 + 增减浮动微标）。
class TrackerBarCard extends StatelessWidget {
  const TrackerBarCard({
    super.key,
    required this.item,
    this.compact = false,
    this.onTap,
  });

  final TrackerItemData item;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final accent = _toneColor(theme, item.tone);
    final deltaText = item.formattedDelta;
    final deltaColor = item.isPositiveDelta
        ? theme.success
        : (item.isNegativeDelta ? theme.danger : theme.teaGold);

    return VelaPaperCard(
      key: Key('vela_tracker_card_${item.id}'),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 11 : 13,
        vertical: compact ? 9 : 11,
      ),
      borderRadius: VelaRadius.md,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              if (item.icon != null) ...<Widget>[
                Icon(item.icon, size: compact ? 13 : 14, color: accent),
                const SizedBox(width: 5),
              ] else ...<Widget>[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: VelaTypography.ui(
                    fontSize: compact ? 11.5 : 12.5,
                    fontWeight: FontWeight.w500,
                    color: theme.inkSoft,
                  ),
                ),
              ),
              if (deltaText != null) ...<Widget>[
                const SizedBox(width: 6),
                Container(
                  key: Key('vela_tracker_delta_${item.id}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: deltaColor.withValues(
                      alpha: theme.isDark ? 0.20 : 0.12,
                    ),
                    borderRadius: VelaRadius.pillAll,
                    border: Border.all(
                      color: deltaColor.withValues(alpha: 0.36),
                    ),
                  ),
                  child: Text(
                    deltaText,
                    style: VelaTypography.tabular(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: deltaColor,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          if (item.kind == TrackerKind.numeric) ...<Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    item.formattedNumericSummary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.tabular(
                      fontSize: compact ? 12.5 : 13.5,
                      fontWeight: FontWeight.w600,
                      color: theme.ink,
                    ),
                  ),
                ),
              ],
            ),
            if (item.max > item.min) ...<Widget>[
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: VelaRadius.pillAll,
                child: SizedBox(
                  height: compact ? 5 : 6,
                  child: ColoredBox(
                    color: theme.surfaceAlt,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(end: item.normalizedProgress),
                      duration: velaDuration(context, VelaMotion.drawerMs),
                      curve: VelaMotion.curve,
                      builder: (context, progress, _) {
                        return FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: progress.clamp(0.0, 1.0),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: VelaRadius.pillAll,
                              gradient: LinearGradient(
                                colors: <Color>[
                                  accent.withValues(alpha: 0.85),
                                  accent,
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ] else ...<Widget>[
            Text(
              item.textValue ?? '—',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: VelaTypography.ui(
                fontSize: compact ? 12.5 : 13.5,
                fontWeight: FontWeight.w600,
                height: 1.35,
                color: theme.ink,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 顶部/侧栏声明式玩法轨道条；纯文学卡传入空列表时完全隐身零干扰。
class TrackerHudStrip extends StatelessWidget {
  const TrackerHudStrip({
    super.key,
    required this.trackers,
    this.scrollable = true,
    this.gridColumns,
    this.compact = false,
    this.cardWidth = 176,
    this.padding = EdgeInsets.zero,
    this.onTrackerTap,
  });

  final List<TrackerItemData> trackers;
  final bool scrollable;
  final int? gridColumns;
  final bool compact;
  final double cardWidth;
  final EdgeInsetsGeometry padding;
  final ValueChanged<TrackerItemData>? onTrackerTap;

  @override
  Widget build(BuildContext context) {
    if (trackers.isEmpty) {
      return const SizedBox.shrink();
    }

    final cols = gridColumns;
    if (cols != null && cols > 1) {
      return Padding(
        key: const Key('vela_tracker_hud_strip'),
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (var i = 0; i < trackers.length; i += cols) ...<Widget>[
              if (i > 0) const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  for (var j = 0; j < cols; j++) ...<Widget>[
                    if (j > 0) const SizedBox(width: 10),
                    if (i + j < trackers.length)
                      Expanded(
                        child: TrackerBarCard(
                          item: trackers[i + j],
                          compact: compact,
                          onTap: onTrackerTap == null
                              ? null
                              : () => onTrackerTap!(trackers[i + j]),
                        ),
                      )
                    else
                      const Expanded(child: SizedBox.shrink()),
                  ],
                ],
              ),
            ],
          ],
        ),
      );
    }

    if (scrollable) {
      return SingleChildScrollView(
        key: const Key('vela_tracker_hud_strip'),
        scrollDirection: Axis.horizontal,
        padding: padding,
        child: Row(
          children: List<Widget>.generate(trackers.length, (i) {
            final item = trackers[i];
            return Padding(
              padding: EdgeInsets.only(right: i == trackers.length - 1 ? 0 : 10),
              child: SizedBox(
                width: cardWidth,
                child: TrackerBarCard(
                  item: item,
                  compact: compact,
                  onTap: onTrackerTap == null ? null : () => onTrackerTap!(item),
                ),
              ),
            );
          }),
        ),
      );
    }

    return Padding(
      key: const Key('vela_tracker_hud_strip'),
      padding: padding,
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: trackers
            .map(
              (item) => SizedBox(
                width: cardWidth,
                child: TrackerBarCard(
                  item: item,
                  compact: compact,
                  onTap: onTrackerTap == null ? null : () => onTrackerTap!(item),
                ),
              ),
            )
            .toList(growable: false),
      ),
    );
  }
}

/// 随身物品栏条目纯视图模型。
@immutable
class InventoryItemData {
  const InventoryItemData({
    required this.id,
    required this.name,
    this.quantity = 1,
    this.description,
    this.category,
    this.tone = VelaBadgeTone.neutral,
    this.icon,
    this.tags = const <String>[],
    this.usable = false,
  });

  final String id;
  final String name;
  final int quantity;
  final String? description;
  final String? category;
  final VelaBadgeTone tone;
  final IconData? icon;
  final List<String> tags;
  final bool usable;
}

/// 精致随身背包网格与可展开物品详情浮卡。
class InventoryGridCard extends StatefulWidget {
  const InventoryGridCard({
    super.key,
    required this.items,
    this.title,
    this.initiallySelectedId,
    this.onItemTap,
    this.onUseItem,
  });

  final List<InventoryItemData> items;
  final String? title;
  final String? initiallySelectedId;
  final ValueChanged<InventoryItemData>? onItemTap;
  final ValueChanged<InventoryItemData>? onUseItem;

  @override
  State<InventoryGridCard> createState() => _InventoryGridCardState();
}

class _InventoryGridCardState extends State<InventoryGridCard> {
  late String? _selectedId = widget.initiallySelectedId;

  InventoryItemData? get _selectedItem {
    if (_selectedId == null) return null;
    for (final item in widget.items) {
      if (item.id == _selectedId) return item;
    }
    return null;
  }

  @override
  void didUpdateWidget(InventoryGridCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedId != null &&
        !widget.items.any((item) => item.id == _selectedId)) {
      _selectedId = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final selected = _selectedItem;

    return VelaPaperCard(
      key: const Key('vela_inventory_grid_card'),
      padding: const EdgeInsets.all(15),
      borderRadius: VelaRadius.lg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          VelaSectionTitle(
            title: widget.title ?? VelaL10n.game.inventory,
            icon: Icons.inventory_2_outlined,
            count: widget.items.length,
          ),
          const SizedBox(height: 12),
          if (widget.items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  VelaL10n.game.emptyInventory,
                  style: VelaTypography.ui(fontSize: 13, color: theme.inkFaint),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 460
                    ? 4
                    : (constraints.maxWidth >= 300 ? 3 : 2);
                const spacing = 8.0;
                final tileWidth =
                    (constraints.maxWidth - spacing * (columns - 1)) / columns;

                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: widget.items.map((item) {
                    final isSelected = item.id == _selectedId;
                    final accent = _toneColor(theme, item.tone);
                    final trimmed = item.name.trim();
                    final initial = trimmed.isEmpty
                        ? '物'
                        : trimmed.characters.first;

                    return SizedBox(
                      width: tileWidth,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          key: Key('vela_inv_item_${item.id}'),
                          onTap: () {
                            setState(() {
                              _selectedId = isSelected ? null : item.id;
                            });
                            widget.onItemTap?.call(item);
                          },
                          child: AnimatedContainer(
                            duration: velaDuration(context, VelaMotion.microMs),
                            curve: VelaMotion.curve,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? theme.teaGoldSoft
                                  : theme.surfaceAlt.withValues(alpha: 0.55),
                              borderRadius: VelaRadius.mdAll,
                              border: Border.all(
                                color: isSelected
                                    ? theme.teaGoldBorder
                                    : theme.border,
                                width: isSelected ? 1.2 : 1.0,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Container(
                                      width: 26,
                                      height: 26,
                                      decoration: BoxDecoration(
                                        color: accent.withValues(
                                          alpha: theme.isDark ? 0.20 : 0.12,
                                        ),
                                        borderRadius: VelaRadius.smAll,
                                        border: Border.all(
                                          color: accent.withValues(alpha: 0.34),
                                        ),
                                      ),
                                      child: Center(
                                        child: item.icon != null
                                            ? Icon(
                                                item.icon,
                                                size: 14,
                                                color: accent,
                                              )
                                            : Text(
                                                initial,
                                                style:
                                                    VelaTypography.editorialTitle(
                                                      fontSize: 12.5,
                                                      color: accent,
                                                    ),
                                              ),
                                      ),
                                    ),
                                    const Spacer(),
                                    Text(
                                      '×${item.quantity}',
                                      style: VelaTypography.tabular(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: theme.inkSoft,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: VelaTypography.ui(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: theme.ink,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(growable: false),
                );
              },
            ),
          AnimatedSize(
            duration: velaDuration(context, VelaMotion.microMs),
            curve: VelaMotion.curve,
            alignment: Alignment.topCenter,
            child: selected == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: DecoratedBox(
                      key: const Key('vela_inv_detail_card'),
                      decoration: BoxDecoration(
                        color: theme.surfaceAlt.withValues(
                          alpha: theme.isDark ? 0.72 : 0.65,
                        ),
                        borderRadius: VelaRadius.mdAll,
                        border: Border.all(color: theme.teaGoldBorder),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(13, 11, 10, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: <Widget>[
                                      Text(
                                        selected.name,
                                        style: VelaTypography.editorialTitle(
                                          fontSize: 14.5,
                                          color: theme.ink,
                                        ),
                                      ),
                                      if (selected.category != null &&
                                          selected.category!.isNotEmpty)
                                        VelaStatusBadge(
                                          label: selected.category!,
                                          tone: selected.tone,
                                        ),
                                      Text(
                                        '×${selected.quantity}',
                                        style: VelaTypography.tabular(
                                          fontSize: 12,
                                          color: theme.inkSoft,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  key: const Key('vela_inv_detail_close'),
                                  tooltip: VelaL10n.common.close,
                                  onPressed: () =>
                                      setState(() => _selectedId = null),
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 16,
                                    color: theme.inkSoft,
                                  ),
                                  style: IconButton.styleFrom(
                                    minimumSize: const Size(28, 28),
                                    padding: EdgeInsets.zero,
                                  ),
                                ),
                              ],
                            ),
                            if (selected.description != null &&
                                selected.description!.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 6),
                              Text(
                                selected.description!,
                                style: VelaTypography.ui(
                                  fontSize: 12.5,
                                  height: 1.55,
                                  color: theme.inkSoft,
                                ),
                              ),
                            ],
                            if (selected.tags.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: selected.tags
                                    .map(
                                      (tag) => VelaStatusBadge(
                                        label: tag,
                                        tone: VelaBadgeTone.neutral,
                                      ),
                                    )
                                    .toList(growable: false),
                              ),
                            ],
                            if (selected.usable &&
                                widget.onUseItem != null) ...<Widget>[
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerRight,
                                child: VelaPillButton(
                                  key: const Key('vela_inv_use_button'),
                                  label: VelaL10n.game.useItem,
                                  variant: VelaButtonVariant.gold,
                                  size: VelaButtonSize.sm,
                                  onPressed: () => widget.onUseItem!(selected),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// 行动灵感纸片胶囊条目模型。
@immutable
class ActionSuggestionItem {
  const ActionSuggestionItem({
    required this.id,
    required this.label,
    this.promptText,
    this.icon,
  });

  final String id;
  final String label;
  final String? promptText;
  final IconData? icon;

  String get effectivePrompt => promptText ?? label;
}

/// 贴在输入舱上方的 2–4 枚可轻点填入/直发行动灵感纸片胶囊（支持减动效）。
class ActionSuggestionChips extends StatelessWidget {
  const ActionSuggestionChips({
    super.key,
    required this.suggestions,
    required this.onSelect,
    this.onDirectSend,
    this.maxVisible = 4,
    this.padding = EdgeInsets.zero,
  });

  final List<ActionSuggestionItem> suggestions;
  final ValueChanged<ActionSuggestionItem> onSelect;
  final ValueChanged<ActionSuggestionItem>? onDirectSend;
  final int maxVisible;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (suggestions.isEmpty || maxVisible <= 0) {
      return const SizedBox.shrink();
    }
    final visible = suggestions.take(maxVisible).toList(growable: false);

    return Padding(
      key: const Key('vela_action_suggestion_chips'),
      padding: padding,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: visible
            .map(
              (item) => _ActionSuggestionChip(
                item: item,
                onSelect: () => onSelect(item),
                onDirectSend: onDirectSend == null
                    ? null
                    : () => onDirectSend!(item),
              ),
            )
            .toList(growable: false),
      ),
    );
  }
}

class _ActionSuggestionChip extends StatefulWidget {
  const _ActionSuggestionChip({
    required this.item,
    required this.onSelect,
    required this.onDirectSend,
  });

  final ActionSuggestionItem item;
  final VoidCallback onSelect;
  final VoidCallback? onDirectSend;

  @override
  State<_ActionSuggestionChip> createState() => _ActionSuggestionChipState();
}

class _ActionSuggestionChipState extends State<_ActionSuggestionChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final bg = _hovered
        ? Color.alphaBlend(theme.teaGoldSoft, theme.surface)
        : theme.surface;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: velaDuration(context, VelaMotion.microMs),
        curve: VelaMotion.curve,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: VelaRadius.pillAll,
          border: Border.all(
            color: _hovered ? theme.teaGoldBorder : theme.border,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: theme.shadowColor,
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              InkWell(
                key: Key('vela_suggestion_chip_${widget.item.id}'),
                borderRadius: widget.onDirectSend == null
                    ? VelaRadius.pillAll
                    : const BorderRadius.horizontal(
                        left: Radius.circular(VelaRadius.pill),
                      ),
                onTap: widget.onSelect,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    7,
                    widget.onDirectSend == null ? 13 : 9,
                    7,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        widget.item.icon ?? Icons.auto_awesome_outlined,
                        size: 13.5,
                        color: theme.teaGold,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          widget.item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VelaTypography.ui(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            height: 1.2,
                            color: theme.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (widget.onDirectSend != null) ...<Widget>[
                SizedBox(
                  height: 16,
                  child: VelaHairlineDivider(
                    axis: Axis.vertical,
                    color: _hovered ? theme.teaGoldBorder : theme.border,
                  ),
                ),
                Tooltip(
                  message: VelaL10n.game.sendDirect,
                  child: InkWell(
                    key: Key('vela_suggestion_send_${widget.item.id}'),
                    borderRadius: const BorderRadius.horizontal(
                      right: Radius.circular(VelaRadius.pill),
                    ),
                    onTap: widget.onDirectSend,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(7, 7, 10, 7),
                      child: Icon(
                        Icons.north_east_rounded,
                        size: 13.5,
                        color: theme.terracotta,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 真随机掷骰结果分级。
enum DiceRollOutcome {
  neutral,
  criticalSuccess,
  success,
  failure,
  criticalFailure,
}

/// 真随机掷骰透明归档记录（纯视图模型）。
@immutable
class DiceRollRecord {
  const DiceRollRecord({
    required this.expression,
    required this.total,
    this.rolls = const <int>[],
    this.modifier = 0,
    this.label,
    this.outcome = DiceRollOutcome.neutral,
  });

  final String expression;
  final int total;
  final List<int> rolls;
  final int modifier;
  final String? label;
  final DiceRollOutcome outcome;

  String get formulaSummary => '$expression → $total';

  String get breakdownText {
    if (rolls.isEmpty) return formulaSummary;
    final rollsStr = '[${rolls.join(', ')}]';
    final modStr = modifier == 0
        ? ''
        : (modifier > 0 ? ' + $modifier' : ' - ${modifier.abs()}');
    return '$expression: $rollsStr$modStr = $total';
  }
}

/// 典雅掷骰透明结果微章（如 `1d100 → 42`），可嵌入演化微标与工具轨迹中。
class DiceRollBadge extends StatelessWidget {
  const DiceRollBadge({
    super.key,
    required this.record,
    this.compact = false,
    this.onTap,
  });

  final DiceRollRecord record;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final accent = switch (record.outcome) {
      DiceRollOutcome.criticalSuccess => theme.teaGoldBright,
      DiceRollOutcome.success => theme.success,
      DiceRollOutcome.failure => theme.inkSoft,
      DiceRollOutcome.criticalFailure => theme.danger,
      DiceRollOutcome.neutral => theme.teaGold,
    };

    Widget badge = DecoratedBox(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: theme.isDark ? 0.16 : 0.10),
        borderRadius: VelaRadius.pillAll,
        border: Border.all(
          color: accent.withValues(alpha: theme.isDark ? 0.42 : 0.30),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 10,
          vertical: compact ? 3 : 4.5,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.casino_outlined,
              size: compact ? 12.5 : 13.5,
              color: accent,
            ),
            const SizedBox(width: 5),
            if (record.label != null && record.label!.trim().isNotEmpty) ...<Widget>[
              Text(
                record.label!,
                style: VelaTypography.ui(
                  fontSize: compact ? 11 : 11.5,
                  fontWeight: FontWeight.w500,
                  color: theme.inkSoft,
                ),
              ),
              const SizedBox(width: 5),
            ],
            Text(
              record.formulaSummary,
              style: VelaTypography.tabular(
                fontSize: compact ? 11.5 : 12,
                fontWeight: FontWeight.w700,
                color: accent,
                monospace: true,
              ),
            ),
          ],
        ),
      ),
    );

    if (onTap != null) {
      badge = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(onTap: onTap, child: badge),
      );
    }

    return Tooltip(message: record.breakdownText, child: badge);
  }
}
