import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInputFormatter;
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../../design/design.dart';
import '../../state/app_controller.dart';

typedef Fields = Map<String, Object?>;
typedef Edit = void Function(String field, Object? value);

Fields normalizeTracker(Fields row) {
  final value = row['initialValue'];
  final options = (row['options'] as List?) ?? const [];
  final initial = switch (sdk.TrackerKind.fromJson(row['kind'] as String)) {
    sdk.TrackerKind.list => value is List ? value : const [],
    sdk.TrackerKind.bar ||
    sdk.TrackerKind.counter => value is num ? value : row['min'] ?? 0,
    sdk.TrackerKind.bool => value is bool ? value : false,
    sdk.TrackerKind.enumValue =>
      options.contains(value) ? value : options.firstOrNull ?? '',
    sdk.TrackerKind.text => value is String ? value : '',
  };
  return initial == value ? row : {...row, 'initialValue': initial};
}

String localId(String kind) =>
    '${kind}_${DateTime.now().microsecondsSinceEpoch}';

void feedback(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Widget stackFields(List<Widget> children, {double gap = 12}) => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    for (final (i, child) in children.indexed) ...[
      if (i > 0) SizedBox(height: gap),
      child,
    ],
  ],
);

Widget pair(Widget left, Widget right) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Expanded(child: left),
    const SizedBox(width: 12),
    Expanded(child: right),
  ],
);

Widget smallButton(
  String label,
  IconData icon,
  VoidCallback? action, {
  Key? key,
  bool primary = false,
}) => VelaPillButton(
  key: key,
  label: label,
  icon: icon,
  size: VelaButtonSize.sm,
  variant: primary ? VelaButtonVariant.primary : VelaButtonVariant.secondary,
  onPressed: action,
);

Widget actionIcon(
  String label,
  IconData icon,
  VoidCallback? action, {
  Key? key,
}) => IconButton(
  key: key,
  tooltip: label,
  icon: Icon(icon, size: 19),
  onPressed: action,
);

/// 与草稿保持同步。仅外部替换（如撤销）更新控制器，保留输入法组字和选区。
class DraftText extends StatefulWidget {
  const DraftText(
    this.label,
    this.value,
    this.onChanged, {
    super.key,
    this.fieldKey,
    this.lines = 1,
    this.hint,
    this.suffix,
    this.error,
    this.numericPattern,
  });
  final String label, value;
  final String? hint, error;
  final RegExp? numericPattern;
  final ValueChanged<String> onChanged;
  final int lines;
  final Widget? suffix;
  final Key? fieldKey;
  @override
  State<DraftText> createState() => _DraftTextState();
}

class _DraftTextState extends State<DraftText> {
  late final controller = TextEditingController(text: widget.value);
  late final scrollController = ScrollController(keepScrollOffset: false);
  String? emitted;
  @override
  void didUpdateWidget(DraftText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value &&
        controller.text != widget.value &&
        emitted != controller.text) {
      controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
    emitted = null;
  }

  @override
  void dispose() {
    scrollController.dispose();
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: widget.fieldKey,
    controller: controller,
    scrollController: scrollController,
    inputFormatters: [
      if (widget.numericPattern case final pattern?)
        TextInputFormatter.withFunction(
          (before, after) =>
              !after.composing.isCollapsed || pattern.hasMatch(after.text)
              ? after
              : before,
        ),
    ],
    minLines: widget.lines,
    maxLines: widget.lines == 1 ? 1 : widget.lines + 6,
    decoration: InputDecoration(
      labelText: widget.label,
      hintText: widget.hint,
      alignLabelWithHint: true,
      suffixIcon: widget.suffix,
      errorText: widget.error,
    ),
    onChanged: (v) {
      emitted = v;
      widget.onChanged(v);
    },
  );
}

List<String> splitItems(String raw) => raw
    .split(RegExp('[,，、\\n]'))
    .map((e) => e.trim())
    .where((e) => e.isNotEmpty)
    .toList();

