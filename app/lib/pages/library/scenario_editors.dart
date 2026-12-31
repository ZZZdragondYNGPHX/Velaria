import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import '../../widgets/director_widgets.dart';
import '../../widgets/engines/engines.dart';
import 'authoring_fields.dart';
import 'scenario_draft.dart';
import 'scenario_files.dart';
import 'style_assembler_sheet.dart';

class ScenarioEditor extends StatelessWidget {
  const ScenarioEditor(
    this.draft,
    this.node, {
    super.key,
    required this.htmlLoading,
    required this.htmlError,
    required this.onPreview,
  });
  final ScenarioDraft draft;
  final int node;
  final bool htmlLoading, htmlError;
  final VoidCallback onPreview;
  FormFields get f => FormFields(draft.data, draft.edit, prefix: 'draft.');
  Widget lock(String field) {
    final locked = draft.locks.contains(field);
    return actionIcon(
      '${locked ? '解锁' : '锁定'}${draft.label(field)}',
      locked ? Icons.lock_outline : Icons.lock_open_outlined,
      () => draft.toggle(field),
      key: Key('lock_$field'),
    );
  }

  Widget heading(String key) =>
      VelaSectionTitle(title: draft.label(key), trailing: lock(key));

  Widget overview() {
    final preset = draft.data['defaultPlayerPreset'] != null;
    final openings = (draft.data['openings'] as List).cast<String>();
    final cast = (draft.data['cast'] as List).cast<Fields>();
    final lead =
        cast
            .where((e) => e['id'] == draft.data['leadCharacterId'])
            .firstOrNull ??
        cast.firstOrNull;
    final player =
        (draft.data['defaultPlayerPreset'] as Fields?)?['name'] as String?;
    void move(int i, int to) {
      final next = openings.toList();
      next.insert(to, next.removeAt(i));
      draft.edit('openings', next);
    }

    return stackFields([
      f.text('title', '标题', suffix: lock('title')),
      pair(f.text('workId', '作品 ID'), f.text('version', '版本')),
      pair(f.text('author', '作者'), f.text('group', '分组')),
      f.text('summary', '简介', lines: 3, suffix: lock('summary')),
      f.items('tags', '标签'),
      f.picture(draft.lib, 'coverAssetId', '封面'),
      const VelaHairlineDivider(),
      heading('openings'),
      for (final (i, value) in openings.indexed)
        VelaPaperCard(
          child: stackFields([
            Row(
              children: [
                Expanded(child: Text('开幕 ${i + 1}')),
                actionIcon(
                  '上移',
                  Icons.arrow_upward,
                  i == 0 ? null : () => move(i, i - 1),
                ),
                actionIcon(
                  '下移',
                  Icons.arrow_downward,
                  i == openings.length - 1 ? null : () => move(i, i + 1),
                ),
                actionIcon(
                  '删除开幕白',
                  Icons.delete_outline,
                  () => draft.edit('openings', openings.toList()..removeAt(i)),
                ),
              ],
            ),
            DraftText(
              '开幕白',
              value,
              (v) => draft.edit('openings', openings.toList()..[i] = v),
              fieldKey: Key('opening_$i'),
              lines: 3,
              hint: '{{user}} 与 {{char}}',
            ),
            if (value.isNotEmpty)
              ExpansionTile(
                key: ValueKey('opening_preview_$i'),
                tilePadding: EdgeInsets.zero,
                dense: true,
                title: const Text('渲染预览'),
                initiallyExpanded: value.contains('{{') && value.length < 240,
                expandedAlignment: Alignment.centerLeft,
                children: [
                  SelectableText(
                    value
                        .replaceAll(
                          '{{user}}',
                          player == null || player.isEmpty ? '我' : player,
                        )
                        .replaceAll(
                          '{{char}}',
                          lead?['name'] as String? ?? '旁白',
                        ),
                  ),
                ],
              ),
          ]),
        ),
      smallButton(
        '添加开幕白',
        Icons.add,
        () => draft.edit('openings', [...openings, '']),
      ),
      const VelaHairlineDivider(),
      heading('defaultPlayerPreset'),
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: const Text('启用主角预设'),
        value: preset,
        onChanged: (v) => draft.edit(
          'defaultPlayerPreset',
          v ? const sdk.ScenarioPlayerPreset(fixed: true).toJson() : null,
        ),
      ),
      if (preset) ...[
        f.nested('defaultPlayerPreset').toggle('fixed', '固定主角'),
        identityFields(f.nested('defaultPlayerPreset'), draft.lib),
      ],
      const VelaSectionTitle(title: '推荐开局', icon: Icons.tune),
      f.choice('epistemicMode', '视角', const {
        'strict': '限知',
        'omniscient': '全知',
      }),
      f.toggle('enableAgentTools', '启用工具'),
      f.toggle('enableDirector', '片场导演'),
      DirectorNotesEditor(
        notes: ((draft.data['directorNotes'] as List?) ?? const [])
            .map((e) => sdk.DirectorNote.fromJson((e as Map).cast<String, Object?>()))
            .toList(growable: false),
        title: '剧本避雷便签',
        keyPrefix: 'scenario',
        onChanged: (notes) => draft.edit(
          'directorNotes',
          notes.map((n) => n.toJson()).toList(growable: false),
        ),
      ),
      f.toggle('autoExtractMemory', '自动史官'),
    ]);
  }

  Future<T?> pick<T>(
    BuildContext context,
    List<T> items,
    String Function(T) name,
  ) => showVelaModal<T>(
    context: context,
    title: '从素材库复制',
    builder: (ctx) => stackFields([
      if (items.isEmpty) const Text('暂无素材'),
      for (final item in items)
        ListTile(
          title: Text(name(item)),
          trailing: const Icon(Icons.copy_outlined),
          onTap: () => Navigator.pop(ctx, item),
        ),
    ]),
  );

  Future<void> store(BuildContext context, Future<void> Function() save) async {
    try {
      await save();
      if (context.mounted) feedback(context, '已存入个人素材库');
    } catch (e) {
      if (context.mounted) feedback(context, '保存失败 · $e');
    }
  }

  Widget castEditor(BuildContext context) {
    final lib = draft.lib;
    final cast = (draft.data['cast'] as List).cast<Fields>();
    void add(sdk.Character c) {
      final id = localId('actor');
      draft.apply({
        'cast': [
          ...cast,
          {...c.toJson(), 'id': id},
        ],
        if (cast.isEmpty) 'leadCharacterId': id,
      });
    }

    return stackFields([
      heading('cast'),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          smallButton(
            '新增演员',
            Icons.add,
            () => add(const sdk.Character()),
            primary: true,
          ),
          smallButton('从素材库复制', Icons.copy, () async {
            final c = await pick(context, lib.characters, (c) => c.name);
            if (c != null && context.mounted) add(c.toActor());
          }),
        ],
      ),
      for (final (i, actor) in cast.indexed)
        VelaPaperCard(
          key: ValueKey(actor['id']),
          child: stackFields([
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                smallButton(
                  draft.data['leadCharacterId'] == actor['id']
                      ? '领衔主演'
                      : '设为领衔主演',
                  draft.data['leadCharacterId'] == actor['id']
                      ? Icons.star
                      : Icons.star_outline,
                  draft.data['leadCharacterId'] == actor['id']
                      ? null
                      : () => draft.edit('leadCharacterId', actor['id']),
                ),
                lock('cast:${actor['id']}'),
                actionIcon('删除演员', Icons.delete_outline, () {
                  final next = cast.toList()..removeAt(i);
                  draft.apply({
                    'cast': next,
                    if (actor['id'] == draft.data['leadCharacterId'])
                      'leadCharacterId': next.firstOrNull?['id'],
                  });
                }),
              ],
            ),
            actorFields(
              FormFields(
                actor,
                (k, v) =>
                    draft.edit('cast', cast.toList()..[i] = {...actor, k: v}),
                prefix: 'cast[$i].',
              ),
              lib,
            ),
            smallButton(
              '存入个人素材库',
              Icons.library_add_outlined,
              () => store(
                context,
                () => lib.saveCharacter(
                  CharacterVm.fromActor(
                    sdk.Character.fromJson({...actor, 'id': localId('char')}),
                  ),
                  select: false,
                ),
              ),
            ),
          ]),
        ),
    ]);
  }

  Widget worldEditor(BuildContext context) {
    final lib = draft.lib;
    final world = draft.data['world'] as Fields?;
    return stackFields([
      heading('world'),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          if (world == null)
            smallButton(
              '启用世界',
              Icons.public,
              () => draft.edit('world', const sdk.World().toJson()),
              primary: true,
            ),
          smallButton('从素材库复制', Icons.copy, () async {
            final item = await pick(context, lib.worlds, (w) => w.name);
            if (item != null && context.mounted) {
              draft.edit('world', item.world.toJson());
            }
          }),
          if (world != null) ...[
            smallButton(
              '存入个人素材库',
              Icons.library_add_outlined,
              () => store(
                context,
                () => lib.saveWorld(
                  WorldVm(World.fromJson({...world, 'id': localId('world')})),
                  select: false,
                ),
              ),
            ),
            smallButton(
              '清空世界',
              Icons.delete_outline,
              () => draft.edit('world', null),
            ),
          ],
        ],
      ),
      if (world != null)
        worldFields(f.nested('world'), premiseLock: lock('world.premise')),
    ]);
  }

  Widget gameplay(BuildContext context) {
    final embedded = draft.data['style'] as Fields?;
    final style = embedded == null
        ? null
        : StyleVm.fromSdk(sdk.NarrativeStyle.fromJson(embedded));
    return stackFields([
      TrackerEditor(draft, lock('trackers')),
      const VelaHairlineDivider(),
      heading('style'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          smallButton(
            style != null ? '移除风格' : '添加风格',
            style != null ? Icons.remove : Icons.add,
            () => draft.edit(
              'style',
              style != null ? null : const sdk.NarrativeStyle().toJson(),
            ),
          ),
          smallButton('从素材库复制', Icons.copy, () async {
            final item = await pick(context, draft.lib.styles, (s) => s.name);
            if (item == null || !context.mounted) return;
            draft.edit(
              'style',
              item.copyWith(id: '', isDefault: false).toSdk().toJson(),
            );
          }),
        ],
      ),
      if (style != null) ...[
        f.nested('style').text('name', '风格名称'),
        f.nested('style').text('summary', '一句话摘要'),
        f.nested('style').text('instructions', '基础指令', lines: 3),
        StyleAxesManager(
          axes: style.axes,
          onChanged: (next) => f
              .nested('style')
              .edit('axes', [for (final a in next) a.toSdk().toJson()]),
        ),
        StyleAssembleButton(
          library: draft.lib,
          style: style,
          onAdd: (picked) => draft.edit(
            'style',
            style
                .copyWith(
                  axes: [...style.axes, ...picked.axes],
                  blocks: [...style.blocks, ...picked.blocks],
                )
                .toSdk()
                .toJson(),
          ),
        ),
        f
            .nested('style')
            .list(
              'blocks',
              '规则块',
              () =>
                  sdk.StyleBlock(id: localId('block'), enabled: true).toJson(),
              (r, _) => stackFields([
                r.text('title', '标题'),
                r.text('content', '规则', lines: 3),
                r.toggle('enabled', '启用'),
              ]),
              sortable: true,
            ),
      ],
      const VelaHairlineDivider(),
      const Text('仅在本剧本会话内生效'),
      f.list(
        'skills',
        '内置技艺',
        () => sdk.Skill(id: localId('skill'), enabled: true).toJson(),
        (r, _) => stackFields([
          r.text('name', '技艺名称'),
          r.text('triggerHint', '触发提示'),
          r.text('instructions', 'Markdown 正文', lines: 4),
          r.toggle('enabled', '启用'),
        ]),
        trailing: lock('skills'),
      ),
      const VelaHairlineDivider(),
      const VelaSectionTitle(title: '自定义界面', icon: Icons.code),
      if (htmlLoading)
        const LinearProgressIndicator()
      else ...[
        if (htmlError && !draft.data.containsKey('html'))
          const Text('原始 HTML 读取失败，未修改时保留原资产'),
        Wrap(
          spacing: 8,
          children: [
            smallButton('导入 HTML', Icons.file_open_outlined, () async {
              try {
                final html = await readScenarioHtmlFile();
                if (context.mounted && html != null) {
                  draft.apply({'html': html});
                }
              } catch (e) {
                if (context.mounted) feedback(context, '读取失败 · $e');
              }
            }),
            smallButton('清除', Icons.clear, () => draft.apply({'html': ''})),
          ],
        ),
        _UiAssets(draft),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            smallButton(
              '实时预览',
              Icons.visibility_outlined,
              onPreview,
              key: const Key('draft_preview'),
            ),
            Text('HTML ${draft.html.length} 字符 · 贴图 ${draft.uiAssets.length}'),
          ],
        ),
        DraftText(
          'HTML 源码',
          draft.html,
          (v) => draft.edit('html', v),
          fieldKey: const Key('draft.html'),
          lines: 5,
        ),
      ],
      const VelaHairlineDivider(),
      _DataAssetsSection(draft),
      _ScenarioScriptsSection(draft),
    ]);
  }

  @override
  Widget build(BuildContext context) => switch (node) {
    0 => overview(),
    1 => castEditor(context),
    2 => worldEditor(context),
    _ => gameplay(context),
  };
}

