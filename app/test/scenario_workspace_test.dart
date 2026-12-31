import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show AppExitResponse;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/pages/library/scenario_draft.dart';
import 'package:velaria/pages/library/scenario_workspace_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'design/test_helpers.dart';

class _Files extends FileSelectorPlatform {
  _Files(this.file);
  final File file;
  String? suggested;
  XFile? selection;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => selection;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    suggested = options.suggestedName;
    return FileSaveLocation(file.path);
  }
}

class _Gateway extends DemoVelariaGateway {
  List<String> locks = [];
  String? stage;
  Completer<void>? pending;
  final Map<String, Scenario> _mockPackages = <String, Scenario>{};

  @override
  Future<PackageExportResult> exportScenarioPackage({
    required String outputPath,
    String? scenarioId,
    Scenario? scenario,
  }) async {
    final target = scenario ?? (await listScenarios()).firstWhere((s) => s.id == scenarioId);
    final file = File(outputPath);
    if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
    final payload = utf8.encode(jsonEncode(target.toJson()));
    file.writeAsBytesSync(payload, flush: true);
    _mockPackages[file.path] = target;
    return PackageExportResult(
      path: file.path,
      assetCount: target.assetIds.length,
      byteSize: payload.length,
    );
  }

  @override
  Future<ScenarioPackagePreview> inspectScenarioPackage(String path) async {
    final target = _mockPackages[path]!;
    return ScenarioPackagePreview(
      title: target.title,
      workId: target.workId,
      version: target.version,
      summary: target.summary,
      hasUi: target.uiBundleAssetId != null,
      assetCount: target.assetIds.length,
      mediaOrigins: target.mediaOrigins,
    );
  }

  @override
  Future<Scenario> importScenarioPackage(
    String path, {
    ScenarioImportMode mode = ScenarioImportMode.copy,
    String? targetScenarioId,
  }) async {
    final target = _mockPackages[path]!;
    return putScenario(
      Scenario.fromJson({...target.toJson(), 'id': targetScenarioId ?? ''}),
    );
  }
  @override
  Future<ScenarioDraftResult> cocreateDraft(
    String idea, {
    String? profileId,
    String? stage,
    Scenario? currentScenario,
    List<String> lockedFields = const [],
  }) async {
    if (suggestion != null) return suggestion!;
    locks = lockedFields;
    this.stage = stage;
    await pending?.future;
    return ScenarioDraftResult(
      summary: '重写简介与作者',
      changedFields: const ['title', 'summary', 'author', 'world', 'cast'],
      scenario: Scenario.fromJson({
        ...currentScenario!.toJson(),
        'title': '改名',
        'summary': idea,
        'author': '建议作者',
        'cast': [],
        'world': const World(premise: '新前提', name: '新世界').toJson(),
      }),
    );
  }

