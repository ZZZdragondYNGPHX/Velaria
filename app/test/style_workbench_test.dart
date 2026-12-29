import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interactive_client/interactive_client.dart' as sdk;
import 'package:velaria/app/app.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/pages/library/styles_skills_section.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/micro_frontend_bridge.dart';

Finder key(String name) => find.byKey(Key(name));
Finder field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);
Future<void> tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target.last);
  await t.pumpAndSettle();
  await t.tap(target.last);
  await t.pumpAndSettle();
}

Future<void> open(
  WidgetTester t,
  DemoVelariaGateway gw, {
  double width = 1280,
  bool stage = false,
}) async {
  t.view.physicalSize = Size(width, 844);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  addTearDown(gw.dispose);
  await t.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: stage));
  await t.pumpAndSettle();
  if (stage) return;
  await tap(t, key('vela_nav_library'));
  await tap(t, find.text('素材库'));
  await tap(t, find.text(VelaL10n.library.stylesAndSkills));
}

class _Files extends FileSelectorPlatform {
  _Files(this.file);
  final File file;
  String? suggested;
  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    suggested = options.suggestedName;
    return FileSaveLocation(file.path);
  }

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => XFile.fromData(file.readAsBytesSync(), path: file.path);
}

class _Delayed extends DemoVelariaGateway {
  final pending = Completer<StyleVm>();
  int count = 0;
  final stopped = <String>[];
  @override
  Future<bool> stopMedia(String taskId) async {
    stopped.add(taskId);
    return true;
  }

  final review = Completer<StyleReviewVm>();
  @override
  Future<StyleReviewVm> reviewStyleDrift(
    String sessionId, {
    int turns = 5,
    String? profileId,
  }) async {
    if (turns == 3) return review.future;
    return StyleReviewVm(summary: '抽查 $turns 轮', keep: const ['节奏自然']);
  }

  @override
  Future<StyleVm> extractStyleFromSample(
    String sampleText, {
    String? name,
    String? profileId,
  }) {
    count++;
    if (count == 1) return pending.future;
    if (count == 2) throw const FormatException('模型暂不可用');
    return super.extractStyleFromSample(
      sampleText,
      name: name,
      profileId: profileId,
    );
  }
}