class TrackerEditor extends StatelessWidget {
  const TrackerEditor(this.draft, this.lock, {super.key});
  final ScenarioDraft draft;
  final Widget lock;
  static const kinds = {
    'bar': '数值条',
    'counter': '计数器',
    'list': '列表',
    'text': '文本',
    'bool': '布尔',
    'enum': '枚举',
  };

  @override
  Widget build(BuildContext context) {
    final rows = (draft.data['trackers'] as List)
        .cast<Fields>()
        .map(normalizeTracker)
        .toList();
    Object initial(String kind) => switch (kind) {
      'text' => '',
      'list' => <String>[],
      'bool' => false,
      'enum' => '低',
      _ => 0,
    };
    void add(String kind) {
      var n = rows.length + 1;
      while (rows.any((e) => e['key'] == 'track_$n')) {
        n++;
      }
      final tracker = sdk.TrackerDef(
        key: 'track_$n',
        label: kinds[kind]!,
        kind: sdk.TrackerKind.fromJson(kind),
        initialValue: initial(kind),
        options: kind == 'enum' ? ['低', '高'] : [],
        showInHud: true,
        min: kind == 'bar' ? 0 : null,
        max: kind == 'bar' ? 100 : null,
      );
      draft.edit('trackers', [...rows, tracker.toJson()]);
    }

    return stackFields([
      VelaSectionTitle(title: '共享轨道', count: rows.length, trailing: lock),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final entry in kinds.entries)
            smallButton(
              entry.value,
              Icons.add,
              () => add(entry.key),
              key: Key('add_${entry.key}'),
            ),
        ],
      ),
      for (final (i, row) in rows.indexed)
        Builder(
          builder: (ctx) {
            final kind = row['kind'] as String;
            void replace(Fields patch) =>
                draft.edit('trackers', rows.toList()..[i] = {...row, ...patch});
            final r = FormFields(row, (k, v) {
              if (k == 'kind' && v is String && v != kind) {
                final numeric = v == 'bar' || v == 'counter';
                final fromNumeric = kind == 'bar' || kind == 'counter';
                replace({
                  'kind': v,
                  if (row['label'] == kinds[kind]) 'label': kinds[v],
                  'initialValue': numeric && fromNumeric
                      ? row['initialValue']
                      : initial(v),
                  'min': numeric && fromNumeric
                      ? row['min']
                      : v == 'bar'
                      ? 0
                      : null,
                  'max': numeric && fromNumeric
                      ? row['max']
                      : v == 'bar'
                      ? 100
                      : null,
                  'maxStep': numeric && fromNumeric ? row['maxStep'] : null,
                  'options': v == 'enum' ? ['低', '高'] : <String>[],
                });
                return;
              }
              if (k == 'options' &&
                  v is List &&
                  !v.contains(row['initialValue'])) {
                replace({'options': v, 'initialValue': v.firstOrNull ?? ''});
              } else {
                replace({k: v});
              }
            }, prefix: 'trackers[$i].');
            void move(int to) {
              final next = rows.toList();
              next.insert(to, next.removeAt(i));
              draft.edit('trackers', next);
            }

            return VelaPaperCard(
              padding: const EdgeInsets.all(14),
              child: stackFields([
                Row(
                  children: [
                    Expanded(child: r.choice('kind', '轨道类型', kinds)),
                    actionIcon(
                      '上移',
                      Icons.arrow_upward,
                      i == 0 ? null : () => move(i - 1),
                    ),
                    actionIcon(
                      '下移',
                      Icons.arrow_downward,
                      i + 1 == rows.length ? null : () => move(i + 1),
                    ),
                    actionIcon(
                      '删除轨道',
                      Icons.delete_outline,
                      () => draft.edit('trackers', rows.toList()..removeAt(i)),
                      key: Key('remove_tracker_$i'),
                    ),
                  ],
                ),
                pair(r.text('key', '键'), r.text('label', '名称')),
                if (kind == 'bar' || kind == 'counter') ...[
                  pair(r.number('min', '下限'), r.number('max', '上限')),
                  pair(
                    r.number('maxStep', '每轮最大步长', decimal: true),
                    r.text('unit', '单位'),
                  ),
                ],
                if (kind == 'enum') r.items('options', '枚举选项'),
                switch (kind) {
                  'list' => r.items('initialValue', '初始列表'),
                  'text' => r.text('initialValue', '初始文本'),
                  'bool' => r.toggle('initialValue', '初始值'),
                  'enum' => r.choice('initialValue', '初始值', {
                    for (final v in (row['options'] as List).cast<String>())
                      v: v,
                  }),
                  _ => r.number('initialValue', '初始值', required: true),
                },
                r.toggle('showInHud', '在 HUD 显示'),
                r.toggle('injectInPrompt', '注入提示词'),
              ]),
            );
          },
        ),
    ]);
  }
}