  @override
  Future<List<ScenarioHealthIssue>> checkScenarioHealth(
    Scenario scenario,
  ) async => const [
    ScenarioHealthIssue(
      path: 'world.calendar.hour',
      severity: 'error',
      message: '时刻无效',
    ),
    ScenarioHealthIssue(
      path: 'trackers[0].key',
      severity: 'warning',
      message: '轨道提示',
    ),
  ];
  final calls = <String>[];
  List<String> preserved = [];
  ScenarioDraftResult? suggestion;
  final generation = Completer<StageStateVm>();
  String? session;
  @override
  Future<StageStateVm> sendMessage(
    String sessionId,
    String text, {
    sdk.CognitivePatch? prePatch,
    List<KvPatchItem> scenarioKvPatch = const <KvPatchItem>[],
    String? outcomeBrief,
    bool skipReply = false,
    String? directorPreviewId,
    DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    session = sessionId;
    calls.add('send');
    return generation.future;
  }

  @override
  Future<bool> stopGeneration(String sessionId) async {
    calls.add('stop $sessionId');
    return true;
  }

  @override
  Future<void> deleteSession(
    String sessionId, {
    List<String> preserveAssetIds = const [],
  }) async {
    preserved = preserveAssetIds;
    calls.add('delete $sessionId');
    await super.deleteSession(sessionId);
  }
}

Finder key(String value) => find.byKey(Key(value));
Future<void> tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> node(WidgetTester t, int i) => tap(t, key('node_$i'));
Future<void> enter(WidgetTester t, String id, String text) async {
  await t.ensureVisible(key(id));
  await t.enterText(key(id), text);
  await t.pumpAndSettle();
}

String read(WidgetTester t, String id) =>
    t.widget<TextField>(key(id)).controller!.text;

Future<_Gateway> _open(
  WidgetTester t, {
  double width = 1360,
  double height = 910,
  Scenario? initial,
  bool safeMode = false,
}) async {
  t.view.physicalSize = Size(width, height);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final g = _Gateway();
  await g.setSafeMode(safeMode);
  addTearDown(g.dispose);
  if (initial != null) await g.putScenario(initial);
  await t.pumpWidget(VelaApp(gateway: g));
  await t.pumpAndSettle();
  await tap(t, key('vela_nav_library'));
  await tap(t, find.text(initial == null ? '新建剧本' : '编辑'));
  expect(find.byType(ScenarioWorkspacePage), findsOneWidget);
  return g;
}

/// 轻量纯 Dart ZIP 条目读取器，用于在无原生库测试中读取真实 `.vela` 样例里的 `scenario.json`。
String _readZipEntryUtf8(File zipFile, String entryName) {
  final bytes = zipFile.readAsBytesSync();
  final bd = ByteData.sublistView(bytes);
  var offset = 0;
  while (offset + 30 <= bytes.length) {
    final sig = bd.getUint32(offset, Endian.little);
    if (sig != 0x04034b50) break;
    final method = bd.getUint16(offset + 8, Endian.little);
    final compressedSize = bd.getUint32(offset + 18, Endian.little);
    final nameLen = bd.getUint16(offset + 26, Endian.little);
    final extraLen = bd.getUint16(offset + 28, Endian.little);
    final nameStart = offset + 30;
    final name = utf8.decode(bytes.sublist(nameStart, nameStart + nameLen));
    final dataStart = nameStart + nameLen + extraLen;
    final dataEnd = dataStart + compressedSize;
    if (name == entryName) {
      final raw = bytes.sublist(dataStart, dataEnd);
      final decoded = method == 0
          ? raw
          : ZLibDecoder(raw: true).convert(raw);
      return utf8.decode(decoded);
    }
    offset = dataEnd;
  }
  throw StateError('ZIP 中未找到条目：$entryName');
}

void main() {
  testWidgets('宽屏实时预览独占右栏，连续编辑防抖 350ms，支持手动刷新和动作回执', (t) async {
    final gateway = await _open(t, width: 1120);
    await node(t, 3);
    await enter(t, 'draft.html', '<p>一</p>');
    final host = find.byType(MicroFrontendCardHost);
    expect(host, findsNothing);
    await tap(t, key('draft_preview'));
    MicroFrontendCardHost card() => t.widget<MicroFrontendCardHost>(host);
    expect(
      find.descendant(of: key('workspace_tools'), matching: host),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: host, matching: find.byType(Scrollable)),
      findsNothing,
    );
    expect(card().height, t.getSize(host).height);
    expect(t.getSize(key('workspace_tools')).width, 420);
    final rect = t.getRect(host);
    await t.enterText(key('draft.html'), '<p>二</p>');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.enterText(key('draft.html'), '<p>三</p>');
    await t.pump();
    await t.pump(const Duration(milliseconds: 349));
    expect(card().htmlSource, '<p>一</p>');
    await t.pump(const Duration(milliseconds: 1));
    expect(card().htmlSource, '<p>三</p>');
    expect(t.getRect(host), rect);
    final bridge = card().bridge as VelariaCardBridgeController;
    final script = await bridge.handleAsyncBridgeMessage(
      '{"type":"sendAction","text":"出发"}',
    );
    await t.pump();
    expect(script, contains('"ok":false'));
    expect(find.textContaining('预览未发送 · 出发'), findsOneWidget);
    expect(bridge.actionHistory, isEmpty);
    expect(gateway.calls, isEmpty);
    final previous = t.state(host);
    await tap(t, find.byTooltip('重新加载'));
    expect(t.state(host), isNot(same(previous)));
    await tap(t, find.text('AI 共创'));
    expect(host, findsNothing);
    await tap(
      t,
      find.descendant(of: key('workspace_tools'), matching: find.text('实时预览')),
    );
    expect(card().htmlSource, '<p>三</p>');
    await tap(t, find.byTooltip('收起侧栏'));
    expect(host, findsNothing);
    await tap(t, key('draft_preview'));
    expect(card().htmlSource, '<p>三</p>');
  });

  testWidgets('窗口退出可取消，确认退出等待试演清理', (t) async {
    final g = await _open(t);
    await enter(t, 'draft.title', '未保存');
    final cancelled = t.binding.handleRequestAppExit();
    await t.pumpAndSettle();
    await tap(t, find.text('继续编辑'));
    expect(await cancelled, AppExitResponse.cancel);
    expect(read(t, 'draft.title'), '未保存');
    await enter(t, 'opening_0', '开场');
    await tap(t, find.text('试演草稿'));
    final exit = t.binding.handleRequestAppExit();
    await t.pumpAndSettle();
    await tap(t, find.text('退出'));
    expect(await exit, AppExitResponse.exit);
    expect(g.calls.single, startsWith('delete '));
  });