/// 只替换触及的字段，保留 SDK 对象的其余字段和列表顺序。
class FormFields {
  FormFields(this.data, this.edit, {this.prefix = ''});
  final Fields data;
  final Edit edit;
  final String prefix;
  Key key(String field) => Key('$prefix$field');
  FormFields nested(String field) => FormFields(
    data[field] as Fields,
    (k, v) => edit(field, {
      ...data[field] as Fields,
      k: v,
      if (field == 'defaultOutfit' && k == 'type' && v == 'custom')
        'value': (data[field] as Fields)['value'] ?? '',
    }),
    prefix: '$prefix$field.',
  );
  Widget text(
    String field,
    String label, {
    int lines = 1,
    Key? fieldKey,
    Widget? suffix,
    String? hint,
    bool nullable = false,
  }) => DraftText(
    label,
    data[field]?.toString() ?? '',
    (v) => edit(field, nullable && v.isEmpty ? null : v),
    fieldKey: fieldKey ?? key(field),
    lines: lines,
    suffix: suffix,
    hint: hint,
  );
  Widget items(
    String field,
    String label, {
    Key? fieldKey,
    bool numbers = false,
  }) {
    final values = data[field] is List ? data[field] as List : const [];
    return DraftText(
      label,
      values.join('，'),
      (v) {
        final entries = splitItems(v);
        edit(
          field,
          numbers ? entries.map((e) => int.tryParse(e) ?? 0).toList() : entries,
        );
      },
      fieldKey: fieldKey ?? key(field),
      hint: '逗号分隔',
      numericPattern: numbers ? RegExp(r'^[0-9，、,\s]*$') : null,
      error: numbers && values.any((v) => v <= 0) ? '请输入正整数' : null,
    );
  }

  Widget number(
    String field,
    String label, {
    bool decimal = false,
    bool required = false,
  }) => DraftText(
    label,
    data[field]?.toString() ?? '',
    (v) {
      final parsed = decimal ? num.tryParse(v) : int.tryParse(v);
      edit(
        field,
        parsed != null && parsed.isFinite
            ? parsed
            : required
            ? 0
            : null,
      );
    },
    fieldKey: key(field),
    numericPattern: decimal ? RegExp(r'^-?\d*\.?\d*$') : RegExp(r'^-?\d*$'),
  );
  Widget toggle(String field, String label) => SwitchListTile.adaptive(
    key: key(field),
    contentPadding: EdgeInsets.zero,
    dense: true,
    title: Text(label),
    value: data[field] == true,
    onChanged: (v) => edit(field, v),
  );
  Widget choice(String field, String label, Map<String, String> choices) =>
      DropdownButtonFormField<String>(
        key: ValueKey((prefix, field, data[field])),
        initialValue: choices.containsKey(data[field])
            ? data[field] as String
            : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final e in choices.entries)
            DropdownMenuItem(
              value: e.key,
              child: Text(e.value, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) {
          if (v != null) edit(field, v);
        },
      );
  Widget picture(LibraryController lib, String field, String label) =>
      PictureField(
        key: key(field),
        library: lib,
        id: data[field] as String?,
        label: label,
        onChanged: (v) => edit(field, v),
      );
  Widget list(
    String field,
    String label,
    Fields Function() create,
    Widget Function(FormFields row, int index) builder, {
    Widget? trailing,
    bool sortable = false,
  }) {
    final rows = (data[field] as List).cast<Fields>();
    void move(int i, int to) {
      final updated = rows.toList();
      updated.insert(to, updated.removeAt(i));
      edit(field, updated);
    }

    return stackFields([
      VelaSectionTitle(
        title: label,
        count: rows.length,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ?trailing,
            actionIcon(
              '添加$label',
              Icons.add_rounded,
              () => edit(field, [...rows, create()]),
              key: key('add_$field'),
            ),
          ],
        ),
      ),
      for (final (i, row) in rows.indexed)
        VelaPaperCard(
          key: ValueKey((
            prefix,
            field,
            row['id'] == null || row['id'] == '' ? i : row['id'],
          )),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: ExpansionTile(
            key: ValueKey((
              prefix,
              field,
              row['id'] == null || row['id'] == '' ? i : row['id'],
            )),
            dense: true,
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 14),
            initiallyExpanded:
                rows.length <= 3 ||
                (row['name'] ?? row['title'] ?? row['subject'] ?? '') == '',
            title: Text(
              '$label ${i + 1}  ${row['name'] ?? row['title'] ?? row['subject'] ?? ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            leading: row['visibility'] == 'secret'
                ? const Icon(Icons.visibility_off_outlined, size: 16)
                : null,
            children: [
              Row(
                children: [
                  const Spacer(),
                  if (sortable) ...[
                    actionIcon(
                      '上移',
                      Icons.arrow_upward,
                      i == 0 ? null : () => move(i, i - 1),
                    ),
                    actionIcon(
                      '下移',
                      Icons.arrow_downward,
                      i == rows.length - 1 ? null : () => move(i, i + 1),
                    ),
                  ],
                  actionIcon(
                    '删除$label',
                    Icons.delete_outline,
                    () => edit(field, rows.toList()..removeAt(i)),
                    key: key('remove_$field$i'),
                  ),
                ],
              ),
              Builder(
                builder: (_) => builder(
                  FormFields(
                    row,
                    (k, v) => edit(field, rows.toList()..[i] = {...row, k: v}),
                    prefix: '$prefix$field[$i].',
                  ),
                  i,
                ),
              ),
            ],
          ),
        ),
    ]);
  }
}