const _kBitmapImageMimes = <String>{
  'image/png',
  'image/jpeg',
  'image/webp',
  'image/gif',
  'image/avif',
  'image/bmp',
};

class _UiAssets extends StatefulWidget {
  const _UiAssets(this.draft);
  final ScenarioDraft draft;

  @override
  State<_UiAssets> createState() => _UiAssetsState();
}

class _UiAssetsState extends State<_UiAssets> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String? _focusedRowKey;

  String _rowKey(int index, Fields row) =>
      'ui_asset_${row['imageAssetId']}_$index';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final rows = draft.uiAssets;
    final counts = <String, int>{};
    for (final row in rows) {
      final name = (row['name'] as String).trim();
      counts[name] = (counts[name] ?? 0) + 1;
    }
    final showSearch = rows.length > 12;
    final q = showSearch ? _query.trim().toLowerCase() : '';
    final filtered = <(int, Fields)>[
      for (final (i, row) in rows.indexed)
        if (q.isEmpty ||
            _rowKey(i, row) == _focusedRowKey ||
            (row['name'] as String).toLowerCase().contains(q))
          (i, row),
    ];
    final virtualized = rows.length > 8;

    return VelaPaperCard(
      padding: const EdgeInsets.all(12),
      child: stackFields([
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text('界面贴图资产（${rows.length}）'),
            PictureField(
              library: draft.lib,
              id: null,
              label: '贴图',
              buttonOnly: true,
              allowAudio: true,
              onChanged: (id) {
                if (id != null) {
                  if (_query.isNotEmpty || _focusedRowKey != null) {
                    _searchController.clear();
                    setState(() {
                      _query = '';
                      _focusedRowKey = null;
                    });
                  }
                  draft.addUiAsset(id);
                }
              },
            ),
          ],
        ),
        if (showSearch)
          TextField(
            key: const Key('ui_assets_search'),
            controller: _searchController,
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search_rounded, size: 18),
              hintText: '搜索贴图逻辑名',
              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
        if (virtualized)
          filtered.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Center(child: Text('没有匹配的贴图')),
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: ListView.builder(
                    key: const Key('ui_assets_list'),
                    shrinkWrap: true,
                    itemExtent: 64,
                    itemCount: filtered.length,
                    itemBuilder: (ctx, idx) {
                      final (origIndex, row) = filtered[idx];
                      final rk = _rowKey(origIndex, row);
                      return KeyedSubtree(
                        key: ValueKey(rk),
                        child: _entry(
                          ctx,
                          origIndex,
                          row,
                          rk,
                          counts,
                          compact: true,
                        ),
                      );
                    },
                  ),
                )
        else
          for (final (origIndex, row) in filtered)
            KeyedSubtree(
              key: ValueKey(_rowKey(origIndex, row)),
              child: _entry(
                context,
                origIndex,
                row,
                _rowKey(origIndex, row),
                counts,
              ),
            ),
      ]),
    );
  }

  Widget _entry(
    BuildContext context,
    int i,
    Fields row,
    String rowKey,
    Map<String, int> counts, {
    bool compact = false,
  }) {
    final draft = widget.draft;
    final assetId = row['imageAssetId'] as String;
    final name = row['name'] as String;
    final error = name.trim().isEmpty
        ? '请填写逻辑名'
        : name.runes.length > 64
        ? '最多 64 个字符'
        : counts[name.trim()]! > 1
        ? '名称重复'
        : null;
    final rowContent = Row(
      children: [
        _UiAssetPreviewBadge(
          lib: draft.lib,
          assetId: assetId,
          name: name,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Focus(
            onFocusChange: (hasFocus) {
              if (hasFocus) {
                if (_focusedRowKey != rowKey) {
                  setState(() => _focusedRowKey = rowKey);
                }
              } else if (_focusedRowKey == rowKey) {
                setState(() => _focusedRowKey = null);
              }
            },
            child: compact
                ? _CompactUiAssetNameField(
                    fieldKey: Key('uiAssets[$i].name'),
                    value: name,
                    error: error,
                    onChanged: (value) => draft.renameUiAsset(i, value),
                    onSubmitted: (_) {
                      if (_focusedRowKey == rowKey) {
                        setState(() => _focusedRowKey = null);
                      }
                    },
                  )
                : DraftText(
                    '逻辑名',
                    name,
                    (value) => draft.renameUiAsset(i, value),
                    fieldKey: Key('uiAssets[$i].name'),
                    hint: 'map_bg',
                    error: error,
                  ),
          ),
        ),
        actionIcon(
          '复制引用代码',
          Icons.content_copy,
          error != null
              ? null
              : () async {
                  final key =
                      RegExp(r'^[a-zA-Z_$][a-zA-Z0-9_$]*$').hasMatch(name)
                      ? '.$name'
                      : '[${encodeSafeInlineJson(name)}]';
                  try {
                    await Clipboard.setData(
                      ClipboardData(
                        text: 'Velaria.assetUrl(Velaria.getState().assets$key)',
                      ),
                    );
                    if (context.mounted) feedback(context, '引用代码已复制');
                  } catch (e) {
                    if (context.mounted) feedback(context, '复制失败 · $e');
                  }
                },
        ),
        actionIcon(
          '移除贴图',
          Icons.close,
          () {
            if (_focusedRowKey != null) {
              setState(() => _focusedRowKey = null);
            }
            draft.edit('uiAssets', draft.uiAssets.toList()..removeAt(i));
          },
        ),
      ],
    );
    return compact ? Center(child: rowContent) : rowContent;
  }
}