  testWidgets('共创采纳异常轨道初值后可直接打开并保存', (t) async {
    final g = await _open(t);
    g.suggestion = const ScenarioDraftResult(
      changedFields: ['trackers'],
      scenario: Scenario(
        trackers: [
          sdk.TrackerDef(
            key: 'bag',
            kind: sdk.TrackerKind.list,
            initialValue: '药水',
          ),
          sdk.TrackerDef(
            key: 'score',
            kind: sdk.TrackerKind.counter,
            initialValue: false,
          ),
          sdk.TrackerDef(
            key: 'hp',
            kind: sdk.TrackerKind.bar,
            min: 3,
            initialValue: '三',
          ),
          sdk.TrackerDef(
            key: 'flag',
            kind: sdk.TrackerKind.bool,
            initialValue: 1,
          ),
          sdk.TrackerDef(
            key: 'day',
            kind: sdk.TrackerKind.enumValue,
            options: ['晴'],
            initialValue: '雨',
          ),
        ],
      ),
    );
    await enter(t, 'ai_idea', '补充玩法');
    await tap(t, find.text('生成建议'));
    await tap(t, find.text('全部采纳'));
    await node(t, 3);
    expect(read(t, 'trackers[0].initialValue'), '');
    await tap(t, find.text('保存'));
    expect(
      (await g.listScenarios()).single.trackers.map((e) => e.initialValue),
      [[], 0, 3, false, '晴'],
    );
  });

  testWidgets('五节点、体检定位、未保存返回保护与重复保存', (t) async {
    final g = await _open(t);
    expect(find.text('AI 共创助手'), findsOneWidget);
    await enter(t, 'draft.title', '旧灯');
    await tap(t, find.byType(BackButton));
    await tap(t, find.text('继续编辑'));
    expect(read(t, 'draft.title'), '旧灯');
    await node(t, 1);
    await tap(t, find.text('新增演员'));
    await enter(t, 'cast[0].name', '露');
    await node(t, 4);
    expect(find.text('演员 1'), findsOneWidget);
    await tap(t, find.text('执行 0-Token 体检'));
    expect(find.text('1 错误 · 1 警告'), findsOneWidget);
    await tap(t, find.text('时刻无效'));
    expect(find.text('启用世界'), findsOneWidget);
    await tap(t, find.text('1 错误 · 1 警告'));
    await tap(t, find.text('轨道提示'));
    expect(find.text('共享轨道'), findsOneWidget);
    await tap(t, find.text('保存'));
    await node(t, 0);
    await enter(t, 'draft.title', '新灯');
    await tap(t, find.text('保存'));
    expect((await g.listScenarios()).single.title, '新灯');
    expect((await g.listScenarios()).single.cast.single.name, '露');
  });

  testWidgets('六类轨道的初值类型、编辑、排序、提示开关与删除', (t) async {
    final g = await _open(t);
    await node(t, 3);
    const kinds = ['bar', 'counter', 'list', 'text', 'bool', 'enum'];
    for (final (i, kind) in kinds.indexed) {
      await tap(t, key('add_$kind'));
      await enter(t, 'trackers[$i].key', 'k$i');
      await enter(t, 'trackers[$i].label', '轨道$i');
    }
    await enter(t, 'trackers[0].min', '-10');
    await enter(t, 'trackers[0].max', '500');
    await enter(t, 'trackers[0].maxStep', '5.5');
    await enter(t, 'trackers[0].initialValue', '42');
    await enter(t, 'trackers[1].initialValue', '320');
    await enter(t, 'trackers[2].initialValue', '盐，灯');
    await enter(t, 'trackers[3].initialValue', '清晨');
    await tap(t, key('trackers[4].initialValue'));
    await enter(t, 'trackers[5].options', '东，西');
    await tap(t, key('trackers[2].injectInPrompt'));
    await tap(t, key('trackers[3].showInHud'));
    await tap(t, find.text('保存'));
    final rows = (await g.listScenarios()).single.trackers;
    expect(rows.map((e) => e.kind.value), kinds);
    expect(rows.map((e) => e.key), List.generate(6, (i) => 'k$i'));
    expect(rows.map((e) => e.initialValue), [
      42,
      320,
      ['盐', '灯'],
      '清晨',
      true,
      '东',
    ]);
    expect(
      (rows.first.min, rows.first.max, rows.first.maxStep),
      (-10, 500, 5.5),
    );
    expect(rows[2].injectInPrompt, isFalse);
    expect(rows[3].showInHud, isFalse);
    await tap(t, find.byTooltip('上移').at(1));
    expect(read(t, 'trackers[0].key'), 'k1');
    for (int i = 5; i >= 0; i--) {
      await tap(t, key('remove_tracker_$i'));
    }
    await tap(t, find.text('保存'));
    expect((await g.listScenarios()).single.trackers, isEmpty);
  });

