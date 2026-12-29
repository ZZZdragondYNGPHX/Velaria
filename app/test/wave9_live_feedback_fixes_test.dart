import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/app.dart';
import 'package:velaria/state/app_controller.dart';
import 'package:velaria/state/models.dart';
import 'package:velaria/state/native_velaria_gateway.dart';
import 'package:velaria/state/velaria_backend.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'design/test_helpers.dart';

/// 可控测试网关：支持直接注入后台事件、观测存储统计刷新与媒体刷新调用，并注入无时长语音卡片。
class _Wave9Gateway extends DemoVelariaGateway {
  final StreamController<GatewayBackgroundEvent> _customBg =
      StreamController<GatewayBackgroundEvent>.broadcast();

  int loadStorageStatsCalls = 0;
  int listMediaCalls = 0;
  bool injectZeroDurationAudio = false;
  bool failLoadStorageStats = false;
  bool noopGc = false;
  bool partialFailMediaDelete = false;
  Completer<void>? loadSessionGate;
  String? gatedSessionId;

  @override
  Stream<GatewayBackgroundEvent> get backgroundEvents => _customBg.stream;

  void emitBg(GatewayBackgroundEvent event) {
    if (!_customBg.isClosed) {
      _customBg.add(event);
    }
  }

  @override
  Future<StageStateVm> loadSession(String sessionId) async {
    if (loadSessionGate != null &&
        (gatedSessionId == null || gatedSessionId == sessionId)) {
      await loadSessionGate!.future;
    }
    return super.loadSession(sessionId);
  }

  @override
  Future<StorageStatsVm> loadStorageStats() async {
    loadStorageStatsCalls += 1;
    if (failLoadStorageStats) {
      throw StateError('storage backend unavailable');
    }
    return super.loadStorageStats();
  }

  @override
  Future<StorageStatsVm> runSafeGc() async {
    if (noopGc) {
      return super.loadStorageStats();
    }
    return super.runSafeGc();
  }

  @override
  Future<void> deleteMediaCards(List<String> ids) async {
    if (partialFailMediaDelete && ids.isNotEmpty) {
      await super.deleteMediaCards(<String>[ids.first]);
      throw StateError('partial delete failed on ${ids.last}');
    }
    await super.deleteMediaCards(ids);
  }

  @override
  Future<List<MediaItemVm>> listMedia() async {
    listMediaCalls += 1;
    final items = await super.listMedia();
    if (!injectZeroDurationAudio) return items;
    return <MediaItemVm>[
      MediaItemVm(
        id: 'med_audio_zero',
        assetId: 'asset_audio_zero',
        kind: MediaItemKind.audio,
        title: '无时长试听语音',
        subtitle: '旁白 · 测试',
        group: '未分组',
        fileSizeBytes: 12 * 1024,
        durationSeconds: 0,
        resolvedImage: MemoryImage(kTestPngBlue),
      ),
      MediaItemVm(
        id: 'med_audio_75s',
        assetId: 'asset_audio_75s',
        kind: MediaItemKind.audio,
        title: '长语音样本',
        subtitle: '旁白 · 1分15秒',
        group: '未分组',
        fileSizeBytes: 64 * 1024,
        durationSeconds: 75,
        resolvedImage: MemoryImage(kTestPngRed),
      ),
      ...items,
    ];
  }

  @override
  Future<void> dispose() async {
    if (!_customBg.isClosed) {
      await _customBg.close();
    }
    await super.dispose();
  }
}