class _UiAssetPreviewBadge extends StatefulWidget {
  const _UiAssetPreviewBadge({
    required this.lib,
    required this.assetId,
    required this.name,
  });

  final LibraryController lib;
  final String assetId;
  final String name;

  @override
  State<_UiAssetPreviewBadge> createState() => _UiAssetPreviewBadgeState();
}

class _UiAssetPreviewBadgeState extends State<_UiAssetPreviewBadge> {
  late Future<AssetInfo?> _metaFuture = widget.lib.gateway.getAssetMeta(
    widget.assetId,
  );

  @override
  void didUpdateWidget(_UiAssetPreviewBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assetId != widget.assetId || oldWidget.lib != widget.lib) {
      _metaFuture = widget.lib.gateway.getAssetMeta(widget.assetId);
    }
  }

  static (IconData, String) _describeNonBitmap(String mime) {
    final lower = mime.toLowerCase();
    if (lower.startsWith('audio/')) {
      final subtype = lower.substring(6).toUpperCase();
      return (Icons.audiotrack_rounded, subtype == 'MPEG' ? 'MP3' : subtype);
    }
    if (lower == 'application/json') {
      return (Icons.data_object_rounded, 'JSON');
    }
    if (lower == 'image/svg+xml') {
      return (Icons.polyline_outlined, 'SVG');
    }
    return (Icons.insert_drive_file_outlined, 'FILE');
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    return FutureBuilder<AssetInfo?>(
      future: _metaFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: theme.surfaceAlt,
              borderRadius: VelaRadius.smAll,
              border: Border.all(color: theme.border),
            ),
            child: Icon(
              Icons.image_outlined,
              size: 16,
              color: theme.inkFaint,
            ),
          );
        }
        final info = snapshot.data;
        final mime = info?.mimeType.toLowerCase() ?? '';
        if (info != null && _kBitmapImageMimes.contains(mime)) {
          return AssetPortrait(
            widget.lib,
            widget.assetId,
            widget.name,
            width: 36,
            height: 36,
          );
        }
        final (icon, shortTag) = _describeNonBitmap(mime);
        final sizeText = info != null && info.byteLength > 0
            ? formatPackageBytes(info.byteLength)
            : '';
        final tooltipText = [
          if (info != null && info.mimeType.isNotEmpty) info.mimeType,
          if (sizeText.isNotEmpty) sizeText,
        ].join(' · ');
        return Tooltip(
          message: tooltipText.isEmpty ? shortTag : tooltipText,
          child: Row(
            key: Key('ui_asset_non_bitmap_${widget.assetId}'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: theme.surfaceAlt,
                  borderRadius: VelaRadius.smAll,
                  border: Border.all(color: theme.border),
                ),
                child: Icon(icon, size: 18, color: theme.teaGold),
              ),
              if (info != null && info.mimeType.isNotEmpty) ...[
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 108),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shortTag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: VelaTypography.mono(
                          fontSize: 10.5,
                          color: theme.ink,
                        ).copyWith(fontWeight: FontWeight.w600),
                      ),
                      if (sizeText.isNotEmpty)
                        Text(
                          sizeText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VelaTypography.mono(
                            fontSize: 10,
                            color: theme.inkSoft,
                          ),
                        ),
                    ],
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

