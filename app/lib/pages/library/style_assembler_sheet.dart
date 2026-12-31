import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';

export 'style_axes_editor.dart' show StyleAxes, StyleAxesManager;

typedef StyleAssembleResult = ({
  List<StyleAxisVm> axes,
  List<StyleBlockVm> blocks,
});

class StyleAssembleButton extends StatelessWidget {
  const StyleAssembleButton({
    super.key,
    required this.library,
    required this.style,
    required this.onAdd,
  });
  final LibraryController library;
  final StyleVm style;
  final ValueChanged<StyleAssembleResult> onAdd;

  @override
  Widget build(BuildContext context) => VelaPillButton(
    key: const Key('vela_style_assemble_btn'),
    label: '从组件库拼装',
    icon: Icons.dashboard_customize_outlined,
    variant: VelaButtonVariant.gold,
    size: VelaButtonSize.sm,
    onPressed: () async {
      final catalog = library.getStyleCatalog();
      final result = await showVelaSideSheet<StyleAssembleResult>(
        context: context,
        title: '从组件库拼装',
        width: 500,
        builder: (_) => FutureBuilder(
          future: catalog,
          builder: (_, snapshot) {
            if (snapshot.hasError) {
              return VelaEmptyState(title: '读取组件失败：${snapshot.error}');
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            return _Assembler(snapshot.requireData, style, library.styles);
          },
        ),
      );
      if (context.mounted && result != null) onAdd(result);
    },
  );
}

class _Assembler extends StatefulWidget {
  const _Assembler(this.catalog, this.draft, this.styles);
  final StyleCatalogVm catalog;
  final StyleVm draft;
  final List<StyleVm> styles;

  @override
  State<_Assembler> createState() => _AssemblerState();
}

class _AssemblerState extends State<_Assembler> {
  bool builtIn = true;
  final selectedAxes = <(String, int), StyleAxisVm>{};
  final selectedBlocks = <(String, int), StyleBlockVm>{};
  late final existingAxisIds = {for (final a in widget.draft.axes) a.id};
  late final existingBlockIds = {for (final b in widget.draft.blocks) b.id};

  void _insert() {
    // 预留所有内置 ID，混拼时仅给冲突的外部项改名。
    final usedAxes = {
      ...existingAxisIds,
      for (final e in selectedAxes.entries)
        if (e.key.$1.isEmpty) e.value.id,
    };
    final axesResult = <StyleAxisVm>[];
    for (final e in selectedAxes.entries) {
      final a = e.value;
      var id = a.id;
      if (e.key.$1.isNotEmpty) {
        final base = a.id.isEmpty ? 'axis' : a.id;
        var n = 1;
        while (id.isEmpty || !usedAxes.add(id)) {
          id = '${base}_${++n}';
        }
      }
      axesResult.add(a.copyWith(id: id));
    }

    final usedBlocks = {
      ...existingBlockIds,
      for (final e in selectedBlocks.entries)
        if (e.key.$1.isEmpty) e.value.id,
    };
    final blocksResult = <StyleBlockVm>[];
    for (final e in selectedBlocks.entries) {
      final b = e.value;
      var id = b.id;
      if (e.key.$1.isNotEmpty) {
        final base = b.id.isEmpty ? 'blk' : b.id;
        var n = 1;
        while (id.isEmpty || !usedBlocks.add(id)) {
          id = '${base}_${++n}';
        }
      }
      blocksResult.add(b.copyWith(id: id));
    }

    Navigator.pop<StyleAssembleResult>(context, (
      axes: axesResult,
      blocks: blocksResult,
    ));
  }

  Widget _axisEntry(
    (String, int) key,
    StyleAxisVm axis, {
    bool showAxisBadge = false,
  }) {
    final added = key.$1.isEmpty && existingAxisIds.contains(axis.id);
    final optionSummary = axis.options
        .map((o) => o.label)
        .where((s) => s.isNotEmpty)
        .join(' / ');
    return CheckboxListTile(
      key: ValueKey(('axis', key)),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: VelaTheme.of(context).teaGold,
      title: Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            axis.label.isEmpty ? axis.id : axis.label,
            style: VelaTypography.ui(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          if (showAxisBadge)
            const VelaStatusBadge(label: '控制轴', tone: VelaBadgeTone.neutral),
          if (added) const VelaStatusBadge(label: '已加入'),
        ],
      ),
      subtitle: Text(
        optionSummary.isEmpty ? '${axis.options.length} 个选项' : optionSummary,
        maxLines: key.$1.isEmpty ? null : 2,
        overflow: key.$1.isEmpty ? null : TextOverflow.ellipsis,
        style: VelaTypography.ui(
          fontSize: 12,
          color: VelaTheme.of(context).inkSoft,
        ),
      ),
      value: added || selectedAxes.containsKey(key),
      onChanged: added
          ? null
          : (v) => setState(() {
              if (v == true) {
                selectedAxes[key] = axis;
              } else {
                selectedAxes.remove(key);
              }
            }),
    );
  }