class AssetPortrait extends StatefulWidget {
  const AssetPortrait(
    this.lib,
    this.assetId,
    this.name, {
    super.key,
    this.width = 50,
    this.height = 60,
  });
  final LibraryController lib;
  final String? assetId;
  final String name;
  final double width, height;
  @override
  State<AssetPortrait> createState() => _AssetPortraitState();
}

class _AssetPortraitState extends State<AssetPortrait> {
  Future<Uint8List?>? read() => widget.assetId == null
      ? null
      : widget.lib.gateway.readAssetBytes(widget.assetId!);
  late Future<Uint8List?>? bytes = read();
  @override
  void didUpdateWidget(AssetPortrait oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assetId != widget.assetId) bytes = read();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    key: ValueKey(widget.assetId),
    future: bytes,
    builder: (_, snapshot) => VelaPortraitFrame(
      name: widget.name.isEmpty ? '未' : widget.name,
      width: widget.width,
      height: widget.height,
      shape: VelaPortraitShape.bookCover,
      image: snapshot.data == null
          ? null
          : ResizeImage(
              MemoryImage(snapshot.data!),
              width: (widget.width * 3).round(),
            ),
    ),
  );
}

class PictureField extends StatefulWidget {
  const PictureField({
    this.buttonOnly = false,
    this.allowAudio = false,
    super.key,
    required this.library,
    required this.id,
    required this.label,
    required this.onChanged,
  });
  final bool buttonOnly;
  final bool allowAudio;
  final LibraryController library;
  final String? id;
  final String label;
  final ValueChanged<String?> onChanged;
  @override
  State<PictureField> createState() => _PictureFieldState();
}

class _PictureFieldState extends State<PictureField> {
  static const _imageMimeByExt = <String, String>{
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'webp': 'image/webp',
    'gif': 'image/gif',
    'avif': 'image/avif',
    'bmp': 'image/bmp',
  };
  static const _uiExtraMimeByExt = <String, String>{
    'svg': 'image/svg+xml',
    'mp3': 'audio/mpeg',
    'ogg': 'audio/ogg',
    'wav': 'audio/wav',
    'webm': 'audio/webm',
    'm4a': 'audio/mp4',
    'aac': 'audio/aac',
    'flac': 'audio/flac',
  };

