import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../state/models.dart';
import 'media_atelier_widgets.dart';

/// 通用模型槽位就近绑定行（官方模块与第三方插件复用，桌面与 390px 移动端零溢出）。
class ModelSlotBindingRow extends StatelessWidget {
  const ModelSlotBindingRow({
    super.key,
    required this.slotKey,
    required this.label,
    required this.llmProviders,
    required this.selectedProfileId,
    required this.onChanged,
    this.description,
    this.emptyLabel,
    bool? strict,
  }) : strict = strict ?? false;

  final String slotKey;
  final String label;
  final String? description;
  final String? emptyLabel;
  final bool strict;
  final List<ProviderVm> llmProviders;
  final String? selectedProfileId;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final palette = AtelierPalette.of(context);
    final validIds = <String>{for (final p in llmProviders) p.id};
    final resolvedValue =
        selectedProfileId != null && validIds.contains(selectedProfileId)
        ? selectedProfileId!
        : '';
    final resolvedEmptyLabel =
        emptyLabel ?? (strict ? '未指定（自动跳过）' : '跟随默认正文');
    final isStrictUnbound = strict && resolvedValue.isEmpty;
    final trimmedDesc = description?.trim() ?? '';

    final items = <DropdownMenuItem<String>>[
      DropdownMenuItem<String>(
        value: '',
        child: Text(
          resolvedEmptyLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: VelaTypography.ui(
            fontSize: 12.5,
            color: isStrictUnbound ? palette.amber : palette.mutedInk,
            fontWeight: isStrictUnbound ? FontWeight.w500 : FontWeight.w400,
          ),
        ),
      ),
      for (final p in llmProviders)
        DropdownMenuItem<String>(
          value: p.id,
          child: Text(
            '${p.name} · ${p.modelId}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: VelaTypography.ui(fontSize: 12.5, color: palette.ink),
          ),
        ),
    ];

    final dropdown = Container(
      decoration: BoxDecoration(
        color: isStrictUnbound ? palette.amberSoft : palette.fieldFill,
        borderRadius: VelaRadius.mdAll,
        border: Border.all(
          color: isStrictUnbound ? palette.amberBorder : palette.fieldBorder,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: Key('vela_slot_select_$slotKey'),
          value: resolvedValue,
          isExpanded: true,
          isDense: true,
          dropdownColor: palette.activeTileBg,
          borderRadius: VelaRadius.mdAll,
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 18,
            color: isStrictUnbound ? palette.amber : palette.mutedInk,
          ),
          style: VelaTypography.ui(fontSize: 12.5, color: palette.ink),
          items: items,
          onChanged: (next) {
            if (next == null) return;
            onChanged(next.isEmpty ? null : next);
          },
        ),
      ),
    );

    final emptyHint = llmProviders.isEmpty
        ? Text(
            '暂无模型预设',
            key: Key('vela_slot_empty_providers_$slotKey'),
            style: VelaTypography.ui(fontSize: 11.5, color: theme.inkFaint),
          )
        : null;

    final labelColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: VelaTypography.ui(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: theme.ink,
          ),
        ),
        if (trimmedDesc.isNotEmpty) ...<Widget>[
          const SizedBox(height: 2),
          Text(
            trimmedDesc,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: VelaTypography.ui(fontSize: 11.5, color: theme.inkSoft),
          ),
        ],
      ],
    );

    return Padding(
      key: Key('vela_slot_row_$slotKey'),
      padding: const EdgeInsets.only(bottom: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 440;
          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(child: labelColumn),
                    if (emptyHint != null) ...<Widget>[
                      const SizedBox(width: 8),
                      emptyHint,
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                dropdown,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(flex: 4, child: labelColumn),
              const SizedBox(width: 12),
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    dropdown,
                    if (emptyHint != null) ...<Widget>[
                      const SizedBox(height: 3),
                      emptyHint,
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
