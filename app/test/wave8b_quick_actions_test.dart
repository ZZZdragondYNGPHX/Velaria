import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/app.dart';
import 'package:velaria/pages/settings/settings_page.dart';
import 'package:velaria/pages/stage/stage_page.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'design/test_helpers.dart';

class _Gateway extends DemoVelariaGateway {
  final sent = <String>[];
  final runs = <String?>[];
  final reply = Completer<void>();
  Completer<QuickActionResultVm>? gate;
  late StageStreamCallback stream;

  @override
  Future<StageStateVm> sendMessage(
    String sessionId,
    String text, {
    CognitivePatch? prePatch,
    List<KvPatchItem> scenarioKvPatch = const <KvPatchItem>[],
    String? outcomeBrief,
    bool skipReply = false,
    String? directorPreviewId,
    DirectorBriefPatch? directorBriefOverride,
    StageStreamCallback? onStream,
  }) async {
    sent.add(text);
    stream = onStream!;
    await reply.future;
    return loadSession(sessionId);
  }

  @override
  Future<List<PluginGroup>> listPlugins() async => const [
    PluginGroup(
      pluginId: 'ink',
      enabled: true,
      name: '墨迹',
      extensionId: 'notes',
      hasUi: true,
      quickActions: [
        PluginQuickActionVm(id: 'panel', label: '打开手记'),
        PluginQuickActionVm(
          id: 'draft',
          label: '填入问候',
          kind: QuickActionKind.fillDraft,
          payload: '你好',
        ),
        PluginQuickActionVm(
          id: 'run',
          label: '获取线索',
          kind: QuickActionKind.runAction,
          payload: '星光',
        ),
      ],
    ),
    PluginGroup(
      pluginId: 'walk',
      enabled: true,
      name: '旅程',
      quickActions: [
        PluginQuickActionVm(
          id: 'send',
          label: '立即出发',
          kind: QuickActionKind.sendAction,
          payload: '走吧',
        ),
      ],
    ),
    PluginGroup(
      pluginId: 'off',
      name: '停用',
      quickActions: [PluginQuickActionVm(id: 'off', label: '不可见')],
    ),
  ];

  @override
  Future<List<ExtensionPackVm>> listExtensions() async => const [
    ExtensionPackVm(id: 'other', name: '其他面板', entryHtml: '<p>other</p>'),
    ExtensionPackVm(
      id: 'notes',
      pluginId: 'ink',
      name: '旅行手记',
      entryHtml: '<p>notes</p>',
    ),
  ];

  @override
  Future<QuickActionResultVm> runPluginQuickAction(
    String pluginId,
    String actionId, {
    String? sessionId,
  }) {
    runs.add(sessionId);
    return gate?.future ??
        super.runPluginQuickAction(pluginId, actionId, sessionId: sessionId);
  }
}

Finder key(String id) => find.byKey(Key('vela_$id'));
void resize(WidgetTester t, double width) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 844);
  addTearDown(t.view.reset);
}