  bool busy = false;
  Future<void> pick() async {
    setState(() => busy = true);
    final original = widget.id;
    try {
      final allowedMimes = <String, String>{
        ..._imageMimeByExt,
        if (widget.allowAudio) ..._uiExtraMimeByExt,
      };
      final file = await openFile(
        acceptedTypeGroups: [
          if (widget.allowAudio)
            const XTypeGroup(
              label: '图片或音频',
              extensions: [
                'png',
                'jpg',
                'jpeg',
                'webp',
                'gif',
                'avif',
                'bmp',
                'svg',
                'mp3',
                'ogg',
                'wav',
                'webm',
                'm4a',
                'aac',
                'flac',
              ],
              mimeTypes: ['image/*', 'audio/*'],
            )
          else
            const XTypeGroup(
              label: '图片',
              extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'avif', 'bmp'],
              mimeTypes: ['image/*'],
            ),
        ],
      );
      if (file == null || !mounted) return;
      final ext = file.name.split('.').last.toLowerCase();
      final mime = allowedMimes[ext];
      if (mime == null || await file.length() > 64 * 1024 * 1024) {
        throw FormatException(
          widget.allowAudio ? '请选择 64 MiB 以内的图片或音频' : '请选择 64 MiB 以内的图片',
        );
      }
      final id = await widget.library.gateway.uploadAsset(
        await file.readAsBytes(),
        mime,
      );
      if (mounted && widget.id == original) widget.onChanged(id);
    } catch (e) {
      if (mounted) feedback(context, '上传失败 · $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final upload = smallButton(
      '${widget.id == null ? '上传' : '更换'}${widget.label}',
      Icons.add_photo_alternate_outlined,
      busy ? null : pick,
    );
    if (widget.buttonOnly) return upload;
    return Row(
      children: [
        AssetPortrait(widget.library, widget.id, widget.label),
        const SizedBox(width: 10),
        Expanded(
          child: Align(alignment: Alignment.centerLeft, child: upload),
        ),
        if (widget.id != null)
          actionIcon(
            '清除${widget.label}',
            Icons.close,
            busy ? null : () => widget.onChanged(null),
          ),
      ],
    );
  }
}

Widget identityFields(FormFields f, LibraryController lib) => stackFields([
  f.text('name', '姓名'),
  f.text('note', '简介与背景', lines: 3),
  f.text('appearance', '外貌（可选）', lines: 2),
  f.picture(lib, 'avatarAssetId', '头像'),
  f.picture(lib, 'referenceAssetId', '参考图'),
]);