class _CompactUiAssetNameField extends StatefulWidget {
  const _CompactUiAssetNameField({
    required this.fieldKey,
    required this.value,
    required this.error,
    required this.onChanged,
    this.onSubmitted,
  });

  final Key fieldKey;
  final String value;
  final String? error;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<_CompactUiAssetNameField> createState() =>
      _CompactUiAssetNameFieldState();
}

class _CompactUiAssetNameFieldState extends State<_CompactUiAssetNameField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value,
  );
  String? _emitted;

  @override
  void didUpdateWidget(_CompactUiAssetNameField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value &&
        _controller.text != widget.value &&
        _emitted != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
    _emitted = null;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: widget.fieldKey,
      controller: _controller,
      maxLines: 1,
      decoration: InputDecoration(
        isDense: true,
        labelText: '逻辑名',
        hintText: 'map_bg',
        errorText: widget.error,
        errorStyle: const TextStyle(fontSize: 10.5, height: 1.0),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      onChanged: (value) {
        _emitted = value;
        widget.onChanged(value);
      },
      onSubmitted: widget.onSubmitted,
    );
  }
}

class _DataAssetsSection extends StatefulWidget {
  const _DataAssetsSection(this.draft);
  final ScenarioDraft draft;

  @override
  State<_DataAssetsSection> createState() => _DataAssetsSectionState();
}