  Widget _blockEntry(
    (String, int) key,
    StyleBlockVm block,
    String summary, {
    bool recommended = false,
  }) {
    final added = key.$1.isEmpty && existingBlockIds.contains(block.id);
    return CheckboxListTile(
      key: ValueKey(('block', key)),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: VelaTheme.of(context).teaGold,
      title: Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            block.title,
            style: VelaTypography.ui(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          if (added)
            const VelaStatusBadge(label: '已加入')
          else if (recommended)
            const VelaStatusBadge(label: '推荐', tone: VelaBadgeTone.gold),
        ],
      ),
      subtitle: Text(
        summary,
        maxLines: key.$1.isEmpty ? null : 2,
        overflow: key.$1.isEmpty ? null : TextOverflow.ellipsis,
        style: VelaTypography.ui(
          fontSize: 12,
          color: VelaTheme.of(context).inkSoft,
        ),
      ),
      value: added || selectedBlocks.containsKey(key),
      onChanged: added
          ? null
          : (v) => setState(() {
              if (v == true) {
                selectedBlocks[key] = block;
              } else {
                selectedBlocks.remove(key);
              }
            }),
    );
  }

  String _submitLabel() {
    final a = selectedAxes.length;
    final b = selectedBlocks.length;
    if (a == 0 && b == 0) return '加入所选（0 项）';
    if (a > 0 && b > 0) return '加入所选（$a 轴 · $b 块）';
    if (a > 0) return '加入所选（$a 轴）';
    return '加入所选（$b 块）';
  }

  @override
  Widget build(BuildContext context) {
    final axes = widget.catalog.axes;
    final components = widget.catalog.components;
    final sources = widget.styles.where(
      (s) =>
          s.id != widget.draft.id && (s.axes.isNotEmpty || s.blocks.isNotEmpty),
    );
    final totalSelected = selectedAxes.length + selectedBlocks.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: VelaSegmentedSwitch<bool>(
              compact: true,
              value: builtIn,
              onChanged: (v) => setState(() => builtIn = v),
              options: [
                VelaSegmentOption(
                  value: true,
                  label: '内置组件（${axes.length} 轴 / ${components.length} 块）',
                ),
                const VelaSegmentOption(value: false, label: '从已有风格抽块'),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: SingleChildScrollView(
              key: ValueKey(builtIn),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (builtIn) ...[
                    if (axes.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 6),
                        child: VelaSectionTitle(
                          title: '内置控制轴（${axes.length} 轴）',
                        ),
                      ),
                      const VelaHairlineDivider(),
                      for (final (i, a) in axes.indexed) _axisEntry(('', i), a),
                    ],
                    for (final category
                        in components.map((c) => c.category).toSet()) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 16, bottom: 6),
                        child: VelaSectionTitle(title: category),
                      ),
                      const VelaHairlineDivider(),
                      for (final (i, c) in components.indexed)
                        if (c.category == category)
                          _blockEntry(
                            ('', i),
                            StyleBlockVm(
                              id: c.id,
                              title: c.title,
                              content: c.content,
                            ),
                            c.summary,
                            recommended: c.recommended,
                          ),
                    ],
                  ] else if (sources.isEmpty)
                    const VelaEmptyState(title: '其他风格暂无控制轴或规则块')
                  else
                    for (final s in sources)
                      ExpansionTile(
                        key: ValueKey(s.id),
                        tilePadding: EdgeInsets.zero,
                        title: Text(s.name),
                        children: [
                          for (final (i, a) in s.axes.indexed)
                            _axisEntry((s.id, i), a, showAxisBadge: true),
                          for (final (i, b) in s.blocks.indexed)
                            _blockEntry((s.id, i), b, b.content),
                        ],
                      ),
                ],
              ),
            ),
          ),
          const VelaHairlineDivider(),
          const SizedBox(height: 12),
          VelaPillButton(
            key: const Key('vela_style_assemble_submit'),
            label: _submitLabel(),
            variant: VelaButtonVariant.primary,
            onPressed: totalSelected == 0 ? null : _insert,
          ),
        ],
      ),
    );
  }
}