Widget actorFields(
  FormFields f,
  LibraryController lib, {
  bool personal = false,
}) {
  final a = f.nested('appearance');
  final voice = f.nested('voice');
  final outfit = a.nested('defaultOutfit');
  final emotions = voice.data['emotionOverrides'] as Map;
  final name = f.text(
    'name',
    '姓名',
    fieldKey: personal ? const Key('vela_char_name_field') : null,
  );
  return stackFields([
    if (personal)
      pair(
        name,
        f.text('group', '分组', fieldKey: const Key('vela_char_group_field')),
      )
    else
      name,
    f.items(
      'aliases',
      '别名',
      fieldKey: personal ? const Key('vela_char_subtitle_field') : null,
    ),
    f.text(
      'profile',
      'Markdown 人设',
      lines: 5,
      hint: '角色人设（发给 AI）',
      fieldKey: personal ? const Key('vela_char_profile_field') : null,
    ),
    ExpansionTile(
      key: ValueKey('${f.prefix}appearance_section'),
      initiallyExpanded: false,
      dense: true,
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(top: 8, bottom: 8),
      title: const Text('外观与图集'),
      children: [
        stackFields([
          f.items('tags', '标签'),
          a.text('description', '外貌', lines: 3),
          outfit.choice('type', '常服', const {
            'inherit': '继承',
            'clear': '清空',
            'custom': '自定义',
          }),
          if (outfit.data['type'] == 'custom')
            outfit.text('value', '常服描述', lines: 2),
          a.picture(lib, 'avatarAssetId', '头像'),
          a.picture(lib, 'referenceAssetId', '参考图'),
        ]),
      ],
    ),
    ExpansionTile(
      key: ValueKey('${f.prefix}voice_section'),
      initiallyExpanded: false,
      dense: true,
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(top: 8, bottom: 8),
      title: const Text('配音声线'),
      children: [
        stackFields([
          voice.text('voiceId', '声线 ID', nullable: true),
          pair(
            voice.number('speed', '语速', decimal: true, required: true),
            voice.number('pitch', '音调', decimal: true, required: true),
          ),
          for (final key in emotions.keys.cast<String>())
            Builder(
              key: ValueKey(key),
              builder: (context) {
                final entry = emotions[key] as Fields;
                final override = FormFields(
                  entry,
                  (k, v) => voice.edit(
                    'emotionOverrides',
                    {
                      ...emotions,
                      key: {...entry, k: v},
                    }.cast<String, Object?>(),
                  ),
                  prefix: '${f.prefix}emotion.$key.',
                );
                return stackFields([
                  VelaSectionTitle(
                    title: key,
                    trailing: actionIcon(
                      '移除覆盖',
                      Icons.close,
                      () => voice.edit(
                        'emotionOverrides',
                        Map<String, Object?>.from(emotions)..remove(key),
                      ),
                    ),
                  ),
                  override.text('voiceId', '覆盖声线', nullable: true),
                  override.text('instructions', '情绪提示', nullable: true),
                  pair(
                    override.number('speed', '语速', decimal: true),
                    override.number('pitch', '音调', decimal: true),
                  ),
                ]);
              },
            ),
          Builder(
            builder: (context) => smallButton('添加情绪覆盖', Icons.add, () async {
              var value = '';
              final key = await showVelaModal<String>(
                context: context,
                title: '添加情绪覆盖',
                builder: (ctx) => stackFields([
                  TextField(
                    autofocus: true,
                    decoration: const InputDecoration(labelText: '情绪'),
                    onChanged: (v) => value = v.trim(),
                  ),
                  smallButton('添加', Icons.add, () => Navigator.pop(ctx, value)),
                ]),
              );
              if (key != null && key.isNotEmpty && !emotions.containsKey(key)) {
                voice.edit('emotionOverrides', {
                  ...Map<String, Object?>.from(emotions),
                  key: const sdk.VoiceEmotionOverride().toJson(),
                });
              }
            }),
          ),
        ]),
      ],
    ),
  ]);
}

Widget worldFields(FormFields f, {bool personal = false, Widget? premiseLock}) {
  final c = f.nested('calendar');
  Widget visibility(FormFields row) =>
      row.choice('visibility', '可见性', const {'public': '公开', 'secret': '秘密'});
  return stackFields([
    f.text('name', '世界名称'),
    if (personal) f.text('group', '分组'),
    f.text('premise', '世界前提', lines: 4, suffix: premiseLock),
    const VelaSectionTitle(title: '日历', icon: Icons.calendar_month_outlined),
    pair(
      c.choice('mode', '历法', const {
        'relative': '相对日',
        'gregorian': '公历',
        'custom': '自定义',
      }),
      c.text('eraName', '纪元', nullable: true),
    ),
    if (c.data['mode'] == 'custom')
      c.items('monthLengths', '每月天数', numbers: true),
    if (c.data['mode'] != 'relative')
      pair(
        c.number('year', '年', required: true),
        c.number('month', '月', required: true),
      ),
    c.number('day', '日', required: true),
    pair(
      c.number('hour', '时', required: true),
      c.number('minute', '分', required: true),
    ),
    f.list(
      'seedEntities',
      '实体',
      () => const sdk.WorldSeedEntity().toJson(),
      (r, i) => stackFields([
        pair(r.text('name', '名称'), r.text('kind', '类型')),
        r.text('description', '描述', lines: 2),
        visibility(r),
      ]),
    ),
    f.list(
      'seedFacts',
      '事实',
      () => const sdk.WorldSeedFact().toJson(),
      (r, i) => stackFields([
        pair(r.text('subject', '主体'), r.text('predicate', '属性')),
        r.text('value', '内容'),
        visibility(r),
      ]),
    ),
    f.list(
      'seedThreads',
      '线索',
      () => sdk.Thread(id: localId('thread')).toJson(),
      (r, i) => stackFields([
        pair(r.text('title', '标题'), r.text('kind', '类型')),
        r.text('summary', '摘要', lines: 2),
        r.text('triggerCondition', '触发条件'),
        r.text('ownerEntityId', '所属实体', nullable: true),
        r.items('involvedEntityIds', '相关实体'),
        r.text('deadline', '期限', nullable: true),
        r.number('dueWorldTime', '到期时间（分钟）'),
        r.choice('status', '进度', const {
          'open': '进行中',
          'resolved': '已解决',
          'dormant': '搁置',
          'abandoned': '已放弃',
        }),
        visibility(r),
      ]),
    ),
  ]);
}