  testWidgets('世界自定义历法及秘密实体、事实、线索保留结构并独立另存', (t) async {
    final g = await _open(
      t,
      initial: const Scenario(
        title: '历法',
        world: World(
          name: '港口',
          calendar: sdk.CalendarConfig(
            mode: sdk.CalendarMode.custom,
            monthLengths: [20, 30],
          ),
          seedEntities: [
            sdk.WorldSeedEntity(
              name: '船',
              kind: 'vessel',
              visibility: sdk.Visibility.secret,
            ),
          ],
          seedFacts: [
            sdk.WorldSeedFact(
              subject: '船',
              predicate: 'secret',
              value: '信',
              visibility: sdk.Visibility.secret,
            ),
          ],
          seedThreads: [
            sdk.Thread(
              id: 'thread',
              title: '离港',
              ownerEntityId: '船',
              visibility: sdk.Visibility.secret,
            ),
          ],
        ),
      ),
    );
    await node(t, 2);
    await enter(t, 'draft.world.calendar.monthLengths', '27,31,24');
    for (final entry in {
      'eraName': '雾历',
      'year': '5',
      'month': '2',
      'day': '4',
      'hour': '16',
      'minute': '32',
    }.entries) {
      await enter(t, 'draft.world.calendar.${entry.key}', entry.value);
    }
    await enter(t, 'draft.world.seedEntities[0].description', '轮船');
    await enter(t, 'draft.world.seedFacts[0].value', '卷轴');
    await enter(t, 'draft.world.seedThreads[0].title', '归航');
    await tap(t, find.text('存入个人素材库'));
    await tap(t, find.text('保存'));
    final w = (await g.listScenarios()).single.world!;
    expect(
      w.calendar.toJson(),
      const sdk.CalendarConfig(
        mode: sdk.CalendarMode.custom,
        monthLengths: [27, 31, 24],
        year: 5,
        month: 2,
        day: 4,
        hour: 16,
        minute: 32,
        eraName: '雾历',
      ).toJson(),
    );
    expect(w.seedEntities.single.kind, 'vessel');
    expect(w.seedFacts.single.value, '卷轴');
    expect(w.seedThreads.single.ownerEntityId, '船');
    expect([
      w.seedEntities.single.visibility,
      w.seedFacts.single.visibility,
      w.seedThreads.single.visibility,
    ], everyElement(sdk.Visibility.secret));
    expect((await g.listWorlds()).first.world.seedThreads.single.title, '归航');
  });

  testWidgets('主角预设、开幕预览、风格规则和内置技艺独立保存', (t) async {
    final g = await _open(t);
    await enter(t, 'draft.title', '商船');
    await tap(t, find.text('启用主角预设'));
    await enter(t, 'draft.defaultPlayerPreset.name', '水手');
    await enter(t, 'opening_0', '{{char}}问候{{user}}');
    expect(find.text('旁白问候水手'), findsOneWidget);
    await node(t, 3);
    await tap(t, find.text('添加风格'));
    await enter(t, 'draft.style.name', '极简');
    await enter(t, 'draft.style.instructions', '短句');
    await tap(t, key('draft.style.add_blocks'));
    await enter(t, 'draft.style.blocks[0].title', '节奏');
    await enter(t, 'draft.style.blocks[0].content', '略去重复');
    await tap(t, key('draft.style.blocks[0].enabled'));
    await tap(t, key('vela_style_assemble_btn'));
    await tap(t, find.text('叙述视角'));
    await tap(t, find.text('人物独立与高主动'));
    await tap(t, find.text('加入所选（1 轴 · 1 块）'));
    await tap(t, key('vela_style_axis_picker_pov'));
    await tap(t, find.text('第二人称').last);
    await tap(t, key('vela_style_axis_add'));
    await t.enterText(key('vela_style_axis_label_field'), '海风质感');
    await t.enterText(key('vela_style_axis_option_label_0'), '清淡');
    await t.enterText(key('vela_style_axis_option_label_1'), '浓烈');
    await tap(t, key('vela_style_axis_confirm'));
    await tap(t, key('draft.add_skills'));
    await enter(t, 'draft.skills[0].name', '观潮');
    await enter(t, 'draft.skills[0].triggerHint', '涨潮');
    await enter(t, 'draft.skills[0].instructions', '描写水位');
    await tap(t, find.text('保存'));
    final script = (await g.listScenarios()).single;
    expect(script.defaultPlayerPreset!.fixed, isTrue);
    expect(script.defaultPlayerPreset!.name, '水手');
    expect(script.openings.single, '{{char}}问候{{user}}');
    expect(script.style!.axes, hasLength(2));
    expect(script.style!.axes.first.id, 'pov');
    expect(script.style!.axes.first.selected, 'second');
    expect(script.style!.axes.last.label, '海风质感');
    expect(script.style!.blocks.last.id, 'character-integrity');
    expect(script.style!.blocks.first.enabled, isFalse);
    expect(script.style!.blocks.first.content, '略去重复');
    expect(script.skills.single.name, '观潮');
    expect(script.skills.single.triggerHint, '涨潮');
    expect((await g.listSkills()).any((e) => e.name == '观潮'), isFalse);
    await tap(t, key('draft.remove_skills0'));
    await tap(t, find.text('保存'));
    expect((await g.listScenarios()).single.skills, isEmpty);
  });

