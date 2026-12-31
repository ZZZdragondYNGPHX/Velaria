import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../app/l10n.dart';
import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../settings/media_atelier_widgets.dart';
import 'style_assembler_sheet.dart';
import 'style_files.dart';

/// 资源库 · 风格与技艺分区：单一清晰 `NarrativeStyle` 列表 + 极简 3 字段 `Agent Skill`。
class StylesSkillsSection extends StatelessWidget {
  const StylesSkillsSection({
    super.key,
    required this.libraryController,
    this.compactMobile = false,
  });

  final LibraryController libraryController;
  final bool compactMobile;

  static Future<void> createNewItem(
    BuildContext context,
    LibraryController libraryController,
  ) async {
    if (libraryController.stylesTabIsSkill) {
      if (await libraryController.confirmLeaveEditor()) {
        await libraryController.createNewSkill();
      }
    } else {
      final draft = await chooseStyleDraft(context, libraryController);
      if (draft != null && context.mounted) {
        await _newDraft(
          context,
          libraryController,
          draft.style,
          extracted: draft.extracted,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isSkill = libraryController.stylesTabIsSkill;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: compactMobile
              ? const EdgeInsets.fromLTRB(14, 8, 14, 6)
              : const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: <Widget>[
              VelaSegmentedSwitch<bool>(
                compact: true,
                value: isSkill,
                onChanged: (next) {
                  if (next == isSkill) return;
                  unawaited(() async {
                    if (await libraryController.confirmLeaveEditor()) {
                      libraryController.setStylesTabIsSkill(next);
                    }
                  }());
                },
                options: <VelaSegmentOption<bool>>[
                  VelaSegmentOption(
                    value: false,
                    label: VelaL10n.library.narrativeStyles,
                    icon: Icons.brush_outlined,
                  ),
                  VelaSegmentOption(
                    value: true,
                    label: VelaL10n.library.skills,
                    icon: Icons.psychology_alt_outlined,
                  ),
                ],
              ),
              const Spacer(),
              if (!isSkill)
                VelaPillButton(
                  label: '导入',
                  size: VelaButtonSize.sm,
                  onPressed: () async {
                    await showVelaModal<StyleVm>(
                      context: context,
                      title: '导入风格',
                      builder: (_) => StyleInput(libraryController),
                    );
                  },
                ),
              if (!compactMobile) ...<Widget>[
                const SizedBox(width: 8),
                VelaPillButton(
                  key: const Key('vela_lib_new_style_or_skill'),
                  label: isSkill ? '新建技艺' : '新建风格',
                  icon: Icons.add_rounded,
                  variant: VelaButtonVariant.gold,
                  size: VelaButtonSize.sm,
                  onPressed: () =>
                      unawaited(createNewItem(context, libraryController)),
                ),
              ],
            ],
          ),
        ),
        const VelaHairlineDivider(),
        Expanded(
          child: isSkill
              ? _SkillsSplitView(libraryController: libraryController)
              : _StylesSplitView(libraryController: libraryController),
        ),
      ],
    );
  }
}

Future<void> _newDraft(
  BuildContext context,
  LibraryController library,
  StyleVm draft, {
  bool extracted = false,
}) {
  final dirty = VelaDirtyTracker();
  return showVelaSideSheet<void>(
    context: context,
    title: '新建风格',
    width: 620,
    isDirty: () => dirty.isDirty || extracted,
    builder: (_) => _StyleEditor(
      style: draft,
      libraryController: library,
      dirtyTracker: dirty,
    ),
  );
}

class _StylesSplitView extends StatelessWidget {
  const _StylesSplitView({required this.libraryController});