class PersonalDraft extends ChangeNotifier {
  PersonalDraft(this.saved) : data = saved {
    dirty.bindSnapshot(() => jsonEncode(data));
  }

  Fields saved, data;
  final dirty = VelaDirtyTracker();
  bool busy = false;

  void sync(Fields initial) {
    if (!dirty.isDirty) {
      data = initial;
    } else if (data['group'] == saved['group']) {
      data = {...data, 'group': initial['group']};
    }
    saved = initial;
    dirty.commitSnapshot(jsonEncode(saved));
  }

  void edit(String field, Object? value) {
    data = {...data, field: value};
    notifyListeners();
  }

  void discard() {
    data = saved;
    dirty.markClean();
    notifyListeners();
  }

  Future<void> save(Future<void> Function(Fields) submit) async {
    if (busy) return;
    busy = true;
    final submitted = data;
    notifyListeners();
    try {
      await submit(submitted);
      saved = submitted;
      dirty.commitSnapshot(jsonEncode(submitted));
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}

/// 分区持有编辑快照。宽屏详情和窄屏抽屉只是同一份草稿的视图。
class PersonalSection extends StatefulWidget {
  const PersonalSection({
    super.key,
    required this.library,
    required this.builder,
  });
  final LibraryController library;
  final Widget Function(
    BuildContext,
    BoxConstraints,
    PersonalDraft Function(Fields),
  )
  builder;
  @override
  State<PersonalSection> createState() => _PersonalSectionState();
}

class _PersonalSectionState extends State<PersonalSection> {
  final drafts = <String, PersonalDraft>{};

  PersonalDraft draftFor(Fields initial) {
    final id = initial['id'] as String;
    drafts.removeWhere(
      (key, draft) => key != id && !draft.busy && !draft.dirty.isDirty,
    );
    return drafts.putIfAbsent(id, () => PersonalDraft(initial))..sync(initial);
  }

  @override
  void initState() {
    super.initState();
    widget.library.registerEditorGuard(
      leave,
      isDirty: () => drafts.values.any((d) => d.dirty.isDirty),
    );
  }

  Future<bool> leave() async {
    if (drafts.values.any((d) => d.busy)) return false;
    final dirty = drafts.values.where((d) => d.dirty.isDirty).toList();
    if (dirty.isEmpty) return true;
    if (!await confirmVelaDiscardChanges(context)) return false;
    for (final draft in dirty) {
      draft.discard();
    }
    return true;
  }

  @override
  void dispose() {
    widget.library.unregisterEditorGuard(leave);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        widget.builder(context, constraints, draftFor),
  );
}

class PersonalEditor extends StatelessWidget {
  const PersonalEditor({
    super.key,
    required this.draft,
    required this.saveKey,
    required this.save,
    required this.builder,
    this.actions,
  });
  final PersonalDraft draft;
  final Key saveKey;
  final Future<void> Function(Fields) save;
  final Widget Function(FormFields) builder;
  final List<Widget> Function(FormFields)? actions;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) {
      final f = FormFields(draft.data, draft.edit);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 6,
              children: [
                ...?actions?.call(f),
                smallButton(
                  '保存',
                  Icons.check_rounded,
                  draft.busy
                      ? null
                      : () async {
                          try {
                            await draft.save(save);
                          } catch (e) {
                            if (context.mounted) feedback(context, '保存失败 · $e');
                          }
                        },
                  key: saveKey,
                  primary: true,
                ),
              ],
            ),
          ),
          const VelaHairlineDivider(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: builder(f),
            ),
          ),
        ],
      );
    },
  );
}