  testWidgets('AI 字段锁、逐项预览、部分采纳、撤销、放弃和全部采纳', (t) async {
    final g = await _open(
      t,
      initial: const Scenario(title: '灯塔', summary: '原简介'),
    );
    await tap(t, key('lock_title'));
    await tap(t, find.text('局部微调'));
    await enter(t, 'ai_idea', '雨夜');
    await tap(t, find.text('生成建议'));
    expect(g.locks, ['title']);
    expect(g.stage, 'patch');
    expect(key('diff_title'), findsNothing);
    expect(read(t, 'draft.summary'), '原简介');
    await tap(t, key('diff_author'));
    await tap(t, find.text('采纳所选'));
    expect(read(t, 'draft.summary'), '雨夜');
    expect(read(t, 'draft.author'), '');
    await tap(t, key('draft_undo'));
    expect(read(t, 'draft.summary'), '原简介');
    await tap(t, find.text('生成建议'));
    await tap(t, find.text('放弃'));
    expect(read(t, 'draft.summary'), '原简介');
    await tap(t, find.text('生成建议'));
    await tap(t, find.text('全部采纳'));
    expect(read(t, 'draft.title'), '灯塔');
    expect(read(t, 'draft.author'), '建议作者');
  });

  test('迟到共创结果不能覆盖手工修改、嵌套锁或被锁演员', () async {
    final g = _Gateway()..pending = Completer<void>();
    final shell = AppShellController(gateway: g);
    final lib = LibraryController(gateway: g, shell: shell);
    final draft = ScenarioDraft(
      lib,
      const Scenario(
        world: World(name: '旧世界', premise: '旧前提'),
        cast: [sdk.Character(id: 'a', name: '演员')],
      ),
    );
    draft.setIdea('补全');
    final result = draft.generate();
    draft.edit('title', '手写');
    draft.toggle('world.premise');
    draft.toggle('cast:a');
    g.pending!.complete();
    await result;
    draft.accept(all: true);
    expect(draft.scenario.world!.premise, '旧前提');
    expect(draft.scenario.world!.name, '新世界');
    expect(draft.scenario.title, '手写');
    expect(draft.scenario.cast.single.id, 'a');
    draft.dispose();
    lib.dispose();
    shell.dispose();
    await g.dispose();
  });

  testWidgets('复制演员后独立编辑并另存，原素材与剧本各自保留', (t) async {
    final g = await _open(t);
    final original = (await g.listCharacters()).first;
    await node(t, 1);
    await tap(t, find.text('从素材库复制'));
    await tap(t, find.text(original.name));
    expect(read(t, 'cast[0].name'), original.name);
    await enter(t, 'cast[0].name', '剧本中的演员');
    await tap(t, find.text('存入个人素材库'));
    final library = await g.listCharacters();
    expect(library.singleWhere((c) => c.id == original.id).name, original.name);
    final copy = library.singleWhere((c) => c.name == '剧本中的演员');
    expect(copy.id, isNot(original.id));
    await enter(t, 'cast[0].name', '只改本剧');
    await tap(t, find.text('保存'));
    final script = (await g.listScenarios()).single;
    expect(script.cast.single.name, '只改本剧');
    expect(script.leadCharacterId, script.cast.single.id);
    expect(script.cast.single.id, isNot(copy.id));
    expect(
      (await g.listCharacters()).singleWhere((c) => c.id == copy.id).name,
      '剧本中的演员',
    );
  });