  final LibraryController libraryController;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final items = libraryController.filteredStyles;
    final active = libraryController.resolveEditorItem(
      libraryController.styles
          .where((s) => s.id == libraryController.activeStyleId)
          .firstOrNull,
      items.firstOrNull,
    );
    final batch = libraryController.batchMode;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 780;
        final list = ListView.separated(
          padding: const EdgeInsets.all(14),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, idx) {
            final item = items[idx];
            final selected = batch
                ? libraryController.selectedIds.contains(item.id)
                : item.id == active?.id;
            return VelaPaperCard(
              key: Key('vela_style_card_${item.id}'),
              padding: const EdgeInsets.all(13),
              borderRadius: VelaRadius.md,
              highlighted: selected,
              onTap: () {
                if (batch) {
                  libraryController.toggleSelectItem(item.id);
                } else if (!isWide) {
                  libraryController.selectStyle(item.id);
                  final dirty = VelaDirtyTracker();
                  showVelaSideSheet<void>(
                    context: context,
                    title: item.name,
                    width: 460,
                    isDirty: () => dirty.isDirty,
                    builder: (_) => _StyleEditor(
                      key: ValueKey<String>(item.id),
                      style: item,
                      libraryController: libraryController,
                      dirtyTracker: dirty,
                    ),
                  );
                } else if (item.id != active?.id) {
                  unawaited(() async {
                    if (await libraryController.confirmLeaveEditor()) {
                      libraryController.selectStyle(item.id);
                    }
                  }());
                }
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          item.name,
                          style: VelaTypography.editorialTitle(
                            fontSize: 14.5,
                            color: theme.ink,
                          ),
                        ),
                      ),
                      if (item.isDefault)
                        const VelaStatusBadge(
                          label: '默认',
                          tone: VelaBadgeTone.gold,
                        )
                      else if (item.group.isNotEmpty)
                        Flexible(child: VelaStatusBadge(label: item.group)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 12,
                      color: theme.inkSoft,
                    ),
                  ),
                ],
              ),
            );
          },
        );

        if (!isWide) return list;

        return Row(
          children: <Widget>[
            SizedBox(width: 280, child: list),
            const VelaHairlineDivider(axis: Axis.vertical),
            Expanded(
              child: active == null
                  ? const VelaEmptyState(title: '暂无叙事风格')
                  : _StyleEditor(
                      key: ValueKey<String>(active.id),
                      style: active,
                      libraryController: libraryController,
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _StyleEditor extends StatefulWidget {
  const _StyleEditor({
    super.key,
    required this.style,
    required this.libraryController,
    this.dirtyTracker,
  });

  final StyleVm style;
  final LibraryController libraryController;
  final VelaDirtyTracker? dirtyTracker;

  @override
  State<_StyleEditor> createState() => _StyleEditorState();
}

class _StyleEditorState extends State<_StyleEditor> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _summaryCtrl;
  late final TextEditingController _instructionsCtrl;
  late List<StyleAxisVm> _axes;
  late List<StyleBlockVm> _blocks;
  late bool _isDefault = widget.style.isDefault;
  bool _busy = false;
  String? _error;
  bool get _new => widget.style.id.isEmpty;
  bool _previewExpanded = false;
  bool _externalUpdate = false;
  int _localBlockSeq = 0;
  final VelaDirtyTracker _localDirty = VelaDirtyTracker();
  bool _confirmingLeave = false;

  VelaDirtyTracker get _dirty => widget.dirtyTracker ?? _localDirty;

  String _currentSnapshot() => jsonEncode(<Object?>[
    _nameCtrl.text,
    _groupCtrl.text,
    _summaryCtrl.text,
    _instructionsCtrl.text,
    <List<Object?>>[
      for (final a in _axes)
        <Object?>[
          a.id,
          a.label,
          a.selected,
          <List<Object?>>[
            for (final o in a.options)
              <Object?>[o.id, o.label, o.content, o.anchor],
          ],
        ],
    ],
    <List<Object?>>[
      for (final b in _blocks) <Object?>[b.id, b.title, b.content, b.enabled],
    ],
  ]);

  Future<bool> _confirmLeave() async {
    if (!_dirty.isDirty) return true;
    if (_confirmingLeave || !mounted) return false;
    _confirmingLeave = true;
    try {
      final discard = await confirmVelaDiscardChanges(context);
      if (discard) {
        _dirty.markClean();
      }
      return discard;
    } finally {
      _confirmingLeave = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.style.name);
    _groupCtrl = TextEditingController(text: widget.style.group);
    _summaryCtrl = TextEditingController(text: widget.style.summary);
    _instructionsCtrl = TextEditingController(text: widget.style.instructions);
    _axes = List<StyleAxisVm>.from(widget.style.axes);
    _blocks = List<StyleBlockVm>.from(widget.style.blocks);
    _dirty.bindSnapshot(_currentSnapshot);

    if (widget.dirtyTracker == null) {
      widget.libraryController.registerEditorGuard(
        _confirmLeave,
        isDirty: () => _dirty.isDirty,
      );
    }
  }

  @override
  void didUpdateWidget(_StyleEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.style, widget.style) ||
        jsonEncode(oldWidget.style.toSdk()) ==
            jsonEncode(widget.style.toSdk())) {
      return;
    }
    if (_dirty.isDirty) {
      _externalUpdate = true;
    } else {
      _reloadStyle();
    }
  }

  void _reloadStyle() {
    final style = widget.style;
    _nameCtrl.text = style.name;
    _groupCtrl.text = style.group;
    _summaryCtrl.text = style.summary;
    _instructionsCtrl.text = style.instructions;
    _axes = List<StyleAxisVm>.from(style.axes);
    _blocks = List.of(style.blocks);
    _isDefault = style.isDefault;
    _externalUpdate = false;
    _error = null;
    _dirty.markClean();
  }

  @override
  void dispose() {
    if (widget.dirtyTracker == null) {
      widget.libraryController.unregisterEditorGuard(_confirmLeave);
    }
    _nameCtrl.dispose();
    _groupCtrl.dispose();
    _summaryCtrl.dispose();
    _instructionsCtrl.dispose();
    super.dispose();
  }

  StyleVm _buildDraft() {
    return widget.style.copyWith(
      axes: List<StyleAxisVm>.unmodifiable(_axes),
      isDefault: _isDefault,
      name: _nameCtrl.text.trim(),
      group: _groupCtrl.text.trim(),
      summary: _summaryCtrl.text.trim(),
      instructions: _instructionsCtrl.text.trim(),
      blocks: List<StyleBlockVm>.unmodifiable(_blocks),
    );
  }

  Future<void> _save({bool makeDefault = false}) async {
    if (_busy) return;
    final library = widget.libraryController;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_new && (!await library.confirmLeaveEditor() || !mounted)) return;
      final snapshot = _dirty.captureSnapshot();
      final draft = _buildDraft();
      await library.saveStyle(
        draft.copyWith(isDefault: makeDefault || draft.isDefault),
      );
      if (!mounted) return;
      if (makeDefault) _isDefault = true;
      _externalUpdate = false;
      _dirty.commitSnapshot(snapshot);
      if (_new && ModalRoute.of(context)!.isCurrent) Navigator.pop(context);
    } catch (e) {
      if (mounted) _error = '保存失败：$e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    if (_dirty.isDirty) {
      setState(() => _error = '请先保存修改再导出');
      return;
    }
    try {
      await exportStyle(widget.libraryController, _buildDraft());
    } catch (e) {
      if (mounted) setState(() => _error = '导出失败：$e');
    }
  }

  void _toggleBlock(int index, bool enabled) {
    setState(() {
      _blocks[index] = _blocks[index].copyWith(enabled: enabled);
    });
  }

  void _moveBlock(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _blocks.length) return;
    setState(() {
      final item = _blocks.removeAt(index);
      _blocks.insert(target, item);
    });
  }

  void _deleteBlock(int index) {
    setState(() {
      _blocks.removeAt(index);
    });
  }

  Future<void> _openBlockEditor({StyleBlockVm? editing, int? index}) async {
    final result = await showVelaModal<StyleBlockVm>(
      context: context,
      title: editing == null ? '添加规则模块' : '编辑规则模块',
      maxWidth: 480,
      builder: (modalCtx) => _StyleBlockEditorModal(
        initial: editing,
        onCancel: () => Navigator.of(modalCtx).maybePop(),
        onConfirm: (title, content) {
          final next =
              editing?.copyWith(title: title, content: content) ??
              StyleBlockVm(
                id: 'blk_${DateTime.now().microsecondsSinceEpoch}_${++_localBlockSeq}',
                title: title,
                content: content,
                enabled: true,
              );
          Navigator.of(modalCtx).pop(next);
        },
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (index != null && index >= 0 && index < _blocks.length) {
        _blocks[index] = result;
      } else {
        _blocks.add(result);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AtelierPalette.of(context);
    final enabledCount = _blocks.where((b) => b.enabled).length;
    final draft = _buildDraft();
    final previewText = draft.renderPreview();
    final tailAnchorText = draft.renderTailAnchorPreview();

    return ListView(
      padding: const EdgeInsets.all(20),
      children: <Widget>[
        VelaPaperCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: VelaSectionTitle(
                      title: '叙事风格指令',
                      icon: Icons.brush_outlined,
                    ),
                  ),
                  VelaPillButton(
                    key: const Key('vela_style_save_btn'),
                    label: VelaL10n.common.save,
                    icon: Icons.check_rounded,
                    variant: VelaButtonVariant.primary,
                    size: VelaButtonSize.sm,
                    loading: _busy,
                    onPressed: _busy ? null : _save,
                  ),
                ],
              ),
              if (_externalUpdate)
                Row(
                  children: [
                    const Expanded(child: Text('该风格已在外部更新，保存将覆盖最新内容')),
                    TextButton(
                      onPressed: _busy ? null : () => setState(_reloadStyle),
                      child: const Text('重新加载'),
                    ),
                  ],
                ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: VelaTheme.of(context).danger),
                ),
              if (!_new) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_isDefault)
                      const VelaStatusBadge(
                        label: '当前默认',
                        tone: VelaBadgeTone.gold,
                      )
                    else
                      VelaPillButton(
                        label: '设为默认',
                        size: VelaButtonSize.sm,
                        onPressed: _busy
                            ? null
                            : () => _save(makeDefault: true),
                      ),
                    VelaPillButton(
                      label: '复制',
                      size: VelaButtonSize.sm,
                      onPressed: _busy
                          ? null
                          : () => _newDraft(
                              context,
                              widget.libraryController,
                              _buildDraft().copyWith(
                                id: '',
                                name: '${_nameCtrl.text} 副本',
                                isDefault: false,
                              ),
                            ),
                    ),
                    VelaPillButton(
                      label: '导出',
                      size: VelaButtonSize.sm,
                      onPressed: _busy ? null : _export,
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              AtelierResponsiveRow(
                breakpoint: 420,
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  TextField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(labelText: '风格名称'),
                  ),
                  TextField(
                    controller: _groupCtrl,
                    decoration: const InputDecoration(labelText: '分组'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _summaryCtrl,
                decoration: const InputDecoration(labelText: '一句话摘要'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _instructionsCtrl,
                maxLines: 5,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: '基础说明',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 18),
              StyleAxesManager(
                axes: _axes,
                onChanged: (next) => setState(() => _axes = next),
              ),
              const SizedBox(height: 18),
              // 规则模块区域
              Column(
                key: const Key('vela_style_blocks_section'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '规则模块',
                          style: VelaTypography.ui(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.ink,
                          ),
                        ),
                      ),
                      VelaStatusBadge(
                        label:
                            '已启用 $enabledCount/${_blocks.length} · 约 ${previewText.runes.length} 字',
                        tone: enabledCount > 0
                            ? VelaBadgeTone.gold
                            : VelaBadgeTone.neutral,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (previewText.runes.length > 2000)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        '启用规则较长，建议只保留当前题材最需要的开关',
                        style: VelaTypography.ui(
                          fontSize: 12,
                          color: palette.mutedInk,
                        ),
                      ),
                    ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      StyleAssembleButton(
                        library: widget.libraryController,
                        style: draft,
                        onAdd: (picked) => setState(() {
                          _axes.addAll(picked.axes);
                          _blocks.addAll(picked.blocks);
                        }),
                      ),
                      VelaPillButton(
                        key: const Key('vela_style_block_add'),
                        label: '添加模块',
                        icon: Icons.add_rounded,
                        size: VelaButtonSize.sm,
                        onPressed: () => _openBlockEditor(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_blocks.isEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: palette.fieldFill.withValues(alpha: 0.6),
                        borderRadius: VelaRadius.mdAll,
                        border: Border.all(color: palette.fieldBorder),
                      ),
                      child: Text(
                        '尚未添加规则模块',
                        style: VelaTypography.ui(
                          fontSize: 12.5,
                          color: palette.mutedInk,
                        ),
                      ),
                    )
                  else
                    ...List<Widget>.generate(_blocks.length, (i) {
                      final block = _blocks[i];
                      return Padding(
                        padding: EdgeInsets.only(
                          bottom: i == _blocks.length - 1 ? 0 : 8,
                        ),
                        child: Container(
                          key: Key('vela_style_block_${block.id}'),
                          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                          decoration: BoxDecoration(
                            color: block.enabled
                                ? palette.activeTileBg
                                : palette.fieldFill.withValues(alpha: 0.65),
                            borderRadius: VelaRadius.mdAll,
                            border: Border.all(
                              color: block.enabled
                                  ? palette.amberBorder
                                  : palette.fieldBorder,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  SizedBox(
                                    height: 28,
                                    child: Switch.adaptive(
                                      key: Key(
                                        'vela_style_block_toggle_${block.id}',
                                      ),
                                      value: block.enabled,
                                      activeTrackColor: palette.amber,
                                      onChanged: (v) => _toggleBlock(i, v),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      block.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: VelaTypography.ui(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: block.enabled
                                            ? palette.ink
                                            : palette.mutedInk,
                                      ),
                                    ),
                                  ),
                                  _StyleBlockIconAction(
                                    actionKey: Key(
                                      'vela_style_block_up_${block.id}',
                                    ),
                                    icon: Icons.arrow_upward_rounded,
                                    tooltip: '上移',
                                    onTap: i > 0
                                        ? () => _moveBlock(i, -1)
                                        : null,
                                  ),
                                  _StyleBlockIconAction(
                                    actionKey: Key(
                                      'vela_style_block_down_${block.id}',
                                    ),
                                    icon: Icons.arrow_downward_rounded,
                                    tooltip: '下移',
                                    onTap: i < _blocks.length - 1
                                        ? () => _moveBlock(i, 1)
                                        : null,
                                  ),
                                  _StyleBlockIconAction(
                                    actionKey: Key(
                                      'vela_style_block_edit_${block.id}',
                                    ),
                                    icon: Icons.edit_outlined,
                                    tooltip: '编辑',
                                    onTap: () => _openBlockEditor(
                                      editing: block,
                                      index: i,
                                    ),
                                  ),
                                  _StyleBlockIconAction(
                                    actionKey: Key(
                                      'vela_style_block_delete_${block.id}',
                                    ),
                                    icon: Icons.delete_outline_rounded,
                                    tooltip: '删除',
                                    onTap: () => _deleteBlock(i),
                                  ),
                                ],
                              ),
                              if (block.content.trim().isNotEmpty) ...<Widget>[
                                const SizedBox(height: 5),
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 4,
                                    right: 4,
                                  ),
                                  child: Text(
                                    block.content,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: VelaTypography.ui(
                                      fontSize: 12,
                                      height: 1.45,
                                      color: block.enabled
                                          ? palette.labelInk
                                          : palette.mutedInk,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    }),
                  const SizedBox(height: 10),
                ],
              ),
              const SizedBox(height: 14),
              AtelierDisclosureCapsule(
                toggleKey: const Key('vela_style_preview_toggle'),
                summary: _blocks.isEmpty
                    ? '预览完整生效指令'
                    : '预览完整生效指令 · 已启用 $enabledCount/${_blocks.length}',
                expanded: _previewExpanded,
                onToggle: () =>
                    setState(() => _previewExpanded = !_previewExpanded),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const VelaSectionTitle(title: '静态前缀（冻结保缓存）'),
                    SelectableText(
                      previewText.isEmpty ? '当前无生效指令内容' : previewText,
                      key: const Key('vela_style_preview_body'),
                      style: VelaTypography.ui(
                        fontSize: 12.5,
                        height: 1.65,
                        color: previewText.isEmpty
                            ? palette.mutedInk
                            : palette.ink,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const VelaSectionTitle(title: '尾部短锚点（≤160 字）'),
                    SelectableText(
                      tailAnchorText.isEmpty ? '当前无尾部短锚点' : tailAnchorText,
                      key: const Key('vela_style_tail_anchor_body'),
                      style: VelaTypography.ui(
                        fontSize: 12.5,
                        height: 1.65,
                        color: tailAnchorText.isEmpty
                            ? palette.mutedInk
                            : palette.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StyleBlockIconAction extends StatelessWidget {
  const _StyleBlockIconAction({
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

class _StyleBlockEditorModal extends StatefulWidget {
  const _StyleBlockEditorModal({
    required this.initial,
    required this.onConfirm,
    required this.onCancel,
  });

  final StyleBlockVm? initial;
  final void Function(String title, String content) onConfirm;
  final VoidCallback onCancel;

  @override
  State<_StyleBlockEditorModal> createState() => _StyleBlockEditorModalState();
}

class _StyleBlockEditorModalState extends State<_StyleBlockEditorModal> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _contentCtrl;
  String? _titleError;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.initial?.title ?? '');
    _contentCtrl = TextEditingController(text: widget.initial?.content ?? '');
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = '请输入模块标题');
      return;
    }
    widget.onConfirm(title, _contentCtrl.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AtelierTextField(
          fieldKey: const Key('vela_style_block_title_field'),
          label: '模块标题',
          controller: _titleCtrl,
          hintText: '例如：感官与动作细节',
          onChanged: (_) {
            if (_titleError != null) {
              setState(() => _titleError = null);
            }
          },
        ),
        if (_titleError != null) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            _titleError!,
            key: const Key('vela_style_block_title_error'),
            style: VelaTypography.ui(fontSize: 12, color: theme.danger),
          ),
        ],
        const SizedBox(height: 12),
        AtelierTextField(
          fieldKey: const Key('vela_style_block_content_field'),
          label: '规则内容',
          controller: _contentCtrl,
          hintText: '输入启用该模块时生效的叙事指令…',
          minLines: 4,
          maxLines: 7,
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            VelaPillButton(
              label: VelaL10n.common.cancel,
              variant: VelaButtonVariant.ghost,
              size: VelaButtonSize.sm,
              onPressed: widget.onCancel,
            ),
            VelaPillButton(
              key: const Key('vela_style_block_confirm'),
              label: VelaL10n.common.confirm,
              variant: VelaButtonVariant.primary,
              size: VelaButtonSize.sm,
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }
}

class _SkillsSplitView extends StatelessWidget {
  const _SkillsSplitView({required this.libraryController});

  final LibraryController libraryController;

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final items = libraryController.filteredSkills;
    final active = libraryController.resolveEditorItem(
      libraryController.skills
          .where((k) => k.id == libraryController.activeSkillId)
          .firstOrNull,
      items.firstOrNull,
    );
    final batch = libraryController.batchMode;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 780;
        final list = ListView.separated(
          padding: const EdgeInsets.all(14),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, idx) {
            final item = items[idx];
            final selected = batch
                ? libraryController.selectedIds.contains(item.id)
                : item.id == active?.id;
            return VelaPaperCard(
              key: Key('vela_skill_card_${item.id}'),
              padding: const EdgeInsets.all(13),
              borderRadius: VelaRadius.md,
              highlighted: selected,
              onTap: () {
                if (batch) {
                  libraryController.toggleSelectItem(item.id);
                } else if (!isWide) {
                  libraryController.selectSkill(item.id);
                  final dirty = VelaDirtyTracker();
                  showVelaSideSheet<void>(
                    context: context,
                    title: item.name,
                    width: 460,
                    isDirty: () => dirty.isDirty,
                    builder: (_) => _SkillEditor(
                      key: ValueKey<String>(item.id),
                      skill: item,
                      libraryController: libraryController,
                      dirtyTracker: dirty,
                    ),
                  );
                } else if (item.id != active?.id) {
                  unawaited(() async {
                    if (await libraryController.confirmLeaveEditor()) {
                      libraryController.selectSkill(item.id);
                    }
                  }());
                }
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          item.name,
                          style: VelaTypography.editorialTitle(
                            fontSize: 14.5,
                            color: theme.ink,
                          ),
                        ),
                      ),
                      VelaStatusBadge(label: item.group),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.triggerHint,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: VelaTypography.ui(
                      fontSize: 12,
                      color: theme.inkSoft,
                    ),
                  ),
                ],
              ),
            );
          },
        );

        if (!isWide) return list;

        return Row(
          children: <Widget>[
            SizedBox(width: 280, child: list),
            const VelaHairlineDivider(axis: Axis.vertical),
            Expanded(
              child: active == null
                  ? const VelaEmptyState(title: '暂无 Agent 技艺')
                  : _SkillEditor(
                      key: ValueKey<String>(active.id),
                      skill: active,
                      libraryController: libraryController,
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// 极简 3 字段 Agent 技艺编辑器（名称 / 触发提示 / Markdown 正文）。
class _SkillEditor extends StatefulWidget {
  const _SkillEditor({
    super.key,
    required this.skill,
    required this.libraryController,
    this.dirtyTracker,
  });

  final SkillVm skill;
  final LibraryController libraryController;
  final VelaDirtyTracker? dirtyTracker;

  @override
  State<_SkillEditor> createState() => _SkillEditorState();
}

class _SkillEditorState extends State<_SkillEditor> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _triggerCtrl;
  late final TextEditingController _instructionsCtrl;
  final VelaDirtyTracker _localDirty = VelaDirtyTracker();
  late bool _enabled = widget.skill.enabled;
  bool _confirmingLeave = false;

  VelaDirtyTracker get _dirty => widget.dirtyTracker ?? _localDirty;

  String _currentSnapshot() => jsonEncode(<Object?>[
    _enabled,
    _nameCtrl.text,
    _triggerCtrl.text,
    _instructionsCtrl.text,
  ]);

  Future<bool> _confirmLeave() async {
    if (!_dirty.isDirty) return true;
    if (_confirmingLeave || !mounted) return false;
    _confirmingLeave = true;
    try {
      final discard = await confirmVelaDiscardChanges(context);
      if (discard) {
        _dirty.markClean();
      }
      return discard;
    } finally {
      _confirmingLeave = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.skill.name);
    _triggerCtrl = TextEditingController(text: widget.skill.triggerHint);
    _instructionsCtrl = TextEditingController(text: widget.skill.instructions);
    _dirty.bindSnapshot(_currentSnapshot);
    if (widget.dirtyTracker == null) {
      widget.libraryController.registerEditorGuard(
        _confirmLeave,
        isDirty: () => _dirty.isDirty,
      );
    }
  }

  @override
  void dispose() {
    if (widget.dirtyTracker == null) {
      widget.libraryController.unregisterEditorGuard(_confirmLeave);
    }
    _nameCtrl.dispose();
    _triggerCtrl.dispose();
    _instructionsCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: <Widget>[
        VelaPaperCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: VelaSectionTitle(
                      title: '个人技艺',
                      subtitle: '个人全局技艺，所有剧本共用',
                      icon: Icons.psychology_alt_outlined,
                    ),
                  ),
                  VelaPillButton(
                    key: const Key('vela_skill_save_btn'),
                    label: VelaL10n.common.save,
                    icon: Icons.check_rounded,
                    variant: VelaButtonVariant.primary,
                    size: VelaButtonSize.sm,
                    onPressed: () async {
                      final savingSnapshot = _dirty.captureSnapshot();
                      await widget.libraryController.saveSkill(
                        widget.skill.copyWith(
                          enabled: _enabled,
                          name: _nameCtrl.text.trim(),
                          triggerHint: _triggerCtrl.text.trim(),
                          instructions: _instructionsCtrl.text.trim(),
                        ),
                      );
                      if (mounted) {
                        _dirty.commitSnapshot(savingSnapshot);
                      }
                    },
                  ),
                ],
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('全局启用'),
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: '名称'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _triggerCtrl,
                decoration: const InputDecoration(labelText: '触发提示'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _instructionsCtrl,
                maxLines: 9,
                decoration: const InputDecoration(
                  labelText: 'Markdown 正文',
                  alignLabelWithHint: true,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