class _DataAssetsSectionState extends State<_DataAssetsSection> {
  bool _busy = false;

  Future<void> _importJson() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final picked = await readScenarioJsonFile();
      if (picked == null || !mounted) return;
      final id = await widget.draft.lib.gateway.uploadAsset(
        picked.bytes,
        'application/json',
      );
      if (!mounted) return;
      widget.draft.addDataAsset(id, suggestedName: picked.name);
    } catch (e) {
      if (mounted) feedback(context, '导入数据表失败 · $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final rows = draft.dataAssets;
    final counts = <String, int>{};
    for (final row in rows) {
      final name = (row['name'] as String? ?? '').trim();
      counts[name] = (counts[name] ?? 0) + 1;
    }
    return VelaPaperCard(
      key: const Key('scenario_data_assets_section'),
      padding: const EdgeInsets.all(12),
      child: stackFields([
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text('只读数据表（JSON）（${rows.length}）'),
            smallButton(
              '导入 JSON',
              Icons.data_object_rounded,
              _busy ? null : _importJson,
              key: const Key('import_data_asset_btn'),
            ),
          ],
        ),
        for (final (i, row) in rows.indexed)
          Builder(
            key: ValueKey('data_asset_${row['dataAssetId']}_$i'),
            builder: (ctx) {
              final assetId = row['dataAssetId'] as String? ?? '';
              final name = row['name'] as String? ?? '';
              final error = name.trim().isEmpty
                  ? '请填写逻辑名'
                  : name.runes.length > 64
                  ? '最多 64 个字符'
                  : (counts[name.trim()] ?? 0) > 1
                  ? '名称重复'
                  : null;
              return Row(
                children: [
                  _UiAssetPreviewBadge(
                    lib: draft.lib,
                    assetId: assetId,
                    name: name,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DraftText(
                      '逻辑名',
                      name,
                      (v) => draft.renameDataAsset(i, v),
                      fieldKey: Key('dataAssets[$i].name'),
                      hint: 'items',
                      error: error,
                    ),
                  ),
                  actionIcon(
                    '复制读取代码',
                    Icons.content_copy,
                    error != null
                        ? null
                        : () async {
                            try {
                              await Clipboard.setData(
                                ClipboardData(
                                  text:
                                      'await Velaria.data.get(${encodeSafeInlineJson(name)})',
                                ),
                              );
                              if (ctx.mounted) feedback(ctx, '读取代码已复制');
                            } catch (e) {
                              if (ctx.mounted) feedback(ctx, '复制失败 · $e');
                            }
                          },
                  ),
                  actionIcon(
                    '移除数据表',
                    Icons.close,
                    () => draft.removeDataAsset(i),
                    key: Key('remove_data_asset_$i'),
                  ),
                ],
              );
            },
          ),
      ]),
    );
  }
}