  testWidgets('系统文件选择入口支持取消、.vela 和 HTML 导入', (t) async {
    final g = await _open(t);
    await tap(t, find.byType(BackButton));
    final previous = FileSelectorPlatform.instance;
    final dir = Directory.systemTemp.createTempSync('wave3b-import-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final files = _Files(File('${dir.path}/unused.vela'));
    FileSelectorPlatform.instance = files;
    addTearDown(() => FileSelectorPlatform.instance = previous);
    await tap(t, find.text('导入 .vela'));
    expect(await g.listScenarios(), isEmpty);
    final exportedPath = '${dir.path}/tide.vela';
    await g.exportScenarioPackage(
      outputPath: exportedPath,
      scenario: const Scenario(title: '潮', workId: 'tide', openings: ['潮汐']),
    );
    files.selection = XFile(exportedPath, name: 'tide.vela');
    await tap(t, find.text('导入 .vela'));
    expect(key('scenario_import_preview'), findsOneWidget);
    await tap(t, key('scenario_import_confirm'));
    await tap(t, find.text('编辑'));
    await node(t, 3);
    files.selection = XFile.fromData(
      utf8.encode('<p>船</p>'),
      path: 'ship.html',
    );
    await tap(t, find.text('导入 HTML'));
    expect(read(t, 'draft.html'), '<p>船</p>');
    await tap(t, key('draft_preview'));
    expect(find.byType(MicroFrontendCardHost), findsOneWidget);
    await tap(t, find.text('清除'));
    await t.pump(const Duration(milliseconds: 350));
    expect(find.byType(MicroFrontendCardHost), findsNothing);
    await tap(t, key('draft_undo'));
    expect(read(t, 'draft.html'), '<p>船</p>');
    await tap(t, find.text('保存'));
    final saved = (await g.listScenarios()).single;
    expect(
      utf8.decode((await g.readAssetBytes(saved.uiBundleAssetId!))!),
      '<p>船</p>',
    );
  });

  testWidgets('导出未保存草稿和 HTML，真实写入 .vela 文件', (t) async {
    final g = await _open(t);
    await enter(t, 'draft.title', '最新稿');
    await node(t, 3);
    await tap(t, key('add_bar'));
    await enter(t, 'draft.html', '<p>预览</p>');
    await tap(t, key('draft_preview'));
    expect(
      t
          .widget<MicroFrontendCardHost>(find.byType(MicroFrontendCardHost))
          .bridge
          .stateListenable
          .value['trackers'],
      hasLength(1),
    );
    final previous = FileSelectorPlatform.instance;
    final dir = Directory.systemTemp.createTempSync('wave3b-');
    final file = File('${dir.path}/test.vela');
    final files = _Files(file);
    FileSelectorPlatform.instance = files;
    addTearDown(() {
      FileSelectorPlatform.instance = previous;
      dir.deleteSync(recursive: true);
    });
    await t.runAsync(() async {
      await t.tap(key('draft_export'));
      for (int i = 0; i < 100; i++) {
        if (file.existsSync() && file.lengthSync() > 0) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pumpAndSettle();
    expect(files.suggested, '最新稿.vela');
    final preview = await g.inspectScenarioPackage(file.path);
    expect(preview.title, '最新稿');
    expect(preview.hasUi, isTrue);
    expect(preview.assetCount, 1);
    expect(await g.listScenarios(), isEmpty);
  });

  testWidgets('窄屏上传贴图、改名与复制、移除撤销、试演退出后仍可保存', (t) async {
    final g = await _open(t, width: 390);
    final previous = FileSelectorPlatform.instance;
    final files = _Files(File('unused'));
    FileSelectorPlatform.instance = files;
    addTearDown(() => FileSelectorPlatform.instance = previous);
    final messenger = t.binding.defaultBinaryMessenger;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await enter(t, 'draft.title', '航线');
    await enter(t, 'opening_0', '起航');
    await node(t, 3);
    await tap(t, find.text('上传贴图'));
    expect(key('uiAssets[0].name'), findsNothing);
    files.selection = XFile.fromData(kTestPngRed, path: 'map.png');
    await tap(t, find.text('上传贴图'));
    expect(read(t, 'uiAssets[0].name'), 'image_1');
    await enter(t, 'uiAssets[0].name', 'map_bg');
    await tap(t, find.byTooltip('复制引用代码'));
    expect(copied, 'Velaria.assetUrl(Velaria.getState().assets.map_bg)');
    await enter(t, 'draft.html', '<p>地图</p>');
    final host = find.byType(MicroFrontendCardHost);
    expect(host, findsNothing);
    await tap(t, key('draft_preview'));
    expect(
      find.ancestor(of: host, matching: find.byType(Scrollable)),
      findsNothing,
    );
    expect(
      t.widget<MicroFrontendCardHost>(host).height,
      t.getSize(host).height,
    );
    expect(t.getSize(host).height, greaterThan(350));
    final bridge = t
        .widget<MicroFrontendCardHost>(find.byType(MicroFrontendCardHost))
        .bridge;
    final asset = (bridge.getState()['assets'] as Map)['map_bg'] as String;
    expect(bridge.assetAccess!.allowedAssetIds(), contains(asset));
    Navigator.of(t.element(host)).pop();
    await t.pumpAndSettle();
    expect(host, findsNothing);
    await tap(t, find.byTooltip('移除贴图'));
    expect(key('uiAssets[0].name'), findsNothing);
    await tap(t, find.text('试演草稿'));
    await tap(t, find.text('返回编辑'));
    expect(g.preserved, contains(asset));
    await tap(t, key('draft_undo'));
    expect(read(t, 'uiAssets[0].name'), 'map_bg');
    await tap(t, find.text('保存'));
    expect((await g.listScenarios()).single.namedUiAssets, {'map_bg': asset});
    expect(t.takeException(), isNull);
  });

  testWidgets('窄屏试演退出先停止生成、清理临时会话并保持编辑位置', (t) async {
    final g = await _open(t, width: 390);
    final initial = await g.listSessions();
    await enter(t, 'draft.title', '试演');
    await enter(t, 'opening_0', '{{user}}的渡船来了');
    await node(t, 3);
    await tap(t, key('add_bar'));
    await enter(t, 'trackers[0].label', '船费');
    await enter(t, 'trackers[0].initialValue', '28');
    await enter(t, 'draft.html', '<p>渡船</p>');
    await node(t, 0);
    expect(read(t, 'opening_0'), '{{user}}的渡船来了');
    await node(t, 2);
    await tap(t, find.text('启用世界'));
    await enter(t, 'draft.world.name', '试演港');
    await tap(t, find.text('试演草稿'));
    expect(find.text('试演模式 · 退出即清理，不写入正式列表'), findsOneWidget);
    expect((await g.listSessions()).length, initial.length);
    await t.enterText(key('vela_stage_input_field'), '登船');
    await t.pump();
    await t.tap(key('vela_stage_send_btn'));
    await t.pump(const Duration(milliseconds: 50));
    final id = g.session!;
    final stage = await g.loadSession(id);
    expect(stage.session.snapshot!.sandbox, isTrue);
    expect(stage.trackers.single.label, '船费');
    expect(stage.trackers.single.numericValue, 28);
    expect(stage.microFrontendHtml, '<p>渡船</p>');
    expect(stage.passages.first.content, '我的渡船来了');
    expect(stage.session.snapshot!.scenarioSnapshot.world!.name, '试演港');
    await t.tap(find.text('返回编辑'));
    await t.pumpAndSettle();
    expect(g.calls, ['send', 'stop $id', 'delete $id']);
    expect(
      g.preserved,
      contains(stage.session.snapshot!.scenarioSnapshot.uiBundleAssetId),
    );
    expect(read(t, 'draft.world.name'), '试演港');
    expect(await g.listTrash(), isEmpty);
    expect(await g.listScenarios(), isEmpty);
    await expectLater(g.loadSession(id), throwsStateError);
    g.generation.complete(stage);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('真实内置剧本窄屏展开折叠项零崩溃，实体输入框可编辑，人设提示清晰', (t) async {
    final raw = _readZipEntryUtf8(
      File('../samples/重生高中之我的大脑有AI.vela'),
      'scenario.json',
    );
    final sample = Scenario.fromJson(jsonDecode(raw) as Map<String, Object?>);
    final g = await _open(t, width: 390, height: 844, initial: sample);

    // 切到「活态世界」并滚动展开「实体 1  林知遥」
    await node(t, 2);
    final entityTile = find.text('实体 1  林知遥');
    await tap(t, entityTile);
    expect(t.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);

    final nameKey = key('draft.world.seedEntities[0].name');
    final kindKey = key('draft.world.seedEntities[0].kind');
    await t.ensureVisible(nameKey);
    await t.pumpAndSettle();
    expect(nameKey, findsOneWidget);
    expect(kindKey, findsOneWidget);
    expect(t.getSize(nameKey).height, lessThan(100));
    expect(t.getSize(kindKey).height, lessThan(100));
    expect(read(t, 'draft.world.seedEntities[0].name'), '林知遥');
    expect(read(t, 'draft.world.seedEntities[0].kind'), 'person');

    // 编辑名称与类型并确认草稿更新
    await enter(t, 'draft.world.seedEntities[0].name', '林知遥·改');
    await enter(t, 'draft.world.seedEntities[0].kind', 'classmate');
    expect(t.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(read(t, 'draft.world.seedEntities[0].name'), '林知遥·改');
    expect(read(t, 'draft.world.seedEntities[0].kind'), 'classmate');

    // 切到「出场演员」验证默认露出核心文字字段，外观与配音默认折叠，展开后可编辑保存
    await node(t, 1);
    final actorNameField = key('cast[0].name');
    final actorAliasesField = key('cast[0].aliases');
    final profileField = key('cast[0].profile');
    expect(actorNameField, findsOneWidget);
    expect(actorAliasesField, findsOneWidget);
    await t.ensureVisible(profileField);
    await t.pumpAndSettle();
    expect(profileField, findsOneWidget);
    expect(
      t.widget<TextField>(profileField).decoration?.hintText,
      '角色人设（发给 AI）',
    );
    expect(find.text('常服'), findsNothing);
    expect(key('cast[0].voice.voiceId'), findsNothing);
    expect(find.text('声线 ID'), findsNothing);

    await tap(t, find.byKey(const ValueKey('cast[0].appearance_section')));
    expect(t.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(key('cast[0].appearance.description'), findsOneWidget);
    expect(find.text('常服'), findsOneWidget);
    expect(key('cast[0].appearance.avatarAssetId'), findsOneWidget);
    await enter(t, 'cast[0].appearance.description', '短发校服');
    expect(read(t, 'cast[0].appearance.description'), '短发校服');

    await tap(t, find.byKey(const ValueKey('cast[0].voice_section')));
    expect(t.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(key('cast[0].voice.voiceId'), findsOneWidget);
    await enter(t, 'cast[0].voice.voiceId', 'voice_demo');
    expect(read(t, 'cast[0].voice.voiceId'), 'voice_demo');
    expect(t.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);

    // 切到「玩法与界面」验证技艺折叠项（收起再展开）与轨道输入框零异常
    await node(t, 3);
    final skillTile = find.text('内置技艺 1  脑内未来终端法则');
    await tap(t, skillTile); // 初始展开（<=3 条），先收起
    await tap(t, skillTile); // 再展开
    final skillNameKey = key('draft.skills[0].name');
    await t.ensureVisible(skillNameKey);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(t.getSize(skillNameKey).height, lessThan(100));
    expect(read(t, 'draft.skills[0].name'), '脑内未来终端法则');

    final trackerLabelKey = key('trackers[0].label');
    await t.ensureVisible(trackerLabelKey);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(t.getSize(trackerLabelKey).height, lessThan(100));

    // 保存后校验世界实体与演员扩展字段改动落盘
    await tap(t, find.text('保存'));
    final saved = (await g.listScenarios()).single;
    expect(saved.world!.seedEntities.first.name, '林知遥·改');
    expect(saved.world!.seedEntities.first.kind, 'classmate');
    expect(saved.cast.first.appearance.description, '短发校服');
    expect(saved.cast.first.voice.voiceId, 'voice_demo');
    expect(t.takeException(), isNull);
  });

  testWidgets('工作台编辑保存保留 mediaOrigins，交付清单只读展示条数', (t) async {
    const origins = [
      'https://cdn.example.com/v1/',
      'https://assets.velaria.net/art/',
    ];
    final g = await _open(
      t,
      initial: const Scenario(
        workId: 'work_remote_keep',
        title: '雾港原稿',
        openings: ['潮声渐起'],
        mediaOrigins: origins,
      ),
    );
    await enter(t, 'draft.title', '雾港修订');
    await node(t, 4);
    expect(find.text('外部图床 2'), findsOneWidget);
    await tap(t, find.text('保存'));
    final saved = (await g.listScenarios()).single;
    expect(saved.title, '雾港修订');
    expect(saved.mediaOrigins, origins);
  });

  testWidgets('.vela 导入确认卡按需展示外部图床域名并在离线包为空时隐藏', (t) async {
    final g = await _open(t);
    await tap(t, find.byType(BackButton));

    final dir = Directory.systemTemp.createTempSync('velaria-import-origins-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final fileWithOrigins = File('${dir.path}/with_origins.vela');
    final fileOffline = File('${dir.path}/offline.vela');

    await g.exportScenarioPackage(
      outputPath: fileWithOrigins.path,
      scenario: const Scenario(
        workId: 'work_with_origins',
        title: '远海画廊',
        version: '1.2',
        summary: '含外部图床的剧本',
        openings: ['开幕'],
        mediaOrigins: [
          'https://cdn-primary-gallery.example.com/v1/',
          'https://assets-backup-mirror.velaria.net:8443/art/',
          'https://static-portraits-archive.example.org/pack/',
          'https://media-edge-fallback.example.net/v2/',
        ],
      ),
    );
    await g.exportScenarioPackage(
      outputPath: fileOffline.path,
      scenario: const Scenario(
        workId: 'work_offline',
        title: '离线故事',
        version: '1.0',
        openings: ['开幕'],
      ),
    );

    final prevPicker = FileSelectorPlatform.instance;
    final picker = _Files(fileWithOrigins);
    FileSelectorPlatform.instance = picker;
    addTearDown(() => FileSelectorPlatform.instance = prevPicker);

    // 1. 含外部图床的 .vela 完整展示全部域名（绝不截断）与本机独立缓存说明
    picker.selection = XFile(fileWithOrigins.path, name: 'with_origins.vela');
    await tap(t, find.text('导入 .vela'));
    expect(key('scenario_import_preview'), findsOneWidget);
    expect(key('scenario_import_media_origins'), findsOneWidget);
    final hostsTextFinder = find.text(
      '外部图床 · cdn-primary-gallery.example.com、assets-backup-mirror.velaria.net:8443、static-portraits-archive.example.org、media-edge-fallback.example.net',
    );
    expect(hostsTextFinder, findsOneWidget);
    final hostsText = t.widget<Text>(hostsTextFinder);
    expect(hostsText.maxLines, isNull);
    expect(hostsText.overflow, isNull);
    expect(find.text('按需缓存在本机独立目录，不进存档与同步'), findsOneWidget);
    await tap(t, find.text('取消'));

    // 2. 离线 .vela 无 mediaOrigins 时不显示任何占位
    picker.selection = XFile(fileOffline.path, name: 'offline.vela');
    await tap(t, find.text('导入 .vela'));
    expect(key('scenario_import_preview'), findsOneWidget);
    expect(key('scenario_import_media_origins'), findsNothing);
    expect(find.textContaining('外部图床'), findsNothing);
    await tap(t, find.text('取消'));
  });
}
