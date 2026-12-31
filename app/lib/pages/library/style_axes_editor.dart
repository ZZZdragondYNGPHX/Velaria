import 'package:flutter/material.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/models.dart';
import '../settings/media_atelier_widgets.dart';

int _localAxisSeq = 0;

String _allocateUniqueId(String prefix, Set<String> used) {
  final stamp = DateTime.now().microsecondsSinceEpoch;
  while (true) {
    final candidate = '${prefix}_${stamp}_${++_localAxisSeq}';
    if (!used.contains(candidate)) return candidate;
  }
}

/// 叙事风格控制轴通用切换器（每行最多 2 列响应式排布）。
class StyleAxes extends StatelessWidget {
  const StyleAxes(this.axes, this.onChanged, {super.key});

  final List<StyleAxisVm> axes;
  final ValueChanged<List<StyleAxisVm>> onChanged;

  @override
  Widget build(BuildContext context) {
    final entries = <({int index, StyleAxisVm axis, List<StyleAxisOptionVm> options})>[];
    for (var i = 0; i < axes.length; i++) {
      final axis = axes[i];
      if (axis.options.isEmpty) continue;
      final seen = <String>{};
      final deduped = <StyleAxisOptionVm>[
        for (final o in axis.options)
          if (seen.add(o.id)) o,
      ];
      if (deduped.isEmpty) continue;
      entries.add((index: i, axis: axis, options: deduped));
    }
    if (entries.isEmpty) return const SizedBox.shrink();

    Widget buildDropdown(
      ({int index, StyleAxisVm axis, List<StyleAxisOptionVm> options}) entry,
    ) {
      final axis = entry.axis;
      final options = entry.options;
      final current = options.any((o) => o.id == axis.selected)
          ? axis.selected
          : options.first.id;
      final signature = options.map((o) => '${o.id}:${o.label}').join('|');
      return KeyedSubtree(
        key: Key('vela_style_axis_picker_${axis.id}'),
        child: DropdownButtonFormField<String>(
          key: ValueKey<Object>((axis.id, entry.index, current, signature)),
          isExpanded: true,
          initialValue: current,
          decoration: InputDecoration(labelText: axis.label, isDense: true),
          items: [
            for (final option in options)
              DropdownMenuItem<String>(
                value: option.id,
                child: Text(option.label, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (nextId) {
            if (nextId == null || nextId == axis.selected) return;
            final updated = List<StyleAxisVm>.of(axes);
            updated[entry.index] = axis.copyWith(selected: nextId);
            onChanged(updated);
          },
        ),
      );
    }

    final rows = <Widget>[];
    for (var i = 0; i < entries.length; i += 2) {
      final pair = entries.sublist(i, i + 2 > entries.length ? entries.length : i + 2);
      if (rows.isNotEmpty) {
        rows.add(const SizedBox(height: 12));
      }
      rows.add(
        AtelierResponsiveRow(
          breakpoint: 380,
          children: [for (final entry in pair) buildDropdown(entry)],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}

/// 编辑态控制轴管理区：上方快捷切换 + 下方紧凑卡片管理（排序 / 编辑 / 删除 / 添加）。
class StyleAxesManager extends StatelessWidget {
  const StyleAxesManager({
    super.key,
    required this.axes,
    required this.onChanged,
  });

  final List<StyleAxisVm> axes;
  final ValueChanged<List<StyleAxisVm>> onChanged;

  void _moveAxis(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= axes.length) return;
    final next = List<StyleAxisVm>.of(axes);
    final item = next.removeAt(index);
    next.insert(target, item);
    onChanged(next);
  }

  void _deleteAxis(int index) {
    final next = List<StyleAxisVm>.of(axes)..removeAt(index);
    onChanged(next);
  }

  Future<void> _openEditor(
    BuildContext context, {
    StyleAxisVm? editing,
    int? index,
  }) async {
    final usedIds = {for (final a in axes) a.id};
    final editorKey = GlobalKey<_StyleAxisEditorModalState>();
    final result = await showVelaModal<StyleAxisVm>(
      context: context,
      title: editing == null ? '添加控制轴' : '编辑控制轴',
      maxWidth: 560,
      builder: (modalCtx) => _StyleAxisEditorModal(
        key: editorKey,
        initial: editing,
        existingAxisIds: usedIds,
        onConfirm: (axis) => Navigator.of(modalCtx).pop(axis),
      ),
      actionsBuilder: (modalCtx) => <Widget>[
        VelaPillButton(
          label: VelaL10n.common.cancel,
          variant: VelaButtonVariant.ghost,
          size: VelaButtonSize.sm,
          onPressed: () => Navigator.of(modalCtx).maybePop(),
        ),
        VelaPillButton(
          key: const Key('vela_style_axis_confirm'),
          label: VelaL10n.common.confirm,
          variant: VelaButtonVariant.primary,
          size: VelaButtonSize.sm,
          onPressed: () => editorKey.currentState?._submit(),
        ),
      ],
    );
    if (result == null) return;
    final next = List<StyleAxisVm>.of(axes);
    if (index != null && index >= 0 && index < next.length) {
      next[index] = result;
    } else {
      next.add(result);
    }
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AtelierPalette.of(context);
    return Column(
      key: const Key('vela_style_axes_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Expanded(
              child: VelaSectionTitle(title: '控制轴', icon: Icons.tune),
            ),
            VelaStatusBadge(
              label: '${axes.length} 轴',
              tone: axes.isNotEmpty
                  ? VelaBadgeTone.gold
                  : VelaBadgeTone.neutral,
            ),
          ],
        ),
        Text(
          '单选互斥按钮，可自由增删改选项规则',
          style: VelaTypography.ui(fontSize: 12, color: palette.mutedInk),
        ),
        if (axes.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          StyleAxes(axes, onChanged),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            VelaPillButton(
              key: const Key('vela_style_axis_add'),
              label: '添加控制轴',
              icon: Icons.add_rounded,
              size: VelaButtonSize.sm,
              onPressed: () => _openEditor(context),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (axes.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              color: palette.fieldFill.withValues(alpha: 0.6),
              borderRadius: VelaRadius.mdAll,
              border: Border.all(color: palette.fieldBorder),
            ),
            child: Text(
              '尚未添加控制轴',
              style: VelaTypography.ui(fontSize: 12.5, color: palette.mutedInk),
            ),
          )
        else
          ...List<Widget>.generate(axes.length, (i) {
            final axis = axes[i];
            final active = axis.activeOption ?? axis.options.firstOrNull;
            return Padding(
              padding: EdgeInsets.only(bottom: i == axes.length - 1 ? 0 : 6),
              child: Container(
                key: Key('vela_style_axis_card_${axis.id}'),
                padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
                decoration: BoxDecoration(
                  color: palette.activeTileBg,
                  borderRadius: VelaRadius.mdAll,
                  border: Border.all(color: palette.fieldBorder),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          Text(
                            axis.label.isEmpty ? axis.id : axis.label,
                            style: VelaTypography.ui(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: palette.ink,
                            ),
                          ),
                          if (active != null && active.label.isNotEmpty)
                            VelaStatusBadge(
                              label: '当前：${active.label}',
                              tone: VelaBadgeTone.gold,
                            ),
                          Text(
                            '${axis.options.length} 项',
                            style: VelaTypography.ui(
                              fontSize: 11.5,
                              color: palette.mutedInk,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _AxisIconAction(
                      actionKey: Key('vela_style_axis_up_${axis.id}'),
                      icon: Icons.arrow_upward_rounded,
                      tooltip: '上移',
                      onTap: i > 0 ? () => _moveAxis(i, -1) : null,
                    ),
                    _AxisIconAction(
                      actionKey: Key('vela_style_axis_down_${axis.id}'),
                      icon: Icons.arrow_downward_rounded,
                      tooltip: '下移',
                      onTap: i < axes.length - 1 ? () => _moveAxis(i, 1) : null,
                    ),
                    _AxisIconAction(
                      actionKey: Key('vela_style_axis_edit_${axis.id}'),
                      icon: Icons.edit_outlined,
                      tooltip: '编辑',
                      onTap: () =>
                          _openEditor(context, editing: axis, index: i),
                    ),
                    _AxisIconAction(
                      actionKey: Key('vela_style_axis_delete_${axis.id}'),
                      icon: Icons.delete_outline_rounded,
                      tooltip: '删除',
                      onTap: () => _deleteAxis(i),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }
}

class _AxisIconAction extends StatelessWidget {
  const _AxisIconAction({
    required this.actionKey,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final Key actionKey;
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AtelierPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: actionKey,
        borderRadius: VelaRadius.smAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(
            icon,
            size: 16,
            color: onTap == null
                ? palette.mutedInk.withValues(alpha: 0.35)
                : palette.mutedInk,
          ),
        ),
      ),
    );
  }
}

class _AxisOptionDraft {
  _AxisOptionDraft({
    required this.id,
    String label = '',
    String content = '',
    String anchor = '',
  }) : labelCtrl = TextEditingController(text: label),
       contentCtrl = TextEditingController(text: content),
       anchorCtrl = TextEditingController(text: anchor);

  final String id;
  final TextEditingController labelCtrl;
  final TextEditingController contentCtrl;
  final TextEditingController anchorCtrl;

  void dispose() {
    labelCtrl.dispose();
    contentCtrl.dispose();
    anchorCtrl.dispose();
  }
}

class _StyleAxisEditorModal extends StatefulWidget {
  const _StyleAxisEditorModal({
    super.key,
    required this.initial,
    required this.existingAxisIds,
    required this.onConfirm,
  });

  final StyleAxisVm? initial;
  final Set<String> existingAxisIds;
  final ValueChanged<StyleAxisVm> onConfirm;

  @override
  State<_StyleAxisEditorModal> createState() => _StyleAxisEditorModalState();
}

class _StyleAxisEditorModalState extends State<_StyleAxisEditorModal> {
  late final String _axisId;
  late final TextEditingController _labelCtrl;
  final List<_AxisOptionDraft> _options = <_AxisOptionDraft>[];
  late String _selectedOptionId;
  String? _error;

  Set<String> get _usedOptionIds => {for (final o in _options) o.id};

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _axisId = (initial != null && initial.id.isNotEmpty)
        ? initial.id
        : _allocateUniqueId('axis', widget.existingAxisIds);
    _labelCtrl = TextEditingController(text: initial?.label ?? '');

    if (initial != null && initial.options.isNotEmpty) {
      for (final o in initial.options) {
        final id = o.id.isNotEmpty
            ? o.id
            : _allocateUniqueId('opt', _usedOptionIds);
        _options.add(
          _AxisOptionDraft(
            id: id,
            label: o.label,
            content: o.content,
            anchor: o.anchor,
          ),
        );
      }
      _selectedOptionId = _options.any((o) => o.id == initial.selected)
          ? initial.selected
          : _options.first.id;
    } else {
      final count = initial == null ? 2 : 1;
      for (var i = 0; i < count; i++) {
        _options.add(
          _AxisOptionDraft(id: _allocateUniqueId('opt', _usedOptionIds)),
        );
      }
      _selectedOptionId = _options.first.id;
    }
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    for (final opt in _options) {
      opt.dispose();
    }
    super.dispose();
  }

  void _addOption() {
    setState(() {
      _options.add(
        _AxisOptionDraft(id: _allocateUniqueId('opt', _usedOptionIds)),
      );
      _error = null;
    });
  }

  void _moveOption(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _options.length) return;
    setState(() {
      final item = _options.removeAt(index);
      _options.insert(target, item);
    });
  }

  void _deleteOption(int index) {
    if (_options.length <= 1) return;
    setState(() {
      final removed = _options.removeAt(index);
      if (removed.id == _selectedOptionId) {
        _selectedOptionId = _options.first.id;
      }
      removed.dispose();
      _error = null;
    });
  }

  void _submit() {
    final label = _labelCtrl.text.trim();
    if (label.isEmpty) {
      setState(() => _error = '请输入控制轴名称');
      return;
    }
    final builtOptions = <StyleAxisOptionVm>[];
    for (var i = 0; i < _options.length; i++) {
      final draft = _options[i];
      final optLabel = draft.labelCtrl.text.trim();
      if (optLabel.isEmpty) {
        setState(() => _error = '请填写第 ${i + 1} 个选项的名称');
        return;
      }
      builtOptions.add(
        StyleAxisOptionVm(
          id: draft.id,
          label: optLabel,
          content: draft.contentCtrl.text.trim(),
          anchor: draft.anchorCtrl.text.trim(),
        ),
      );
    }
    final selected = builtOptions.any((o) => o.id == _selectedOptionId)
        ? _selectedOptionId
        : builtOptions.first.id;
    widget.onConfirm(
      StyleAxisVm(
        id: _axisId,
        label: label,
        selected: selected,
        options: List<StyleAxisOptionVm>.unmodifiable(builtOptions),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AtelierPalette.of(context);
    final theme = VelaTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AtelierTextField(
          fieldKey: const Key('vela_style_axis_label_field'),
          label: '轴名称',
          controller: _labelCtrl,
          hintText: '例如：情绪烈度、对话风格',
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '选项列表（单选互斥）',
                style: VelaTypography.ui(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: palette.ink,
                ),
              ),
            ),
            VelaPillButton(
              key: const Key('vela_style_axis_option_add'),
              label: '新增选项',
              icon: Icons.add_rounded,
              size: VelaButtonSize.sm,
              onPressed: _addOption,
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < _options.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 10),
          _buildOptionCard(context, palette, i, _options[i]),
        ],
        if (_error != null) ...<Widget>[
          const SizedBox(height: 10),
          Text(
            _error!,
            key: const Key('vela_style_axis_error'),
            style: VelaTypography.ui(fontSize: 12, color: theme.danger),
          ),
        ],
      ],
    );
  }

  Widget _buildOptionCard(
    BuildContext context,
    AtelierPalette palette,
    int index,
    _AxisOptionDraft opt,
  ) {
    final isSelected = opt.id == _selectedOptionId;
    return Container(
      key: Key('vela_style_axis_option_$index'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: isSelected
            ? palette.activeTileBg
            : palette.fieldFill.withValues(alpha: 0.55),
        borderRadius: VelaRadius.mdAll,
        border: Border.all(
          color: isSelected ? palette.amberBorder : palette.fieldBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              InkWell(
                key: Key('vela_style_axis_option_default_$index'),
                borderRadius: VelaRadius.smAll,
                onTap: () => setState(() => _selectedOptionId = opt.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        isSelected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        size: 16,
                        color: isSelected ? palette.amber : palette.mutedInk,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isSelected ? '默认选中' : '设为默认',
                        style: VelaTypography.ui(
                          fontSize: 12,
                          fontWeight: isSelected
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: isSelected ? palette.ink : palette.mutedInk,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              _AxisIconAction(
                actionKey: Key('vela_style_axis_option_up_$index'),
                icon: Icons.arrow_upward_rounded,
                tooltip: '上移',
                onTap: index > 0 ? () => _moveOption(index, -1) : null,
              ),
              _AxisIconAction(
                actionKey: Key('vela_style_axis_option_down_$index'),
                icon: Icons.arrow_downward_rounded,
                tooltip: '下移',
                onTap: index < _options.length - 1
                    ? () => _moveOption(index, 1)
                    : null,
              ),
              _AxisIconAction(
                actionKey: Key('vela_style_axis_option_delete_$index'),
                icon: Icons.delete_outline_rounded,
                tooltip: '删除',
                onTap: _options.length > 1 ? () => _deleteOption(index) : null,
              ),
            ],
          ),
          const SizedBox(height: 8),
          AtelierTextField(
            fieldKey: Key('vela_style_axis_option_label_$index'),
            label: '选项名称',
            controller: opt.labelCtrl,
            hintText: '例如：克制 / 浓烈',
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 8),
          AtelierTextField(
            fieldKey: Key('vela_style_axis_option_content_$index'),
            label: '规则正文',
            controller: opt.contentCtrl,
            hintText: '选填，注入顶部系统提示词',
            minLines: 2,
            maxLines: 5,
          ),
          const SizedBox(height: 8),
          AtelierTextField(
            fieldKey: Key('vela_style_axis_option_anchor_$index'),
            label: '尾部短锚（选填）',
            controller: opt.anchorCtrl,
            hintText: '简短贴尾提示，留空则不注入',
          ),
        ],
      ),
    );
  }
}