void main() {
  testWidgets('同 ID 刷新同步干净表单，保留未保存草稿并可加载最新版本', (t) async {
    final gw = DemoVelariaGateway();
    await open(t, gw);
    final library = t
        .widget<StylesSkillsSection>(find.byType(StylesSkillsSection))
        .libraryController;
    final original = (await gw.listStyles()).first;
    final latest = original.copyWith(
      name: '外部版本',
      group: '新分组',
      summary: '修订摘要',
      instructions: '仅写对话',
      blocks: [original.blocks.first.copyWith(title: '新版规则')],
      controls: const StyleControlsVm(pov: sdk.NarrativePov.firstPerson),
      isDefault: false,
    );
    Future<void> refresh(StyleVm value) async {
      await gw.saveStyle(value);
      await library.refreshResource(sdk.ResourceKind.narrativeStyle);
      await t.pumpAndSettle();
    }

    String value(String label) =>
        t.widget<TextField>(field(label)).controller!.text;
    await refresh(latest);
    expect(value('风格名称'), latest.name);
    expect(value('分组'), latest.group);
    expect(value('一句话摘要'), latest.summary);
    expect(value('基础说明'), latest.instructions);
    expect(find.text('第一人称'), findsOneWidget);
    expect(find.text('新版规则'), findsOneWidget);
    expect(find.text('设为默认'), findsOneWidget);
    expect(library.editorDirty, isFalse);
    await t.enterText(field('基础说明'), '我的草稿');
    await refresh(original);
    expect(value('基础说明'), '我的草稿');
    expect(value('风格名称'), latest.name);
    expect(find.text('该风格已在外部更新，保存将覆盖最新内容'), findsOneWidget);
    expect(library.editorDirty, isTrue);
    await tap(t, find.text('重新加载'));
    expect(value('基础说明'), original.instructions);
    expect(value('风格名称'), original.name);
    expect(find.text('当前默认'), findsOneWidget);
    expect(find.text('重新加载'), findsNothing);
    expect(library.editorDirty, isFalse);
  });

  testWidgets('内置配方只预览时可直接关闭，编辑后才提示丢弃', (t) async {
    await open(t, DemoVelariaGateway());
    for (final edited in [false, true]) {
      await tap(t, key('vela_lib_new_style_or_skill'));
      await tap(t, find.text('从内置配方新建'));
      await tap(t, find.text('电影质感'));
      if (edited) await t.enterText(field('一句话摘要').last, '改动');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('放弃改动'), edited ? findsOneWidget : findsNothing);
      if (edited) await tap(t, find.text('放弃改动'));
      expect(field('风格名称'), findsOneWidget);
    }
  });

  testWidgets('四组组件批量加入、已选去重、跨页混拼保留冲突块，长指令仍可保存', (t) async {
    final gw = DemoVelariaGateway();
    final styles = await gw.listStyles();
    final catalog = await gw.getStyleCatalog();
    final source = styles[1].copyWith(
      blocks: [styles.first.blocks.first.copyWith(title: '同名 ID 的另一块')],
    );
    await gw.saveStyle(source);
    await open(t, gw);
    await tap(t, key('vela_style_assemble_btn'));
    expect(find.byType(CheckboxListTile), findsNWidgets(15));
    for (final title in ['底线与边界', '导演与推进', '文笔与去八股', '群像与物理连续']) {
      expect(find.text(title), findsOneWidget);
    }
    for (final c in catalog.components.take(2)) {
      await tap(t, find.text(c.title));
    }
    await tap(t, find.text('从已有风格抽块'));
    await tap(t, find.text(source.name));
    await tap(t, find.text('同名 ID 的另一块'));
    await tap(t, find.text('加入所选（3 块）'));
    await tap(t, key('vela_style_assemble_btn'));
    expect(find.text('已加入'), findsNWidgets(2));
    expect(
      t
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .where((w) => w.onChanged == null),
      hasLength(2),
    );
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.enterText(field('基础说明'), '长' * 2001);
    await t.pumpAndSettle();
    expect(find.textContaining('规则较长'), findsOneWidget);
    await tap(t, key('vela_style_save_btn'));
    final blocks = (await gw.listStyles()).first.blocks;
    expect(blocks, hasLength(7));
    expect(blocks.map((b) => b.id).toSet(), hasLength(7));
    expect(blocks.last.title, '同名 ID 的另一块');
  });

  testWidgets('配方草稿、四轴和双段预览、摘要、复制、默认与独立风格文件', (t) async {
    final gw = DemoVelariaGateway();
    await open(t, gw);
    final before = (await gw.listStyles()).length;
    await tap(t, key('vela_lib_new_style_or_skill'));
    await tap(t, find.text('从内置配方新建'));
    for (final recipe in (await gw.getStyleCatalog()).recipes) {
      expect(find.text(recipe.name), findsOneWidget);
    }
    await tap(t, find.text('电影质感'));
    expect(await gw.listStyles(), hasLength(before));
    await t.enterText(field('一句话摘要').last, '独立的一句话');
    for (final (from, to) in [
      ('第三人称', '第一人称'),
      ('标准', '快推进'),
      ('适中', '细写'),
      ('严格保留', '授权扩写'),
    ]) {
      await tap(t, find.text(from));
      await tap(t, find.text(to));
    }
    await tap(t, key('vela_style_preview_toggle'));
    expect(find.text('静态前缀（冻结保缓存）'), findsOneWidget);
    expect(find.text('尾部短锚点（≤120 字）'), findsOneWidget);
    expect(find.textContaining('纯正文约1400–2200字'), findsOneWidget);
    await tap(t, key('vela_style_save_btn'));
    final saved = (await gw.listStyles()).first;
    expect(saved.summary, '独立的一句话');
    expect(saved.controls.agency, sdk.PlayerAgency.coWrite);
    expect(saved.renderPreview(), isNot(contains('本轮约束')));
    expect(
      saved.renderTailAnchorPreview(),
      '本轮约束：第一人称 · 快推进（推进完整事件段落） · 纯正文约1400–2200字 · 可适度润色扩展玩家描写，重大决定仍交还玩家；正文在自然交互点交棒。',
    );
    await tap(t, find.text('设为默认'));
    expect(
      (await gw.listStyles()).singleWhere((s) => s.isDefault).id,
      saved.id,
    );
    await tap(t, find.text('复制'));
    await tap(t, key('vela_style_save_btn'));
    final copy = (await gw.listStyles()).first;
    expect(copy.name, '电影质感 副本');
    expect(copy.isDefault, isFalse);
    final json = await gw.exportNarrativeStyle(saved.id);
    await tap(t, find.text('导入'));
    await t.enterText(field('粘贴风格 JSON'), json);
    await tap(t, find.text('导入'));
    final imported = (await gw.listStyles()).first;
    expect(imported.id, isNot(saved.id));
    expect(imported.summary, saved.summary);
    expect(imported.controls.toJson(), saved.controls.toJson());
    expect(imported.isDefault, isFalse);
  });

  testWidgets('文件选择器导出与重新导入独立 .velastyle.json', (t) async {
    final gw = DemoVelariaGateway();
    await open(t, gw);
    final previous = FileSelectorPlatform.instance;
    final dir = Directory.systemTemp.createTempSync('velaria-style-');
    final file = File('${dir.path}/克制叙事.velastyle.json');
    final files = _Files(file);
    FileSelectorPlatform.instance = files;
    addTearDown(() {
      FileSelectorPlatform.instance = previous;
      dir.deleteSync(recursive: true);
    });
    await t.runAsync(() async {
      await t.tap(find.text('导出'));
      for (var i = 0; i < 100; i++) {
        if (file.existsSync() && file.lengthSync() > 0) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pumpAndSettle();
    expect(files.suggested, '克制叙事.velastyle.json');
    final original = (await gw.listStyles()).first;
    await tap(t, find.text('导入'));
    await tap(t, find.text('选择 .velastyle.json'));
    expect(
      t.widget<TextField>(field('粘贴风格 JSON')).controller!.text,
      file.readAsStringSync(),
    );
    await tap(t, find.text('导入'));
    final imported = (await gw.listStyles()).first;
    expect(imported.id, isNot(original.id));
    expect(imported.renderPreview(), original.renderPreview());
    expect(imported.isDefault, isFalse);
  });

  testWidgets('审校取消并重试，忽略迟到结果，空问题显示稳定提示', (t) async {
    final gw = _Delayed();
    await open(t, gw, stage: true);
    await tap(t, key('vela_stage_backstage_toggle'));
    await tap(t, key('vela_stage_style_review_btn'));
    await tap(t, find.text('3 轮'));
    await t.tap(find.text('开始审校'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(gw.stopped, ['review_style_drift']);
    await tap(t, find.text('8 轮'));
    await tap(t, find.text('开始审校'));
    gw.review.complete(const StyleReviewVm(summary: '过期'));
    await t.pumpAndSettle();
    expect(find.text('过期'), findsNothing);
    expect(find.text('抽查 8 轮'), findsOneWidget);
    expect(find.text('近期叙事稳定，未发现明显漂移'), findsOneWidget);
  });

  testWidgets('390px 范文提炼取消后忽略迟到结果，失败保稿，审阅后保存', (t) async {
    final gw = _Delayed();
    await open(t, gw, width: 390);
    final before = (await gw.listStyles()).length;
    await tap(t, key('vela_lib_new_style_or_skill'));
    await tap(t, find.text('从范文提炼'));
    await t.enterText(field('粘贴范文'), '雨落在檐上。');
    await t.enterText(field('风格名称（可选）'), '听雨');
    await t.tap(find.text('开始提炼'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('取消'));
    expect(gw.stopped, ['extract_style_from_sample']);
    gw.pending.complete((await gw.listStyles()).first);
    await t.pumpAndSettle();
    await tap(t, find.text('开始提炼'));
    expect(find.textContaining('模型暂不可用'), findsOneWidget);
    expect(find.text('雨落在檐上。'), findsOneWidget);
    await tap(t, find.text('开始提炼'));
    expect(await gw.listStyles(), hasLength(before));
    expect(find.text('听雨'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(t, find.text('继续编辑'));
    await tap(t, key('vela_style_assemble_btn'));
    await tap(t, find.text('双重防抢话'));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.enterText(field('一句话摘要'), '细雨如织');
    await tap(t, key('vela_style_save_btn'));
    expect((await gw.listStyles()).first.summary, '细雨如织');
  });

  testWidgets('局内微调保留模板，原 ID 同步修订模板', (t) async {
    final gw = DemoVelariaGateway();
    await open(t, gw, stage: true);
    final template = (await gw.listStyles()).first;
    await tap(t, key('vela_stage_backstage_toggle'));
    await tap(t, find.text('本局文风微调'));
    await tap(t, find.text('跟随剧本'));
    await tap(t, find.text('第二人称'));
    await tap(t, find.text(template.blocks.first.title));
    await tap(t, find.text('应用到本局'));
    final local = (await gw.loadSession('sess_wugang_1')).activeStyle!;
    expect(local.controls.pov, sdk.NarrativePov.secondPerson);
    expect(local.blocks.first.enabled, isFalse);
    expect((await gw.listStyles()).first.blocks.first.enabled, isTrue);
    expect((await gw.listStyles()).first.controls.pov, sdk.NarrativePov.auto);
    await gw.saveStyle(template.copyWith(summary: '最新摘要'));
    await tap(t, find.text('同步最新模板'));
    final fresh = (await gw.loadSession('sess_wugang_1')).activeStyle!;
    expect(fresh.summary, '最新摘要');
    expect(fresh.blocks.first.enabled, isTrue);
  });

  testWidgets('390px 审校建议可改并换行追加至一次性幕后导向', (t) async {
    final gw = DemoVelariaGateway();
    await open(t, gw, stage: true, width: 390);
    await tap(t, find.byTooltip('幕后导向'));
    await t.enterText(key('vela_outcome_brief'), '留白');
    await tap(t, key('vela_stage_backstage_toggle'));
    await tap(t, key('vela_stage_style_review_btn'));
    await tap(t, find.text('开始审校'));
    for (final title in ['总评', '值得保持', '发现问题']) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.textContaining('最近 5 轮'), findsOneWidget);
    await t.enterText(field('下轮修正建议'), '停在动作上');
    await tap(t, find.text('填入下轮幕后导向'));
    expect(
      t.widget<TextField>(key('vela_outcome_brief')).controller!.text,
      '留白\n停在动作上',
    );
    await t.enterText(key('vela_stage_input_field'), '点头');
    await tap(t, key('vela_stage_send_btn'));
    expect(find.text('留白\n停在动作上'), findsNothing);
  });

  testWidgets('fillDraft 只在前台追加草稿，绝不发送；只读预览不能写入', (t) async {
    final gw = DemoVelariaGateway();
    await gw.setSafeMode(false);
    await open(t, gw, stage: true);
    final controller = t
        .widget<StagePage>(find.byType(StagePage))
        .stageController;
    final bridge = controller.cardBridge;
    final input = key('vela_stage_input_field');
    await t.enterText(input, '原稿');
    final raw = jsonEncode({'type': 'fillDraft', 'text': '我听见了。'});
    final before = controller.activeStage!.passages.length;
    await bridge.handleAsyncBridgeMessage(raw, foreground: false);
    expect(t.widget<TextField>(input).controller!.text, '原稿');
    await bridge.handleAsyncBridgeMessage(raw);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(input).controller!.text, '原稿\n我听见了。');
    expect(t.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    expect(controller.activeStage!.passages.length, before);
    expect(controller.isGenerating, isFalse);
    final generation = controller.nextTurn();
    expect(controller.isGenerating, isTrue);
    await bridge.handleAsyncBridgeMessage(raw);
    await generation;
    await t.pumpAndSettle();
    expect(t.widget<TextField>(input).controller!.text, '原稿\n我听见了。\n我听见了。');
    final preview = VelariaCardBridgeController(
      actionBlockReason: ({required draft}) => '仅可预览',
      onFillDraft: (_) => fail('不应填写'),
    );
    addTearDown(preview.dispose);
    expect(await preview.handleAsyncBridgeMessage(raw), contains('仅可预览'));
    expect(
      isReadOnlyExtensionQuery({
        'type': 'query',
        'query': {'type': 'get_style_catalog'},
      }, null),
      isTrue,
    );
  });
}
