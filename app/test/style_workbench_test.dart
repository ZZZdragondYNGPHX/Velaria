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
      axes: [
        for (final a in original.axes)
          a.id == 'pov' ? a.copyWith(selected: 'first') : a,
      ],
      blocks: [original.blocks.first.copyWith(title: '新版规则')],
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

  testWidgets('内置预设只预览时可直接关闭，编辑后才提示丢弃', (t) async {
    await open(t, DemoVelariaGateway());
    for (final edited in [false, true]) {
      await tap(t, key('vela_lib_new_style_or_skill'));
      await tap(t, find.text('从内置预设新建'));
      await tap(t, find.text('通用叙事'));
      if (edited) await t.enterText(field('一句话摘要').last, '改动');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('放弃改动'), edited ? findsOneWidget : findsNothing);
      if (edited) await tap(t, find.text('放弃改动'));
      expect(field('风格名称'), findsOneWidget);
    }
  });

  testWidgets('组件库拼装支持控制轴与四组规则块批量加入、已选去重、跨页混拼避重，长指令仍可保存', (t) async {
    final gw = DemoVelariaGateway();
    final styles = await gw.listStyles();
    final catalog = await gw.getStyleCatalog();
    // 从第一条风格中移除 1 条内置轴，便于验证内置轴拼装与已加入禁选
    await gw.saveStyle(
      styles.first.copyWith(
        axes: styles.first.axes.where((a) => a.id != 'dialogue-ratio').toList(),
      ),
    );
    const customAxis = StyleAxisVm(
      id: 'tone-intensity',
      label: '情绪烈度',
      selected: 'calm',
      options: [
        StyleAxisOptionVm(
          id: 'calm',
          label: '克制',
          content: '情绪压在动作下。',
          anchor: '情绪克制',
        ),
        StyleAxisOptionVm(
          id: 'intense',
          label: '浓烈',
          content: '正面爆发情绪张力。',
          anchor: '情绪浓烈',
        ),
      ],
    );
    final source = styles[1].copyWith(
      axes: [
        styles.first.axes.first.copyWith(label: '同名 ID 的另一轴'),
        customAxis,
      ],
      blocks: [styles.first.blocks.first.copyWith(title: '同名 ID 的另一块')],
    );
    await gw.saveStyle(source);
    await open(t, gw);
    await tap(t, key('vela_style_assemble_btn'));
    // 7 个内置控制轴 + 14 个内置规则模块 = 21 项
    expect(find.byType(CheckboxListTile), findsNWidgets(21));
    for (final title in ['内置控制轴（7 轴）', '底线与边界', '推进与文笔', '文风开关', '场景与调度']) {
      expect(find.text(title), findsOneWidget);
    }
    // 6 条内置轴已存在应标记「已加入」并禁用
    expect(find.text('已加入'), findsNWidgets(6));
    // 勾选缺失的内置轴「对白占比」以及前 2 个内置规则块
    await tap(t, find.text('对白占比'));
    for (final c in catalog.components.take(2)) {
      await tap(t, find.text(c.title));
    }
    await tap(t, find.text('从已有风格抽块'));
    await tap(t, find.text(source.name));
    await tap(t, find.text('同名 ID 的另一轴'));
    await tap(t, find.text('情绪烈度'));
    await tap(t, find.text('同名 ID 的另一块'));
    await tap(t, find.text('加入所选（3 轴 · 3 块）'));
    // 再次打开验证：7 条内置轴 + 2 条内置规则块均标记「已加入」并禁选
    await tap(t, key('vela_style_assemble_btn'));
    expect(find.text('已加入'), findsNWidgets(9));
    expect(
      t
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .where((w) => w.onChanged == null),
      hasLength(9),
    );
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.enterText(field('基础说明'), '长' * 2001);
    await t.pumpAndSettle();
    expect(find.textContaining('规则较长'), findsOneWidget);
    await tap(t, key('vela_style_save_btn'));
    final saved = (await gw.listStyles()).first;
    expect(saved.axes, hasLength(9));
    expect(saved.axes.map((a) => a.id).toSet(), hasLength(9));
    expect(saved.axes.any((a) => a.id == 'dialogue-ratio'), isTrue);
    expect(saved.axes.any((a) => a.id == 'tone-intensity'), isTrue);
    expect(saved.axes.any((a) => a.label == '同名 ID 的另一轴' && a.id != 'pov'), isTrue);
    expect(saved.blocks, hasLength(7));
    expect(saved.blocks.map((b) => b.id).toSet(), hasLength(7));
    expect(saved.blocks.last.title, '同名 ID 的另一块');
  });

  testWidgets('配方草稿、七轴和双段预览、摘要、复制、默认与独立风格文件', (t) async {
    final gw = DemoVelariaGateway();
    await open(t, gw);
    final before = (await gw.listStyles()).length;
    await tap(t, key('vela_lib_new_style_or_skill'));
    await tap(t, find.text('从内置预设新建'));
    for (final recipe in (await gw.getStyleCatalog()).recipes) {
      expect(find.text(recipe.name), findsOneWidget);
    }
    await tap(t, find.text('通用叙事'));
    expect(await gw.listStyles(), hasLength(before));
    expect(find.text('单选互斥按钮，可自由增删改选项规则'), findsWidgets);
    await t.enterText(field('一句话摘要').last, '独立的一句话');
    for (final (axisId, to) in [
      ('pov', '第一人称'),
      ('pace', '快推进'),
      ('length', '细写'),
      ('agency', '抢话'),
    ]) {
      await tap(t, key('vela_style_axis_picker_$axisId'));
      await tap(t, find.text(to));
    }
    await tap(t, key('vela_style_preview_toggle'));
    expect(find.text('静态前缀（冻结保缓存）'), findsOneWidget);
    expect(find.text('尾部短锚点（≤160 字）'), findsOneWidget);
    expect(find.textContaining('纯正文约1400–2200字'), findsOneWidget);
    await tap(t, key('vela_style_save_btn'));
    final saved = (await gw.listStyles()).first;
    expect(saved.group, '未分组');
    expect(saved.summary, '独立的一句话');
    expect(
      saved.axes.singleWhere((a) => a.id == 'agency').selected,
      'autowrite',
    );
    expect(saved.renderPreview(), isNot(contains('本轮约束')));
    expect(saved.renderPreview(), contains('允许主动共写（抢话）'));
    expect(
      saved.renderTailAnchorPreview(),
      '本轮约束：第一人称有限视角 · 快推进，略过平淡过渡 · 纯正文约1400–2200字 · 允许共写玩家对白与后续动作 · 不复述，直接写后续后果 · 写实后果 · 禁否定对照与紫文 · 道具翻篇，停在具体事件或抉择点，禁景物静物收尾。',
    );
    StyleVm withoutBlocks(Set<String> disabledIds) => saved.copyWith(
      blocks: [
        for (final b in saved.blocks)
          disabledIds.contains(b.id) ? b.copyWith(enabled: false) : b,
      ],
    );
    expect(
      withoutBlocks({'anti-slop-prose'}).renderTailAnchorPreview(),
      '本轮约束：第一人称有限视角 · 快推进，略过平淡过渡 · 纯正文约1400–2200字 · 允许共写玩家对白与后续动作 · 不复述，直接写后续后果 · 写实后果 · 道具翻篇，停在具体事件或抉择点，禁景物静物收尾。',
    );
    expect(
      withoutBlocks({'active-handoff'}).renderTailAnchorPreview(),
      '本轮约束：第一人称有限视角 · 快推进，略过平淡过渡 · 纯正文约1400–2200字 · 允许共写玩家对白与后续动作 · 不复述，直接写后续后果 · 写实后果 · 禁否定对照与紫文。',
    );
    expect(
      withoutBlocks({'anti-slop-prose', 'active-handoff'}).renderTailAnchorPreview(),
      '本轮约束：第一人称有限视角 · 快推进，略过平淡过渡 · 纯正文约1400–2200字 · 允许共写玩家对白与后续动作 · 不复述，直接写后续后果 · 写实后果。',
    );
    await tap(t, find.text('设为默认'));
    expect(
      (await gw.listStyles()).singleWhere((s) => s.isDefault).id,
      saved.id,
    );
    await tap(t, find.text('复制'));
    await tap(t, key('vela_style_save_btn'));
    final copy = (await gw.listStyles()).first;
    expect(copy.name, '通用叙事 副本');
    expect(copy.isDefault, isFalse);
    final json = await gw.exportNarrativeStyle(saved.id);
    await tap(t, find.text('导入'));
    await t.enterText(field('粘贴风格 JSON'), json);
    await tap(t, find.text('导入'));
    final imported = (await gw.listStyles()).first;
    expect(imported.id, isNot(saved.id));
    expect(imported.summary, saved.summary);
    expect(
      imported.toSdk().toJson()['axes'],
      saved.toSdk().toJson()['axes'],
    );
    expect(imported.isDefault, isFalse);
  });

  testWidgets('控制轴管理：新增/编辑/排序/删除自定义轴并严格保留已有语义 ID', (t) async {
    final gw = DemoVelariaGateway();
    await open(t, gw);

    // 1. 新增自定义控制轴（校验空名称拦截 -> 填写 2 个选项并切换第 2 项为默认）
    await tap(t, key('vela_style_axis_add'));
    await tap(t, key('vela_style_axis_confirm'));
    expect(find.byKey(const Key('vela_style_axis_error')), findsOneWidget);

    await t.enterText(key('vela_style_axis_label_field'), '感官密度');
    await t.enterText(key('vela_style_axis_option_label_0'), '白描');
    await t.enterText(key('vela_style_axis_option_content_0'), '仅留核心动作与对白。');
    await t.enterText(key('vela_style_axis_option_anchor_0'), '白描为主');
    await t.enterText(key('vela_style_axis_option_label_1'), '细腻');
    await t.enterText(key('vela_style_axis_option_content_1'), '放大触觉与声光细节。');
    await t.enterText(key('vela_style_axis_option_anchor_1'), '细腻感官');
    await tap(t, key('vela_style_axis_option_default_1'));
    await tap(t, key('vela_style_axis_confirm'));

    // 2. 编辑内置 pace 轴，改标题与选项文案，确认保留 pace / slow / standard / fast 语义 ID
    await tap(t, key('vela_style_axis_edit_pace'));
    await t.enterText(key('vela_style_axis_label_field'), '节奏挡位');
    await t.enterText(key('vela_style_axis_option_label_1'), '舒缓细写');
    await tap(t, key('vela_style_axis_confirm'));

    // 3. 上移 pace 轴到第 1 位，删除 dialogue-ratio 轴
    await tap(t, key('vela_style_axis_up_pace'));
    await tap(t, key('vela_style_axis_delete_dialogue-ratio'));

    // 4. 保存并验证持久化结果与语义 ID 不变量
    await tap(t, key('vela_style_save_btn'));
    final saved = (await gw.listStyles()).first;
    expect(saved.axes.first.id, 'pace');
    expect(saved.axes.first.label, '节奏挡位');
    expect(
      saved.axes.first.options.map((o) => o.id).toList(),
      ['adaptive', 'slow', 'standard', 'fast'],
    );
    expect(saved.axes.first.options[1].label, '舒缓细写');
    expect(saved.axes.any((a) => a.id == 'dialogue-ratio'), isFalse);

    final added = saved.axes.singleWhere((a) => a.label == '感官密度');
    expect(added.id, isNotEmpty);
    expect(added.options, hasLength(2));
    expect(added.activeOption?.label, '细腻');
    expect(saved.renderPreview(), contains('放大触觉与声光细节。'));
    expect(saved.renderTailAnchorPreview(), contains('细腻感官'));

    // 5. 编辑自定义轴并删除当前默认选中项，验证自动回退到剩余首项
    await tap(t, key('vela_style_axis_edit_${added.id}'));
    await tap(t, key('vela_style_axis_option_delete_1'));
    await tap(t, key('vela_style_axis_confirm'));
    await tap(t, key('vela_style_save_btn'));
    final afterDeleteOpt = (await gw.listStyles()).first;
    final edited = afterDeleteOpt.axes.singleWhere((a) => a.id == added.id);
    expect(edited.options, hasLength(1));
    expect(edited.selected, edited.options.first.id);
    expect(edited.activeOption?.label, '白描');
  });

  test('StyleVm.renderPreview 与 renderTailAnchorPreview 与后端 160 字截断口径一致', () {
    const emptyStyle = StyleVm(
      id: 'empty',
      name: '空',
      group: '',
      summary: '',
      instructions: '  ',
    );
    expect(emptyStyle.renderPreview(), '');
    expect(emptyStyle.renderTailAnchorPreview(), '');

    StyleAxisVm makeAxis(String id, String content, String anchor) => StyleAxisVm(
      id: id,
      label: id,
      selected: 'x',
      options: [
        StyleAxisOptionVm(
          id: 'x',
          label: 'X',
          content: content,
          anchor: anchor,
        ),
      ],
    );

    final composed = StyleVm(
      id: 's1',
      name: '组合',
      group: '',
      summary: '',
      instructions: '  基础指令  ',
      axes: [
        makeAxis('a1', '  轴一正文  ', '  '),
        makeAxis('a2', '', '短'),
        makeAxis('a3', '轴三正文', '界' * 160),
        makeAxis('a4', '', '末'),
      ],
      blocks: const [
        StyleBlockVm(id: 'b1', title: '开', content: '启用的块', enabled: true),
        StyleBlockVm(id: 'b2', title: '关', content: '关闭的块', enabled: false),
      ],
    );
    expect(composed.renderPreview(), '基础指令\n\n轴一正文\n\n轴三正文\n\n启用的块');
    // 第二条非空锚点超长时停止拼接（不跳过继续拼「末」）
    expect(composed.renderTailAnchorPreview(), '本轮约束：短。');

    // 首条即超长时按字符数（runes）安全截断至 160 字符，含非 BMP 代理对不损坏
    final longFirst = StyleVm(
      id: 's2',
      name: '超长首条',
      group: '',
      summary: '',
      instructions: '',
      axes: [makeAxis('a1', '', '🎭' * 170)],
    );
    final truncated = longFirst.renderTailAnchorPreview();
    expect(truncated.runes.length, StyleVm.tailAnchorMaxChars);
    expect(truncated.startsWith('本轮约束：'), isTrue);
    expect(truncated.endsWith('。'), isTrue);
    expect(
      truncated,
      '本轮约束：${'🎭' * (StyleVm.tailAnchorMaxChars - '本轮约束：。'.runes.length)}。',
    );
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
    await tap(t, find.text('人物独立与高主动'));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.enterText(field('一句话摘要'), '细雨如织');
    await tap(t, key('vela_style_save_btn'));
    expect((await gw.listStyles()).first.summary, '细雨如织');
  });

  testWidgets('局内微调动态渲染全部控制轴（含自定义轴），保留全局模板，原 ID 同步修订模板', (t) async {
    final gw = DemoVelariaGateway();
    final baseTemplate = (await gw.listStyles()).first;
    final withCustomAxis = baseTemplate.copyWith(
      axes: [
        ...baseTemplate.axes,
        const StyleAxisVm(
          id: 'custom-mood',
          label: '冷暖基调',
          selected: 'cool',
          options: [
            StyleAxisOptionVm(id: 'cool', label: '冷峻', anchor: '冷峻基调'),
            StyleAxisOptionVm(id: 'warm', label: '温润', anchor: '温润基调'),
          ],
        ),
      ],
    );
    await gw.saveStyle(withCustomAxis);
    await gw.updateSession('sess_wugang_1', styleId: withCustomAxis.id);

    await open(t, gw, stage: true);
    await tap(t, key('vela_stage_backstage_toggle'));
    await tap(t, find.text('本局文风微调'));
    // 局内面板仅快速切换，不塞入复杂建轴按钮
    expect(find.byKey(const Key('vela_style_axis_add')), findsNothing);
    // 切换内置轴与自定义轴
    await tap(t, key('vela_style_axis_picker_pov'));
    await tap(t, find.text('第二人称'));
    await tap(t, key('vela_style_axis_picker_custom-mood'));
    await tap(t, find.text('温润'));
    await tap(t, find.text(withCustomAxis.blocks.first.title));
    await tap(t, find.text('应用到本局'));
    final local = (await gw.loadSession('sess_wugang_1')).activeStyle!;
    expect(local.axes.singleWhere((a) => a.id == 'pov').selected, 'second');
    expect(
      local.axes.singleWhere((a) => a.id == 'custom-mood').selected,
      'warm',
    );
    expect(local.blocks.first.enabled, isFalse);
    // 全局模板未受影响
    final globalTemplate = (await gw.listStyles()).first;
    expect(globalTemplate.blocks.first.enabled, isTrue);
    expect(
      globalTemplate.axes.singleWhere((a) => a.id == 'pov').selected,
      'auto',
    );
    expect(
      globalTemplate.axes.singleWhere((a) => a.id == 'custom-mood').selected,
      'cool',
    );
    await gw.saveStyle(withCustomAxis.copyWith(summary: '最新摘要'));
    await tap(t, find.text('同步最新模板'));
    final fresh = (await gw.loadSession('sess_wugang_1')).activeStyle!;
    expect(fresh.summary, '最新摘要');
    expect(fresh.blocks.first.enabled, isTrue);
    expect(fresh.axes.singleWhere((a) => a.id == 'pov').selected, 'auto');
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