void main() {
  testWidgets('重试清除旧正文、逐字队列、思考与工具，续接追加', (t) async {
    final gw = _Gateway();
    final shell = AppShellController(gateway: gw);
    final stage = StageSessionController(gateway: gw, shell: shell);
    addTearDown(gw.dispose);
    addTearDown(shell.dispose);
    addTearDown(stage.dispose);
    await stage.openSession('sess_wugang_1');
    final done = stage.sendMessage('问');
    gw.stream(delta: '旧正文还有未显示的缓冲', thinkingDelta: '旧思考', toolStatus: '查找');
    expect(stage.streamingContent, isNotEmpty);
    expect(stage.streamingThinking, '旧思考');
    expect(stage.streamingToolStatus, '查找');
    gw.stream(resetDraft: true);
    expect(stage.streamingContent, isEmpty);
    expect(stage.streamingThinking, isEmpty);
    expect(stage.streamingToolStatus, isNull);
    gw.stream(delta: '新', thinkingDelta: '新思考');
    gw.stream(delta: '内容');
    await t.pump(const Duration(seconds: 1));
    expect(stage.streamingContent, '新内容');
    expect(stage.streamingThinking, '新思考');
    gw.reply.complete();
    await done;
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('附注卡独立开合并保持纯文本，原文与操作条不变', (t) async {
    resize(t, 390);
    var copied = false;
    const body = '<script>alert(1)</script>';
    const cards = [
      PassageCardVm(id: 'a', title: '行囊', badge: '新', body: body),
      PassageCardVm(
        id: 'a',
        pluginId: 'other',
        title: '线索',
        collapsed: true,
        body: '纸条',
      ),
    ];
    Future<void> show(List<PassageCardVm> items) => t.pumpWidget(
      wrapVelaTestApp(
        Scaffold(
          body: StoryPassageTile(
            id: 'p',
            kind: StoryPassageKind.narration,
            content: '原文',
            cards: items,
            onCopy: () => copied = true,
            alwaysShowActions: true,
          ),
        ),
      ),
    );
    await show(cards);
    expect(t.widget<SelectableText>(find.byType(SelectableText)).data, body);
    expect(find.text('纸条'), findsNothing);
    await t.tap(find.text('线索'));
    await t.pump();
    expect(find.byType(SelectableText), findsNWidgets(2));
    await t.tap(find.text('行囊'));
    await show(cards.reversed.toList());
    expect(t.widget<SelectableText>(find.byType(SelectableText)).data, '纸条');
    expect(
      t.widget<AnnotatableStoryText>(find.byType(AnnotatableStoryText)).text,
      '原文',
    );
    await t.tap(key('action_copy_p'));
    expect(copied, isTrue);
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets('折叠入口、面板、追加草稿、安全模式与忙态拒发 $width', (t) async {
      resize(t, width);
      final gw = _Gateway();
      await t.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await t.pumpAndSettle();
      final page = t.widget<StagePage>(find.byType(StagePage));
      final settings = page.settingsController;
      final toggle = key('stage_quick_actions_toggle');
      final input = key('stage_input_field');
      String draft() => t.widget<TextField>(input).controller!.text;
      expect(toggle, findsNothing);
      await settings.setSafeMode(false);
      await settings.saveQuickPhrases(const [
        QuickPhraseVm(id: '1', label: '回首', text: '我回过头'),
      ]);
      await t.pumpAndSettle();
      expect(toggle, findsOneWidget);
      await t.enterText(input, '草稿');
      expect(find.text('填入问候'), findsNothing);
      Future<void> pick(String label) async {
        await t.tap(toggle);
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        expect(find.text('不可见'), findsNothing);
        final option = find.text(label);
        await t.ensureVisible(option);
        await t.pump();
        await t.tap(option);
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
      }

      await pick('打开手记');
      expect(find.text('旅行手记'), findsWidgets);
      expect(find.text('其他面板'), findsNothing);
      Navigator.pop(t.element(find.text('旅行手记').first));
      await t.pumpAndSettle();
      await pick('填入问候');
      await pick('回首');
      expect(draft(), '草稿\n你好\n我回过头');
      expect(gw.sent, isEmpty);
      await pick('获取线索');
      expect(gw.runs, [page.stageController.activeStage!.session.id]);
      expect(page.shellController.statusToast, '获取线索');
      expect(draft(), endsWith('\n星光'));
      await pick('立即出发');
      await pick('立即出发');
      expect(gw.sent, ['走吧']);
      expect(page.stageController.queued, isNull);
      expect(page.shellController.statusToast, '正在演绎中，请稍候');
      gw.reply.complete();
      await t.pumpAndSettle();
      await settings.setSafeMode(true);
      await t.pumpAndSettle();
      await t.tap(toggle);
      await t.pumpAndSettle();
      expect(find.text('插件快捷动作'), findsNothing);
      expect(find.text('回首'), findsOneWidget);
    });
  }

  testWidgets('脚本防重入，切换会话丢弃迟到结果', (t) async {
    resize(t, 1280);
    final gw = _Gateway()..gate = Completer<QuickActionResultVm>();
    await gw.setSafeMode(false);
    await t.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
    await t.pumpAndSettle();
    final page = t.widget<StagePage>(find.byType(StagePage));
    for (var i = 0; i < 2; i++) {
      await t.tap(key('stage_quick_actions_toggle'));
      await t.pumpAndSettle();
      await t.tap(find.text('获取线索'));
      await t.pumpAndSettle();
    }
    expect(gw.runs, hasLength(1));
    await page.stageController.openSession('sess_bailu_1');
    await t.pumpAndSettle();
    expect(page.stageController.activeStage!.session.id, isNot(gw.runs.single));
    gw.gate!.complete(
      const QuickActionResultVm(
        notice: '过期提示',
        fillDraft: '过期内容',
        sendAction: '误发',
        openPanel: true,
      ),
    );
    await t.pumpAndSettle();
    expect(page.shellController.statusToast, isNot('过期提示'));
    expect(
      t.widget<TextField>(key('stage_input_field')).controller!.text,
      isEmpty,
    );
    expect(gw.sent, isEmpty);
    expect(find.text('旅行手记'), findsNothing);
  });

  testWidgets('外观设置管理短语，验证空值、增删改、切换偏好和上限', (t) async {
    resize(t, 390);
    final gw = _Gateway();
    final shell = AppShellController(gateway: gw);
    final settings = SettingsController(gateway: gw, shell: shell)
      ..setSection(SettingsSection.appearanceAndReading);
    addTearDown(gw.dispose);
    addTearDown(shell.dispose);
    addTearDown(settings.dispose);
    await t.pumpWidget(
      wrapVelaTestApp(
        Scaffold(
          body: SettingsPage(
            shellController: shell,
            settingsController: settings,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(Finder target) async {
      await t.ensureVisible(target);
      await t.pumpAndSettle();
      await t.tap(target);
      await t.pumpAndSettle();
    }

    expect(key('quick_phrases_section'), findsOneWidget);
    await tap(key('phrase_add'));
    await tap(key('phrase_save'));
    expect(find.text('请输入名称'), findsOneWidget);
    expect(find.text('请输入内容'), findsOneWidget);
    await t.enterText(key('phrase_label'), '回首');
    await t.enterText(key('phrase_text'), '看向来路');
    await tap(key('phrase_save'));
    final id = gw.quickPhrases.single.id;
    await tap(find.text('回首'));
    await t.enterText(key('phrase_text'), '看向前方');
    await tap(key('phrase_save'));
    await shell.updateAppearance(shell.appearance.copyWith(isDark: true));
    await settings.setSafeMode(false);
    await shell.updateAppearance(shell.appearance.copyWith(isDark: false));
    await t.pumpAndSettle();
    expect(gw.quickPhrases.single.id, id);
    expect(gw.quickPhrases.single.text, '看向前方');
    await tap(find.byTooltip('删除短语'));
    await tap(key('confirm_ok'));
    expect(gw.quickPhrases, isEmpty);
    final phrases = List.generate(
      16,
      (i) => QuickPhraseVm(id: '$i', label: '标签$i', text: '短语$i'),
    );
    await settings.saveQuickPhrases(phrases);
    await t.pumpAndSettle();
    await tap(key('phrase_add'));
    expect(key('phrase_label'), findsNothing);
    expect(gw.quickPhrases, hasLength(16));
  });
}