void main() {
  group('Wave 9B · 真机实测 6 项核心 UI/UX 缺陷彻底修复回归', () {
    testWidgets(
      '1. 静默史官实时事件：node_evolving 灵动岛立即亮「史官归档中…」，node_evolved 切归档轻闪，evolution_failed 静默收回无残留',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Wave9Gateway();
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableSilentHistorian: true),
        );
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 初始空闲：灵动岛零占位
        expect(find.byKey(const Key('vela_dynamic_island_pill')), findsNothing);

        // A. 收到 node_evolving -> 灵动岛立即显示「史官归档中…」
        gw.emitBg(
          const GatewayBackgroundEvent(
            kind: 'active_tasks_changed',
            tasks: [
              ActiveTask(
                kind: TaskKind.chronicle,
                label: '史官归档中…',
                taskId: 'p_4',
              ),
            ],
            sessionId: 'sess_wugang_1',
            nodeId: 'p_4',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byKey(const Key('vela_dynamic_island_pill')), findsOneWidget);
        expect(find.text('史官归档中…'), findsOneWidget);

        // B. 收到 node_evolved -> 原地切为归档成功轻闪，随后自动收回
        gw.emitBg(const GatewayBackgroundEvent(kind: 'active_tasks_changed'));
        gw.emitBg(
          const GatewayBackgroundEvent(
            kind: 'node_evolved',
            sessionId: 'sess_wugang_1',
            nodeId: 'p_4',
            evolution: EvolutionSummaryVm(worldChangesCount: 2),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.text('已归档 2 项变化'), findsOneWidget);

        // 1.8 秒后轻闪自然收回
        await tester.pump(const Duration(milliseconds: 2000));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_dynamic_island_pill')), findsNothing);

        // C. 再次收到 node_evolving 后收到 evolution_failed -> 静默收回绝无残留
        gw.emitBg(
          const GatewayBackgroundEvent(
            kind: 'active_tasks_changed',
            tasks: [
              ActiveTask(
                kind: TaskKind.chronicle,
                label: '史官归档中…',
                taskId: 'p_4',
              ),
            ],
            sessionId: 'sess_wugang_1',
            nodeId: 'p_4',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.text('史官归档中…'), findsOneWidget);

        gw.emitBg(const GatewayBackgroundEvent(kind: 'active_tasks_changed'));
        gw.emitBg(
          const GatewayBackgroundEvent(
            kind: 'evolution_failed',
            sessionId: 'sess_wugang_1',
            nodeId: 'p_4',
            errorMessage: 'cancelled',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));
        expect(find.byKey(const Key('vela_dynamic_island_pill')), findsNothing);
        expect(find.text('史官归档中…'), findsNothing);

        // 离开舞台不影响后端的归档任务。
        gw.emitBg(
          const GatewayBackgroundEvent(
            kind: 'active_tasks_changed',
            tasks: [
              ActiveTask(
                taskId: 'historian',
                label: '史官归档中…',
                kind: TaskKind.chronicle,
              ),
            ],
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.byKey(const Key('vela_stage_back_btn')));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('史官归档中…'), findsOneWidget);
        gw.emitBg(const GatewayBackgroundEvent(kind: 'active_tasks_changed'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vela_dynamic_island_pill')), findsNothing);
      },
    );

    testWidgets(
      '2. 移动端 390×844 下段落 6 按钮微工具条单行无折行（所有按钮 top 相同），展开末段工具条温和滚底不被遮挡',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        await gw.saveNarrativePolicy(
          const NarrativePolicyVm(enableVoice: true, enableIllustrations: true),
        );
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 点击末段（p_4）唤起 6 按钮微工具条
        await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        const actionKeys = <String>[
          'vela_action_copy_p_4',
          'vela_action_speak_p_4',
          'vela_action_illustrate_p_4',
          'vela_action_reroll_p_4',
          'vela_action_branch_p_4',
          'vela_action_edit_p_4',
        ];
        final rects = <Rect>[];
        for (final key in actionKeys) {
          final finder = find.byKey(Key(key));
          expect(finder, findsOneWidget);
          rects.add(tester.getRect(finder));
        }

        // 全部 6 个按钮严格处于同一行（top 相同）
        final baseTop = rects.first.top;
        for (final r in rects) {
          expect(r.top, closeTo(baseTop, 0.5));
        }

        // 工具条底部完整露在输入框上方，未被底部输入舱切半
        final inputRect = tester.getRect(
          find.byKey(const Key('vela_stage_input_field')),
        );
        expect(rects.last.bottom, lessThanOrEqualTo(inputRect.top));
      },
    );

    testWidgets(
      '3. 移动端行动灵感默认折叠，点击 vela_stage_suggestions_toggle 展开，点选建议填稿后自动收起；桌面端保持常驻',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway(withPluginSuggestions: true);
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 移动端默认折叠行动灵感，展示输入栏左侧切换图标按钮
        expect(
          find.byKey(const Key('vela_stage_suggestions_toggle')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_action_suggestion_chips')),
          findsNothing,
        );

        // 点击切换按钮 -> 平滑展开行动灵感胶囊
        await tester.tap(
          find.byKey(const Key('vela_stage_suggestions_toggle')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_action_suggestion_chips')),
          findsOneWidget,
        );

        // 点选第一枚建议 -> 填入输入框并自动收起建议栏
        final firstChip = find
            .descendant(
              of: find.byKey(const Key('vela_action_suggestion_chips')),
              matching: find.byType(InkWell),
            )
            .first;
        await tester.tap(firstChip);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_action_suggestion_chips')),
          findsNothing,
        );
        final inputText = tester
            .widget<TextField>(find.byKey(const Key('vela_stage_input_field')))
            .controller!
            .text;
        expect(inputText, isNotEmpty);

        // 桌面端仍直接展示行动灵感芯片，零退化
        tester.view.physicalSize = const Size(1280, 860);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_action_suggestion_chips')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '4. 日常阅读态优雅渲染 **加粗** 与 *斜体* 且界面无原始星号，划词态保持原始字符精确选取',
      (tester) async {
        const story = '雨幕里，**琥珀灯塔**在*湿冷海风*中亮起。';
        final boldStart = story.indexOf('**琥珀灯塔**');
        final boldEnd = boldStart + '**琥珀灯塔**'.length;

        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(20),
                child: AnnotatableStoryText(
                  text: story,
                  annotationMode: false,
                  savedAnchors: <StoryAnnotationAnchor>[
                    StoryAnnotationAnchor(
                      id: 'anc_bold',
                      start: boldStart,
                      end: boldEnd,
                    ),
                  ],
                  highlightedAnchorId: 'anc_bold',
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        final richText = tester.widget<RichText>(find.byType(RichText));
        final rootSpan = richText.text as TextSpan;
        final plainRendered = rootSpan.toPlainText();

        // 显示文本无任何原始星号
        expect(plainRendered, '雨幕里，琥珀灯塔在湿冷海风中亮起。');
        expect(plainRendered, isNot(contains('*')));

        // 校验加粗与斜体样式均正确挂载
        final children = rootSpan.children!.whereType<TextSpan>().toList();
        expect(
          children.any(
            (s) =>
                s.text == '琥珀灯塔' && s.style?.fontWeight == FontWeight.w700,
          ),
          isTrue,
        );
        expect(
          children.any(
            (s) =>
                s.text == '湿冷海风' && s.style?.fontStyle == FontStyle.italic,
          ),
          isTrue,
        );

        // 切至划词模式：保持原始字符与精确选取
        final selections = <StoryTextRange>[];
        await tester.pumpWidget(
          wrapVelaTestApp(
            Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(20),
                child: AnnotatableStoryText(
                  text: story,
                  annotationMode: true,
                  onAddSelection: selections.add,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final annRich = tester.widget<RichText>(find.byType(RichText));
        expect(annRich.text.toPlainText(), story);

        final box = tester.getRect(find.byType(AnnotatableStoryText));
        await tester.tapAt(box.topLeft + const Offset(16, 10));
        await tester.pumpAndSettle();
        expect(selections, hasLength(1));
        expect(selections.first.slice(story), story);
      },
    );

    testWidgets(
      '5. B 层互动卡预览不含遗留书店按钮（拨亮柜台马灯 / 翻看潮汐账簿）与开发色票（--vela-bg），展示自然中文状态卡',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = DemoVelariaGateway();
        await gw.setSafeMode(false);
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
        await tester.pumpAndSettle();

        // 打开移动端玩法与互动卡底抽屉 -> 一步直达默认展开互动卡
        await tester.tap(find.byKey(const Key('vela_stage_mobile_hud_toggle')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('vela_micro_frontend_preview')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('vela_micro_frontend_csp_badge')),
          findsOneWidget,
        );
        expect(
          find.text('当前剧本包含自定义互动面板，已同步最新局内状态。'),
          findsOneWidget,
        );
        expect(find.text('拨亮柜台马灯'), findsNothing);
        expect(find.text('翻看潮汐账簿'), findsNothing);
        expect(find.textContaining('--vela-bg'), findsNothing);
        expect(find.textContaining('--vela-gold'), findsNothing);
      },
    );

    testWidgets(
      '6. 图片与音频顶栏带清晰「清理」按钮、无时长语音不显 0:00、媒体安全删除与一键安全清理均先确认并实时反馈刷新',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gw = _Wave9Gateway()..injectZeroDurationAudio = true;
        addTearDown(gw.dispose);

        await tester.pumpWidget(VelaApp(gateway: gw));
        await tester.pumpAndSettle();

        // 进入资源库 -> 图片与音频
        await tester.tap(find.byKey(const Key('vela_nav_library')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('素材库'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_lib_tab_media')));
        await tester.pumpAndSettle();

        // A. 顶栏带清晰「清理」按钮（不再是孤立图标）
        final cleanupBtn = find.byKey(
          const Key('vela_media_storage_cleanup_btn'),
        );
        expect(cleanupBtn, findsOneWidget);
        expect(
          find.descendant(of: cleanupBtn, matching: find.text('清理')),
          findsOneWidget,
        );

        // B. 切至音频筛选：0 秒语音不显 0:00，75 秒语音正确格式化为 1:15
        await tester.tap(find.text('音频'));
        await tester.pumpAndSettle();
        expect(find.textContaining('0:00'), findsNothing);
        expect(find.text('语音'), findsOneWidget);
        expect(find.text('语音 · 1:15'), findsOneWidget);

        // C. 媒体批量「安全删除」先弹确认框 -> 取消保留 -> 确认移出且不弹假撤销条并刷新存储统计
        await tester.tap(find.text('全部类型'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_lib_batch_toggle')));
        await tester.pumpAndSettle();

        final targetCard = find.byKey(
          const Key('vela_media_card_med_illus_1a'),
        );
        await tester.scrollUntilVisible(
          targetCard,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        await tester.tap(targetCard);
        await tester.pumpAndSettle();

        // 先点安全删除 -> 弹确认 -> 点取消保留
        await tester.tap(find.byKey(const Key('vela_lib_batch_delete')));
        await tester.pumpAndSettle();
        expect(find.text('删除已选媒体？'), findsOneWidget);
        expect(
          find.text(
            '将删除所选 1 项图片或音频记录（对应剧情段落中的该项插画或配音也会移除；角色头像与参考图原文件不受影响）。',
          ),
          findsOneWidget,
        );
        expect(find.text('确认删除'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_cancel')));
        await tester.pumpAndSettle();
        expect(targetCard, findsOneWidget);

        // 再点安全删除 -> 确认删除 -> 弹明确提示、无假撤销条、触发存储统计刷新
        final storageCallsBeforeDelete = gw.loadStorageStatsCalls;
        await tester.tap(find.byKey(const Key('vela_lib_batch_delete')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));

        expect(find.byKey(const Key('vela_undo_banner')), findsNothing);
        expect(find.text('已删除 1 项媒体记录'), findsOneWidget);
        expect(
          gw.loadStorageStatsCalls,
          greaterThan(storageCallsBeforeDelete),
        );
        await tester.pump(const Duration(seconds: 4));

        // D. 点击顶栏「清理」直达备份与存储并刷新实时存储统计
        final storageCallsBeforeJump = gw.loadStorageStatsCalls;
        await tester.tap(cleanupBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('vela_settings_backup_section')),
          findsOneWidget,
        );
        expect(gw.loadStorageStatsCalls, greaterThan(storageCallsBeforeJump));

        // E. 一键安全清理：有可回收空间先弹确认框 -> 确认后释放空间并刷新媒体库
        final mediaCallsBeforeGc = gw.listMediaCalls;
        await tester.tap(find.byKey(const Key('vela_storage_gc_btn')));
        await tester.pumpAndSettle();
        expect(find.text('一键安全清理？'), findsOneWidget);
        await tester.tap(find.byKey(const Key('vela_confirm_ok')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 220));

        expect(find.textContaining('安全清理完成，释放 31.0 MB'), findsOneWidget);
        expect(find.textContaining('可回收缓存 0 B'), findsOneWidget);
        expect(gw.listMediaCalls, greaterThan(mediaCallsBeforeGc));
        await tester.pump(const Duration(seconds: 4));

        // F. 再次点击一键安全清理（可回收 0 B）：不弹确认框，直接提示已洁净
        await tester.tap(find.byKey(const Key('vela_storage_gc_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text('一键安全清理？'), findsNothing);
        expect(find.text('当前空间已洁净，没有可回收的冗余缓存'), findsOneWidget);
        await tester.pump(const Duration(seconds: 4));
      },
    );
  });

  group('Wave 9D · 审查真缺陷清零回归', () {
    test('Emoji 段落 😀你好世界 UTF-16 ↔ Rust Unicode 标量偏移往返精确且不劈开代理对', () {
      const text = '😀你好世界';
      expect(text.length, 6);
      expect(text.runes.length, 5);

      // 逐标量索引往返精确
      const expectedUtf16 = <int>[0, 2, 3, 4, 5, 6];
      for (var scalar = 0; scalar <= 5; scalar++) {
        final utf16 = unicodeScalarToUtf16Offset(text, scalar);
        expect(utf16, expectedUtf16[scalar]);
        expect(utf16OffsetToUnicodeScalar(text, utf16), scalar);
      }

      // 划词切片对齐校验：「你好」UTF-16 [2, 4) ↔ 标量 [1, 3)
      final startUtf16 = text.indexOf('你好');
      final endUtf16 = startUtf16 + '你好'.length;
      expect(startUtf16, 2);
      expect(endUtf16, 4);
      final startScalar = utf16OffsetToUnicodeScalar(text, startUtf16);
      final endScalar = utf16OffsetToUnicodeScalar(text, endUtf16);
      expect(startScalar, 1);
      expect(endScalar, 3);
      expect(
        text.substring(
          unicodeScalarToUtf16Offset(text, startScalar),
          unicodeScalarToUtf16Offset(text, endScalar),
        ),
        '你好',
      );

      // 代理对中间偏移 (1) 安全停在标量起点，越界偏移安全 clamp
      expect(utf16OffsetToUnicodeScalar(text, 1), 0);
      expect(utf16OffsetToUnicodeScalar(text, -3), 0);
      expect(utf16OffsetToUnicodeScalar(text, 99), 5);
      expect(unicodeScalarToUtf16Offset(text, -2), 0);
      expect(unicodeScalarToUtf16Offset(text, 99), 6);
    });

    testWidgets('横向滑动 6 按钮微工具条不会触发外层滚动监听把工具条收起', (tester) async {
      // 320px 窄屏使 6 按钮横向滚动条真实可滑
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = DemoVelariaGateway();
      addTearDown(gw.dispose);

      await tester.pumpWidget(VelaApp(gateway: gw, openLatestOnStart: true));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('vela_passage_dialogue_p_4')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_action_copy_p_4')), findsOneWidget);
      expect(find.byKey(const Key('vela_action_edit_p_4')), findsOneWidget);

      // 横向拖动工具条
      await tester.drag(
        find.byKey(const Key('vela_action_copy_p_4')),
        const Offset(-120, 0),
      );
      await tester.pumpAndSettle();

      // 工具条仍保持展开，未被外层监听误收起
      expect(find.byKey(const Key('vela_action_copy_p_4')), findsOneWidget);
      expect(find.byKey(const Key('vela_action_edit_p_4')), findsOneWidget);
    });

    test('切会话保留全局史官任务，stream_resync 重新查询', () async {
      final gw = _Wave9Gateway();
      addTearDown(gw.dispose);
      final shell = AppShellController(gateway: gw);
      addTearDown(shell.dispose);
      final stage = StageSessionController(gateway: gw, shell: shell);
      addTearDown(stage.dispose);

      await stage.loadSessions(openLatest: true);
      final sid1 = stage.activeStage!.session.id;
      final chars = await gw.listCharacters();
      final second = await gw.startSession(characterId: chars.first.id);
      final sid2 = second.session.id;

      // 任务表跨会话，只有后端能够结束归档任务。
      await stage.openSession(sid1);
      final tasks = [
        for (final id in ['p_3', 'p_4'])
          ActiveTask(
            kind: TaskKind.chronicle,
            label: '史官',
            taskId: id,
            sessionId: sid1,
          ),
      ];
      gw.emitBg(
        GatewayBackgroundEvent(kind: 'active_tasks_changed', tasks: tasks),
      );
      await Future<void>.delayed(Duration.zero);
      expect(shell.tasks, hasLength(2));

      gw.emitBg(
        GatewayBackgroundEvent(
          kind: 'active_tasks_changed',
          tasks: tasks.sublist(1),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(shell.tasks.single.id, 'p_4');
      final gate = Completer<void>();
      gw.loadSessionGate = gate;
      gw.gatedSessionId = sid2;
      final switching = stage.openSession(sid2);
      expect(stage.isSwitchingSession, isTrue);
      expect(shell.tasks.single.id, 'p_4');
      gate.complete();
      await switching;
      expect(stage.activeStage!.session.id, sid2);
      expect(shell.tasks.single.id, 'p_4');
      gw.emitBg(const GatewayBackgroundEvent(kind: 'stream_resync'));
      await Future<void>.delayed(Duration.zero);
      expect(shell.tasks, isEmpty);
    });

    testWidgets('GC 预检异常弹出错误提示而非「空间已洁净」，实际释放 0 字节如实提示，媒体部分删除失败仍刷新列表与勾选', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gw = _Wave9Gateway();
      addTearDown(gw.dispose);

      // 1. 媒体批量删除中途失败：已删项必从列表和勾选里清除，并触发统计刷新与报错
      final shell = AppShellController(gateway: gw);
      addTearDown(shell.dispose);
      var dataChangedCalls = 0;
      var mediaDeletedCalls = 0;
      final lib = LibraryController(
        gateway: gw,
        shell: shell,
        onDataChanged: () => dataChangedCalls += 1,
        onMediaDeleted: () => mediaDeletedCalls += 1,
      );
      addTearDown(lib.dispose);
      await lib.loadAll();
      lib.setSection(LibrarySection.media);
      lib.toggleBatchMode();
      final firstId = lib.media[0].id;
      final secondId = lib.media[1].id;
      lib.toggleSelectItem(firstId);
      lib.toggleSelectItem(secondId);

      gw.partialFailMediaDelete = true;
      await lib.batchSafeDelete();

      expect(lib.media.any((m) => m.id == firstId), isFalse);
      expect(lib.media.any((m) => m.id == secondId), isTrue);
      expect(lib.selectedIds.contains(firstId), isFalse);
      expect(lib.selectedIds.contains(secondId), isTrue);
      expect(dataChangedCalls, greaterThan(0));
      expect(mediaDeletedCalls, greaterThan(0));
      expect(shell.statusToast, contains('删除媒体记录失败'));

      // 2. runSafeGc 返回未减少字节时如实提示 0 释放而非虚报旧值
      final settings = SettingsController(gateway: gw, shell: shell);
      addTearDown(settings.dispose);
      await settings.loadAll();
      gw.noopGc = true;
      await settings.runSafeGc();
      expect(shell.statusToast, '已完成扫描，没有可释放的冗余缓存');
      gw.noopGc = false;

      // 3. UI 端 GC 预检报错：弹明确错误提示而非「空间已洁净」
      await tester.pumpWidget(VelaApp(gateway: gw));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('vela_settings_tab_backupAndStorage')),
      );
      await tester.pumpAndSettle();

      gw.failLoadStorageStats = true;
      await tester.tap(find.byKey(const Key('vela_storage_gc_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('读取存储统计失败，请稍后重试'), findsOneWidget);
      expect(find.text('当前空间已洁净，没有可回收的冗余缓存'), findsNothing);
      expect(find.text('一键安全清理？'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
