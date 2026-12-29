import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;

import '../../app/theme.dart';
import '../../design/design.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import 'authoring_fields.dart';

const fieldNames = {
  'title': '标题',
  'summary': '简介',
  'workId': '作品 ID',
  'version': '版本',
  'author': '作者',
  'tags': '标签',
  'coverAssetId': '封面',
  'openings': '开幕白',
  'cast': '出场演员',
  'leadCharacterId': '领衔主演',
  'world': '活态世界',
  'world.premise': '世界前提',
  'trackers': '共享轨道',
  'skills': '内置技艺',
  'style': '叙事风格',
  'dataAssets': '只读数据表',
  'scripts': '剧本脚本',
  'defaultPlayerPreset': '主角预设',
  'enableAgentTools': '工具',
  'enableDirector': '片场导演',
  'directorNotes': '导演避雷便签',
  'autoExtractMemory': '自动史官',
  'epistemicMode': '视角',
};

/// 每次只替换编辑路径上的容器，历史记录共享未改动的分支。
class ScenarioDraft extends ChangeNotifier {
  ScenarioDraft(this.lib, Scenario initial)
    : data = initial.toJson(),
      id = initial.id {
    data['trackers'] = (data['trackers'] as List)
        .cast<Fields>()
        .map(normalizeTracker)
        .toList();
    saved = data;
  }
  final LibraryController lib;
  Fields data;
  late Fields saved;
  String id;
  final history = <Fields>[];
  final locks = <String>{};
  String? _typing;
  DateTime? _typedAt;
  String? originalHtml;
  String? _uploadedSource, _uploadedId;
  // 只比较编辑路径。未改动的子树复用引用，手动改回原值也能清除未保存标记。
  static bool _same(Object? a, Object? b) {
    if (a == b) return true;
    if (a is List && b is List && a.length == b.length) {
      for (var i = 0; i < a.length; i++) {
        if (!_same(a[i], b[i])) return false;
      }
      return true;
    }
    if (a is Map && b is Map && a.length == b.length) {
      return a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k]));
    }
    return false;
  }

  bool get dirty {
    if (identical(data, saved)) return false;
    if (html != (saved['html'] ?? originalHtml ?? '')) return true;
    return data.keys.any((k) => k != 'html' && !_same(data[k], saved[k]));
  }

  // 编辑中的 HTML 只在 materialize 时上传，尚未写回草稿字段。
  List<String> get preserveAssetIds => {
    ?_uploadedId,
    for (final fields in [data, ...history])
      ...Scenario.fromJson(fields).assetIds,
  }.toList();

  String get html => data['html'] as String? ?? originalHtml ?? '';
  String get title => data['title'] as String;
  Scenario get scenario => Scenario.fromJson({...data, 'id': id});
  List<Fields> get uiAssets => (data['uiAssets'] as List).cast<Fields>();
  List<Fields> get dataAssets =>
      ((data['dataAssets'] as List?) ?? const []).cast<Fields>();
  List<Fields> get scripts =>
      ((data['scripts'] as List?) ?? const []).cast<Fields>();

  void addUiAsset(String id) {
    final names = uiAssets.map((row) => (row['name'] as String).trim()).toSet();
    var index = 1;
    while (names.contains('image_$index')) {
      index++;
    }
    edit('uiAssets', [
      ...uiAssets,
      ScenarioUiAsset(name: 'image_$index', imageAssetId: id).toJson(),
    ]);
  }

  void renameUiAsset(int index, String name) {
    final next = uiAssets.toList();
    next[index] = {...next[index], 'name': name};
    edit('uiAssets', next, typingKey: 'uiAssets[$index].name');
  }

  void addDataAsset(String assetId, {String? suggestedName}) {
    final names = dataAssets
        .map((row) => (row['name'] as String? ?? '').trim())
        .toSet();
    final base = (suggestedName ?? '').trim();
    var name = base;
    if (name.isEmpty || name.runes.length > 64 || names.contains(name)) {
      final prefix = base.isNotEmpty && base.runes.length <= 56 ? base : 'data';
      var index = 1;
      while (names.contains('${prefix}_$index')) {
        index++;
      }
      name = '${prefix}_$index';
    }
    edit('dataAssets', [
      ...dataAssets,
      ScenarioDataAsset(name: name, dataAssetId: assetId).toJson(),
    ]);
  }

  void renameDataAsset(int index, String name) {
    final next = dataAssets.toList();
    next[index] = {...next[index], 'name': name};
    edit('dataAssets', next, typingKey: 'dataAssets[$index].name');
  }

  void removeDataAsset(int index) {
    edit('dataAssets', dataAssets.toList()..removeAt(index));
  }

  static String sanitizeScriptId(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^[^A-Za-z0-9]+'), '')
        .replaceAll(RegExp(r'\.+$'), '');
    if (cleaned.isEmpty) return '';
    final truncated = cleaned.length > 56 ? cleaned.substring(0, 56) : cleaned;
    return truncated.replaceAll(RegExp(r'\.+$'), '');
  }

  void addScript({
    required String scriptAssetId,
    String? suggestedId,
    String? suggestedName,
    sdk.HookEvent event = sdk.HookEvent.beforePromptAssemble,
    int order = 0,
  }) {
    final ids = scripts.map((row) => (row['id'] as String? ?? '').trim()).toSet();
    final baseId = sanitizeScriptId(suggestedId ?? suggestedName ?? '');
    var scriptId = baseId;
    if (scriptId.isEmpty || ids.contains(scriptId)) {
      final prefix = baseId.isNotEmpty ? baseId : 'script';
      var index = 1;
      while (ids.contains('${prefix}_$index')) {
        index++;
      }
      scriptId = '${prefix}_$index';
    }
    final rawName = (suggestedName ?? '').trim();
    final name = rawName.isNotEmpty && rawName.runes.length <= 64
        ? rawName
        : scriptId;
    edit('scripts', [
      ...scripts,
      ScenarioScript(
        id: scriptId,
        name: name,
        event: event,
        order: order,
        scriptAssetId: scriptAssetId,
      ).toJson(),
    ]);
  }

  void updateScript(int index, Fields patch, {String? typingKey}) {
    final next = scripts.toList();
    next[index] = {...next[index], ...patch};
    edit('scripts', next, typingKey: typingKey);
  }

  void removeScript(int index) {
    edit('scripts', scripts.toList()..removeAt(index));
  }

  void edit(String key, Object? value, {String? typingKey}) {
    final input = typingKey ?? (value is String ? key : null);
    final now = DateTime.now();
    final typing =
        input != null &&
        _typing == input &&
        _typedAt != null &&
        now.difference(_typedAt!).inMilliseconds < 750;
    apply({key: value}, record: !typing);
    _typing = input;
    _typedAt = now;
  }

  void apply(Fields fields, {bool record = true}) {
    _typing = null;
    if (record) {
      if (history.length >= 50) history.removeAt(0);
      history.add(data);
    }
    data = {...data, ...fields};
    notifyListeners();
  }

  void undo() {
    if (history.isEmpty) return;
    data = history.removeLast();
    _typing = null;
    notifyListeners();
  }

  void markSaved(Fields submitted, Scenario result) {
    id = result.id;
    _typing = null;
    saved = submitted;
    notifyListeners();
  }

  void toggle(String key) {
    if (!locks.remove(key)) locks.add(key);
    notifyListeners();
  }

  String label(String key) {
    if (key.startsWith('cast:')) {
      final actor = (data['cast'] as List)
          .cast<Fields>()
          .where((c) => c['id'] == key.substring(5))
          .firstOrNull;
      return actor?['name'] as String? ?? '演员';
    }
    return fieldNames[key] ?? key;
  }

  Future<Scenario> materialize(Fields snapshot) async {
    final source = snapshot['html'] as String?;
    var asset = snapshot['uiBundleAssetId'] as String?;
    if (source != null) {
      if (source.trim().isEmpty) {
        asset = null;
      } else if (_uploadedSource == source) {
        asset = _uploadedId;
      } else {
        final bytes = utf8.encode(source);
        if (bytes.length > 4 * 1024 * 1024) {
          throw const FormatException('HTML 超过 4 MiB');
        }
        asset = await lib.gateway.uploadAsset(bytes, 'text/html');
        _uploadedId = asset;
        _uploadedSource = source;
      }
    }
    return Scenario.fromJson({...snapshot, 'id': id, 'uiBundleAssetId': asset});
  }

  bool running = false;
  String stage = 'outline', idea = '';
  String? error;
  ScenarioDraftResult? result;
  Fields? _base;
  Fields _proposed = const {};
  final selected = <String>{};
  bool _disposed = false;
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> generate() async {
    if (running || idea.trim().isEmpty) return;
    running = true;
    error = null;
    _base = data;
    notifyListeners();
    try {
      result = await lib.gateway.cocreateDraft(
        idea.trim(),
        stage: stage,
        currentScenario: scenario,
        lockedFields: locks.toList(),
      );
      if (_disposed) return;
      _proposed = result!.scenario.toJson();
      selected
        ..clear()
        ..addAll(changes.keys);
    } catch (e) {
      error = '生成失败 · $e';
    } finally {
      running = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// 同时保护请求期间的手工修改、后加的锁和部分采纳时未选中的字段。
  Fields get changes {
    if (result == null) return {};
    final proposed = _proposed;
    final changes = <String, Object?>{};
    for (final key in result!.changedFields) {
      if (!fieldNames.containsKey(key) ||
          key == 'coverAssetId' ||
          locks.contains(key) ||
          (key == 'leadCharacterId' && locks.contains('cast')) ||
          data[key] != _base?[key]) {
        continue;
      }
      var next = proposed[key];
      if (key == 'trackers') {
        next = (next as List).cast<Fields>().map(normalizeTracker).toList();
      }
      if (key == 'world' && locks.contains('world.premise')) {
        if (next == null || data['world'] == null) continue;
        next = {
          ...next as Fields,
          'premise': (data['world'] as Fields)['premise'],
        };
      }
      if (key == 'cast') {
        final actors = (next as List).cast<Fields>().toList();
        for (final (i, actor) in (data[key] as List).cast<Fields>().indexed) {
          if (!locks.contains('cast:${actor['id']}')) continue;
          actors.removeWhere((c) => c['id'] == actor['id']);
          actors.insert(i.clamp(0, actors.length), actor);
        }
        next = actors;
      }
      if (!_same(next, data[key])) changes[key] = next;
    }
    return changes;
  }

  void setStage(String value) {
    stage = value;
    notifyListeners();
  }

  void setIdea(String value) {
    final changed = idea.trim().isEmpty != value.trim().isEmpty;
    idea = value;
    if (changed) notifyListeners();
  }

  void check(String key, bool value) {
    if (value) {
      selected.add(key);
    } else {
      selected.remove(key);
    }
    notifyListeners();
  }

  void discard() {
    error = null;
    result = null;
    _base = null;
    _proposed = const {};
    selected.clear();
    notifyListeners();
  }

  void accept({bool all = false}) {
    final patch = changes..removeWhere((k, _) => !all && !selected.contains(k));
    if (patch.isEmpty) return;
    final lead = patch.containsKey('leadCharacterId')
        ? patch['leadCharacterId']
        : data['leadCharacterId'];
    final actors = ((patch['cast'] ?? data['cast']) as List).cast<Fields>();
    if (lead != null && !actors.any((e) => e['id'] == lead)) {
      error = '请同时选择演员与领衔主演';
      notifyListeners();
      return;
    }
    error = null;
    discard();
    apply(patch);
  }
}

class CoCreatorPane extends StatelessWidget {
  const CoCreatorPane(this.draft, {super.key});
  final ScenarioDraft draft;

  String describe(Object? value) {
    if (value == null || value == '') return '无';
    if (value is bool) return value ? '启用' : '关闭';
    if (value is List) return value.map(describe).join('、');
    if (value is Map) {
      return value.entries
          .where(
            (e) =>
                e.value != null &&
                e.value != '' &&
                !const {
                  'createdAt',
                  'updatedAt',
                  'deletedAt',
                  'id',
                }.contains(e.key),
          )
          .map((e) => '${fieldNames[e.key] ?? e.key}  ${describe(e.value)}')
          .join('\n');
    }
    return value.toString();
  }

  Widget comparison(
    VelaTheme theme,
    String field,
    Object? before,
    Object? after,
  ) {
    // 只比较变化的分支，长内容仍可展开逐字核对。
    final minus = <String>[], plus = <String>[];
    void walk(Object? a, Object? b, String path) {
      if (a == b) return;
      if (a is Map && b is Map) {
        for (final key in {...a.keys, ...b.keys}) {
          walk(a[key], b[key], '$path${fieldNames[key] ?? key} ');
        }
      } else if (a is List && b is List) {
        for (int i = 0; i < a.length || i < b.length; i++) {
          walk(a.elementAtOrNull(i), b.elementAtOrNull(i), '$path${i + 1}. ');
        }
      } else {
        minus.add('$path${describe(a)}');
        plus.add('$path${describe(b)}');
      }
    }

    walk(before, after, '');
    final old = minus.join('\n'), next = plus.join('\n');
    final detail = stackFields([
      SelectableText(
        '原稿  $old',
        style: TextStyle(color: theme.inkSoft, fontSize: 13),
      ),
      SelectableText(
        '建议  $next',
        style: TextStyle(color: theme.teaGold, fontSize: 13),
      ),
    ]);
    if (old.length + next.length < 400 && minus.length < 5) return detail;
    return ExpansionTile(
      key: ValueKey('diff_detail_$field'),
      tilePadding: EdgeInsets.zero,
      title: Text(next, maxLines: 3, overflow: TextOverflow.ellipsis),
      children: [detail],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) {
      final t = VelaTheme.of(context);
      final result = draft.result;
      final changes = draft.changes;
      return ColoredBox(
        color: t.surface,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: stackFields([
            const VelaSectionTitle(
              title: 'AI 共创助手',
              icon: Icons.auto_awesome_outlined,
            ),
            if (draft.locks.isNotEmpty)
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: [
                  for (final k in draft.locks)
                    VelaStatusBadge(
                      label: draft.label(k),
                      icon: Icons.lock_outline,
                    ),
                ],
              ),
            if (draft.error != null)
              Text(draft.error!, style: TextStyle(color: t.danger)),
            if (result == null) ...[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entry in const {
                    'full': '整本生成',
                    'outline': '大纲定调',
                    'expand_cast': '扩写演员',
                    'expand_world': '扩写世界',
                    'patch': '局部微调',
                  }.entries)
                    VelaPillButton(
                      label: entry.value,
                      size: VelaButtonSize.sm,
                      variant: draft.stage == entry.key
                          ? VelaButtonVariant.gold
                          : VelaButtonVariant.ghost,
                      onPressed: draft.running
                          ? null
                          : () => draft.setStage(entry.key),
                    ),
                ],
              ),
              DraftText(
                '灵感或修改要求',
                draft.idea,
                draft.setIdea,
                fieldKey: const Key('ai_idea'),
                lines: 4,
              ),
              smallButton(
                draft.running ? '生成中…' : '生成建议',
                Icons.auto_awesome,
                draft.running || draft.idea.trim().isEmpty
                    ? null
                    : draft.generate,
                primary: true,
              ),
            ] else ...[
              Text(result.summary),
              if (changes.isEmpty) const Text('没有可采纳的变更'),
              for (final e in changes.entries)
                VelaPaperCard(
                  padding: const EdgeInsets.all(10),
                  child: stackFields([
                    CheckboxListTile(
                      key: Key('diff_${e.key}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(draft.label(e.key)),
                      value: draft.selected.contains(e.key),
                      onChanged: (v) => draft.check(e.key, v == true),
                    ),
                    comparison(t, e.key, draft.data[e.key], e.value),
                  ]),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  smallButton(
                    '全部采纳',
                    Icons.done_all,
                    changes.isEmpty ? null : () => draft.accept(all: true),
                    primary: true,
                  ),
                  smallButton(
                    '采纳所选',
                    Icons.done,
                    changes.keys.any(draft.selected.contains)
                        ? draft.accept
                        : null,
                  ),
                  TextButton(onPressed: draft.discard, child: const Text('放弃')),
                ],
              ),
            ],
          ]),
        ),
      );
    },
  );
}