final Map<String, String> _kScenarioScriptEventChoices = <String, String>{
  for (final e in HookEventVm.values)
    if (e != HookEventVm.onQuickAction) e.wireValue: e.label,
};

class _ScenarioScriptsSection extends StatefulWidget {
  const _ScenarioScriptsSection(this.draft);
  final ScenarioDraft draft;

  @override
  State<_ScenarioScriptsSection> createState() =>
      _ScenarioScriptsSectionState();
}

class _ScenarioScriptsSectionState extends State<_ScenarioScriptsSection> {
  bool _busy = false;

  Future<void> _importJs() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final picked = await readScenarioScriptFile();
      if (picked == null || !mounted) return;
      final id = await widget.draft.lib.gateway.uploadAsset(
        picked.bytes,
        'text/javascript',
      );
      if (!mounted) return;
      widget.draft.addScript(
        scriptAssetId: id,
        suggestedId: picked.name,
        suggestedName: picked.name,
      );
    } catch (e) {
      if (mounted) feedback(context, '导入脚本失败 · $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = VelaTheme.of(context);
    final draft = widget.draft;
    final rows = draft.scripts;
    return VelaPaperCard(
      key: const Key('scenario_scripts_section'),
      padding: const EdgeInsets.all(12),
      child: stackFields([
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text('剧本脚本（JS）（${rows.length}）'),
            smallButton(
              '导入 JS',
              Icons.code_rounded,
              _busy ? null : _importJs,
              key: const Key('import_scenario_script_btn'),
            ),
          ],
        ),
        for (final (i, row) in rows.indexed)
          Builder(
            key: ValueKey('script_${row['id']}_${row['scriptAssetId']}_$i'),
            builder: (ctx) {
              final id = row['id'] as String? ?? '';
              final name = row['name'] as String? ?? '';
              final event =
                  row['event'] as String? ??
                  sdk.HookEvent.beforePromptAssemble.value;
              final order = row['order'] as int? ?? 0;
              final assetId = row['scriptAssetId'] as String? ?? '';
              final shortAsset = assetId.length > 8
                  ? assetId.substring(0, 8)
                  : assetId;
              return Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.surfaceAlt.withValues(alpha: 0.45),
                  borderRadius: VelaRadius.smAll,
                  border: Border.all(color: theme.border),
                ),
                child: stackFields([
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'ID: $id${shortAsset.isEmpty ? '' : ' · #$shortAsset'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VelaTypography.mono(
                            fontSize: 11,
                            color: theme.inkSoft,
                          ),
                        ),
                      ),
                      actionIcon(
                        '移除脚本',
                        Icons.close,
                        () => draft.removeScript(i),
                        key: Key('remove_script_$i'),
                      ),
                    ],
                  ),
                  pair(
                    DraftText(
                      '名称',
                      name,
                      (v) => draft.updateScript(
                        i,
                        {'name': v},
                        typingKey: 'scripts[$i].name',
                      ),
                      fieldKey: Key('scripts[$i].name'),
                      error: name.trim().isEmpty ? '请填写名称' : null,
                    ),
                    DraftText(
                      '顺序',
                      '$order',
                      (v) => draft.updateScript(
                        i,
                        {'order': int.tryParse(v.trim()) ?? 0},
                        typingKey: 'scripts[$i].order',
                      ),
                      fieldKey: Key('scripts[$i].order'),
                      numericPattern: RegExp(r'^-?\d*$'),
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    key: Key('scripts[$i].event'),
                    initialValue: _kScenarioScriptEventChoices.containsKey(event)
                        ? event
                        : sdk.HookEvent.beforePromptAssemble.value,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: '触发时机',
                      isDense: true,
                    ),
                    items: [
                      for (final entry in _kScenarioScriptEventChoices.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(
                            entry.value,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        draft.updateScript(i, {'event': v});
                      }
                    },
                  ),
                ], gap: 8),
              );
            },
          ),
      ]),
    );
  }
}

