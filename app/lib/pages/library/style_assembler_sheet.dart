import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../settings/media_atelier_widgets.dart';

class StyleAxes extends StatelessWidget {
  const StyleAxes(this.value, this.onChanged, {super.key});
  final StyleControlsVm value;
  final ValueChanged<StyleControlsVm> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget axis<T extends Enum>(
      String label,
      T selected,
      List<T> options,
      List<String> labels,
      StyleControlsVm Function(T) update,
    ) => DropdownButtonFormField<T>(
      key: ValueKey((label, selected)),
      isExpanded: true,
      initialValue: selected,
      decoration: InputDecoration(labelText: label, isDense: true),
      items: [
        for (final (i, item) in options.indexed)
          DropdownMenuItem(value: item, child: Text(labels[i])),
      ],
      onChanged: (item) {
        if (item != null) onChanged(update(item));
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AtelierResponsiveRow(
          breakpoint: 380,
          children: [
            axis(
              '人称',
              value.pov,
              sdk.NarrativePov.values,
              ['跟随剧本', '第一人称', '第二人称', '第三人称'],
              (v) => StyleControlsVm(
                pov: v,
                pace: value.pace,
                length: value.length,
                agency: value.agency,
              ),
            ),
            axis(
              '推进速度',
              value.pace,
              sdk.NarrativePace.values,
              ['自适应', '慢推进', '标准', '快推进'],
              (v) => StyleControlsVm(
                pov: value.pov,
                pace: v,
                length: value.length,
                agency: value.agency,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        AtelierResponsiveRow(
          breakpoint: 380,
          children: [
            axis(
              '篇幅',
              value.length,
              sdk.NarrativeLength.values,
              ['自适应', '简短', '适中', '细写'],
              (v) => StyleControlsVm(
                pov: value.pov,
                pace: value.pace,
                length: v,
                agency: value.agency,
              ),
            ),
            axis(
              '玩家授权',
              value.agency,
              sdk.PlayerAgency.values,
              ['严格保留', '轻承接', '授权扩写'],
              (v) => StyleControlsVm(
                pov: value.pov,
                pace: value.pace,
                length: value.length,
                agency: v,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class StyleAssembleButton extends StatelessWidget {
  const StyleAssembleButton({
    super.key,
    required this.library,
    required this.style,
    required this.onAdd,
  });
  final LibraryController library;
  final StyleVm style;
  final ValueChanged<List<StyleBlockVm>> onAdd;

  @override
  Widget build(BuildContext context) => VelaPillButton(
    key: const Key('vela_style_assemble_btn'),
    label: '从组件库拼装',
    icon: Icons.dashboard_customize_outlined,
    variant: VelaButtonVariant.gold,
    size: VelaButtonSize.sm,
    onPressed: () async {
      final catalog = library.getStyleCatalog();
      final result = await showVelaSideSheet<List<StyleBlockVm>>(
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
  final selected = <(String, int), StyleBlockVm>{};
  late final existing = {for (final b in widget.draft.blocks) b.id};

  void _insert() {
    // 预留所有内置 ID，混拼时仅给冲突的外部块改名。
    final used = {
      ...existing,
      for (final e in selected.entries)
        if (e.key.$1.isEmpty) e.value.id,
    };
    final result = <StyleBlockVm>[];
    for (final e in selected.entries) {
      final b = e.value;
      var id = b.id;
      if (e.key.$1.isNotEmpty) {
        var n = 1;
        while (id.isEmpty || !used.add(id)) {
          id = '${b.id}_${++n}';
        }
      }
      result.add(b.copyWith(id: id));
    }
    Navigator.pop(context, result);
  }

  Widget _entry(
    (String, int) key,
    StyleBlockVm block,
    String summary, {
    bool recommended = false,
  }) {
    final added = key.$1.isEmpty && existing.contains(block.id);
    return CheckboxListTile(
      key: ValueKey(key),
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
      value: added || selected.containsKey(key),
      onChanged: added
          ? null
          : (v) => setState(() {
              if (v == true) {
                selected[key] = block;
              } else {
                selected.remove(key);
              }
            }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final components = widget.catalog.components;
    final sources = widget.styles.where(
      (s) => s.id != widget.draft.id && s.blocks.isNotEmpty,
    );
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
                  label: '内置组件（${components.length} 块）',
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
                  if (builtIn)
                    for (final category
                        in components.map((c) => c.category).toSet()) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 16, bottom: 6),
                        child: VelaSectionTitle(title: category),
                      ),
                      const VelaHairlineDivider(),
                      for (final (i, c) in components.indexed)
                        if (c.category == category)
                          _entry(
                            ('', i),
                            StyleBlockVm(
                              id: c.id,
                              title: c.title,
                              content: c.content,
                            ),
                            c.summary,
                            recommended: c.recommended,
                          ),
                    ]
                  else if (sources.isEmpty)
                    const VelaEmptyState(title: '其他风格暂无规则块')
                  else
                    for (final s in sources)
                      ExpansionTile(
                        key: ValueKey(s.id),
                        tilePadding: EdgeInsets.zero,
                        title: Text(s.name),
                        children: [
                          for (final (i, b) in s.blocks.indexed)
                            _entry((s.id, i), b, b.content),
                        ],
                      ),
                ],
              ),
            ),
          ),
          const VelaHairlineDivider(),
          const SizedBox(height: 12),
          VelaPillButton(
            label: '加入所选（${selected.length} 块）',
            variant: VelaButtonVariant.primary,
            onPressed: selected.isEmpty ? null : _insert,
          ),
        ],
      ),
    );
  }
}