class HtmlPreview extends StatefulWidget {
  const HtmlPreview(
    this.source,
    this.scenario,
    this.read, {
    super.key,
    this.safeMode = false,
    this.onOpenSafetySettings,
  });
  final String source;
  final Scenario scenario;
  final Future<MicroImage?> Function(String) read;
  final bool safeMode;
  final VoidCallback? onOpenSafetySettings;
  @override
  State<HtmlPreview> createState() => _HtmlPreviewState();
}

class _HtmlPreviewState extends State<HtmlPreview> {
  Fields get state => {
    'sessionId': null,
    'workId': widget.scenario.workId,
    'headCommitId': '',
    'kvRevision': 0,
    'time': '第 1 日 00:00',
    '层数': 0,
    'suggestions': [],
    'entities': [],
    'claims': [],
    'threads': [],
    for (final t in widget.scenario.trackers) t.label: t.initialValue,
    'assets': widget.scenario.namedUiAssets,
    'dataAssets': widget.scenario.namedDataAssets,
    'trackers': [
      for (final t in widget.scenario.trackers)
        {
          'key': t.key,
          'label': t.label,
          'value': t.initialValue,
          'kind': t.kind.value,
          'unit': t.unit,
          'max': t.max,
        },
    ],
  };
  late final bridge = VelariaCardBridgeController(
    initialState: state,
    assetAccess: MicroAssetAccess(
      allowedAssetIds: () => widget.scenario.imageAssetIds,
      snapshotKey: () => widget.scenario,
      read: widget.read,
    ),
    actionBlockReason: ({required draft}) => '预览未发送',
  );
  late String html = widget.source;
  Timer? debounce;
  int revision = 0;

  void reload() {
    debounce?.cancel();
    setState(() {
      html = widget.source;
      revision++;
    });
  }

  @override
  void didUpdateWidget(HtmlPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    bridge.updateState(state);
    if (oldWidget.source == widget.source &&
        mapEquals(
          oldWidget.scenario.namedUiAssets,
          widget.scenario.namedUiAssets,
        ) &&
        mapEquals(
          oldWidget.scenario.namedDataAssets,
          widget.scenario.namedDataAssets,
        )) {
      return;
    }
    debounce?.cancel();
    // 只在编辑停顿后重载，兼容仅在启动时读取贴图或数据表的页面。
    debounce = Timer(const Duration(milliseconds: 350), reload);
  }

  @override
  void dispose() {
    debounce?.cancel();
    bridge.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            VelaStatusBadge(label: '贴图 ${widget.scenario.uiAssets.length}'),
            if (widget.scenario.dataAssets.isNotEmpty) ...[
              const SizedBox(width: 6),
              VelaStatusBadge(
                label: '数据表 ${widget.scenario.dataAssets.length}',
              ),
            ],
            if (widget.scenario.mediaOrigins.isNotEmpty) ...[
              const SizedBox(width: 6),
              VelaStatusBadge(
                label: '外部图床 ${widget.scenario.mediaOrigins.length}',
              ),
            ],
            const SizedBox(width: 8),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: bridge.actionReceipt,
                builder: (_, receipt, _) => Text(
                  receipt == null
                      ? '仅预览'
                      : '${receipt.error} · ${receipt.text}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
            actionIcon('重新加载', Icons.refresh, reload),
          ],
        ),
        Expanded(
          child: widget.safeMode
              ? Center(
                  child: SafeModeHtmlPlaceholder(
                    onOpenSettings: widget.onOpenSafetySettings,
                  ),
                )
              : html.trim().isEmpty
              ? const Center(child: Text('输入或导入 HTML'))
              : LayoutBuilder(
                  builder: (_, bounds) => MicroFrontendCardHost(
                    key: ValueKey(revision),
                    height: bounds.maxHeight,
                    htmlSource: html,
                    bridge: bridge,
                    title: '沙箱预览',
                    platformWebViewBuilder:
                        resolveVelariaPlatformWebViewBuilder(),
                  ),
                ),
        ),
      ],
    ),
  );
}
