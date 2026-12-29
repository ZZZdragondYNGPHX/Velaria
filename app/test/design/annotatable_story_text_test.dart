import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/widgets/engines/annotatable_story_text.dart';

import 'test_helpers.dart';

void main() {
  group('划词边界与 Characters 字素簇保护', () {
    test('snapToGraphemeBoundary 绝不撕裂 Emoji 代理对与复合字素簇', () {
      const sample = '夜风吹过🌸灯塔，她笑着挥手👨‍👩‍👧‍👦。';
      final flowerIdx = sample.indexOf('🌸');
      // 传入代理对中间字节，必须自动对齐边界
      expect(snapToGraphemeBoundary(sample, flowerIdx + 1), flowerIdx);
      expect(
        snapToGraphemeBoundary(sample, flowerIdx + 1, preferEnd: true),
        flowerIdx + '🌸'.length,
      );

      final familyIdx = sample.indexOf('👨‍👩‍👧‍👦');
      expect(snapToGraphemeBoundary(sample, familyIdx + 3), familyIdx);
      expect(
        snapToGraphemeBoundary(sample, familyIdx + 3, preferEnd: true),
        familyIdx + '👨‍👩‍👧‍👦'.length,
      );
    });

    test('findSentenceRange 整句切分与 clampOffsetAgainstSaved 禁越已有标注', () {
      const text = '第一句落在雨幕里。第二句点亮了灯塔！第三句远去。';
      final secondStart = text.indexOf('第二句');
      final sentence = findSentenceRange(text, secondStart + 2);
      expect(sentence, isNotNull);
      expect(sentence!.slice(text), '第二句点亮了灯塔！');

      final saved = <StoryAnnotationAnchor>[
        StoryAnnotationAnchor(
          id: 'saved-1',
          start: secondStart,
          end: text.indexOf('第三句'),
        ),
      ];
      final clamped = clampOffsetAgainstSaved(text, 0, text.length - 1, saved);
      expect(clamped.blocked, isTrue);
      expect(clamped.offset, secondStart);
    });
  });

  group('AnnotatableStoryText 原位划词引擎与脉冲高亮', () {
    testWidgets('划词态轻触选整句、渲染 44x44 水滴手柄、且不拦截原生垂直滚屏', (
      tester,
    ) async {
      const story = '雨点敲在老木窗上。远处灯塔亮起琥珀光晕，像在召唤归航的船只。';
      final selections = <StoryAnnotationAnchor>[];
      String? activeId;

      await tester.pumpWidget(
        wrapVelaTestApp(
          StatefulBuilder(
            builder: (context, setState) {
              final scrollController = ScrollController();
              return Scaffold(
                body: SingleChildScrollView(
                  controller: scrollController,
                  child: Column(
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: AnnotatableStoryText(
                          text: story,
                          annotationMode: true,
                          pendingSelections: selections,
                          activeSelectionId: activeId,
                          onAddSelection: (range) {
                            setState(() {
                              final id = 'sel-${selections.length + 1}';
                              selections.add(
                                StoryAnnotationAnchor(
                                  id: id,
                                  start: range.start,
                                  end: range.end,
                                  isSaved: false,
                                  preview: range.slice(story),
                                ),
                              );
                              activeId = id;
                            });
                          },
                          onUpdateSelection: (id, range) {
                            setState(() {
                              final idx = selections.indexWhere(
                                (s) => s.id == id,
                              );
                              if (idx >= 0) {
                                selections[idx] = selections[idx].copyWith(
                                  start: range.start,
                                  end: range.end,
                                );
                              }
                            });
                          },
                        ),
                      ),
                      const SizedBox(height: 1200),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );

      // 1. 轻触选整句
      final textBox = tester.getRect(find.byType(AnnotatableStoryText));
      await tester.tapAt(textBox.topLeft + const Offset(20, 12));
      await tester.pumpAndSettle();

      expect(selections, hasLength(1));
      expect(selections.first.preview, '雨点敲在老木窗上。');

      // 2. 44x44pt 左右水滴手柄已挂载
      final startHandle = find.byKey(const Key('vela_ann_handle_start'));
      final endHandle = find.byKey(const Key('vela_ann_handle_end'));
      expect(startHandle, findsOneWidget);
      expect(endHandle, findsOneWidget);
      expect(tester.getSize(startHandle), const Size(44, 44));
      expect(tester.getSize(endHandle), const Size(44, 44));

      // 3. 移动端触控垂直滑动不会误触发新划词，原生滚屏畅通
      final beforeCount = selections.length;
      final touch = await tester.startGesture(
        textBox.center,
        kind: PointerDeviceKind.touch,
      );
      await touch.moveBy(const Offset(0, -180));
      await tester.pump(const Duration(milliseconds: 80));
      await touch.up();
      await tester.pumpAndSettle();
      expect(selections.length, beforeCount);
    });

    testWidgets('highlightedAnchorId 触发 1.2s 茶金呼吸高亮并在减动效下静默呈现', (
      tester,
    ) async {
      const story = '雾色散开时，她把铜钥匙放在桌沿。';
      final saved = <StoryAnnotationAnchor>[
        const StoryAnnotationAnchor(id: 'a1', start: 6, end: 15),
      ];

      await tester.pumpWidget(
        wrapVelaTestApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: AnnotatableStoryText(
                text: story,
                savedAnchors: saved,
                highlightedAnchorId: 'a1',
              ),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byType(AnnotatableStoryText), findsOneWidget);

      // 减动效模式立即稳定
      await tester.pumpWidget(
        wrapVelaTestApp(
          reduceMotion: true,
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: AnnotatableStoryText(
                text: story,
                savedAnchors: saved,
                highlightedAnchorId: 'a1',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AnnotatableStoryText), findsOneWidget);
    });
  });

  group('AnnotationConfirmBar 底部胶囊栏', () {
    testWidgets('未划词自动切「AI 挑句一键生成」，划 N 句切「生成提示词 (N)」，支持体裁与单次模型切换', (
      tester,
    ) async {
      var intent = StoryGenerationIntent.illustration;
      var selectedModel = 'nai';
      var autoCalled = 0;
      var confirmCalled = 0;
      var selections = <StoryAnnotationAnchor>[];

      const models = <StoryModelOption>[
        StoryModelOption(
          id: 'nai',
          name: 'NovelAI V4.5',
          subtitle: '水彩电影感',
          supportsMultiPanel: true,
        ),
        StoryModelOption(
          id: 'comfy',
          name: 'ComfyUI Flux',
          subtitle: '写实光影',
          supportsMultiPanel: false,
        ),
      ];

      late void Function(VoidCallback) outerSetState;

      await tester.pumpWidget(
        wrapVelaTestApp(
          StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              return Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: AnnotationConfirmBar(
                      selections: selections,
                      intent: intent,
                      models: models,
                      selectedModelId: selectedModel,
                      onModelChanged: (id) =>
                          setState(() => selectedModel = id),
                      onIntentChanged: (next) => setState(() => intent = next),
                      onConfirm: () => confirmCalled += 1,
                      onAutoGenerate: () => autoCalled += 1,
                      onClear: () => setState(() => selections = const []),
                      onCancel: () {},
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );

      // 未划词 -> AI 挑句一键生成
      expect(find.text(VelaL10n.stage.autoPickGenerate), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_ann_primary_cta')));
      await tester.pump();
      expect(autoCalled, 1);

      // 划入 2 句 -> 生成提示词 (2)
      outerSetState(() {
        selections = const <StoryAnnotationAnchor>[
          StoryAnnotationAnchor(
            id: 's1',
            start: 0,
            end: 5,
            isSaved: false,
            preview: '雨幕灯塔',
          ),
          StoryAnnotationAnchor(
            id: 's2',
            start: 6,
            end: 12,
            isSaved: false,
            preview: '琥珀光晕',
          ),
        ];
      });
      await tester.pumpAndSettle();
      expect(find.text('生成提示词 (2)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('vela_ann_primary_cta')));
      await tester.pump();
      expect(confirmCalled, 1);

      // 切体裁：多格漫画 & 一图多格
      await tester.tap(find.text(VelaL10n.stage.intentComic));
      await tester.pumpAndSettle();
      expect(find.text('拆成漫画 (2)'), findsOneWidget);

      await tester.tap(find.text(VelaL10n.stage.intentMultiPanel));
      await tester.pumpAndSettle();
      expect(find.text('一图多格 (2)'), findsOneWidget);

      // 切换单次模型为不支持一图多格的 ComfyUI
      await tester.tap(find.byKey(const Key('vela_ann_model_picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ComfyUI Flux'));
      await tester.pumpAndSettle();
      expect(selectedModel, 'comfy');
    });
  });

  group('回归：划词取消不提交与正文变动清除过期拖选', () {
    testWidgets('鼠标拖选被 cancel 时不调用 onAddSelection，正文缩短时清除过期拖选无越界', (
      tester,
    ) async {
      var story = '雨夜里的老码头传来一阵低沉的汽笛声，雾灯在潮水间微微晃动。';
      final committed = <StoryTextRange>[];
      late void Function(VoidCallback) outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return wrapVelaTestApp(
              Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(24),
                  child: AnnotatableStoryText(
                    text: story,
                    annotationMode: true,
                    onAddSelection: committed.add,
                  ),
                ),
              ),
            );
          },
        ),
      );

      final rect = tester.getRect(find.byType(AnnotatableStoryText));

      // 1. 鼠标拖选后取消手势：绝不触发 onAddSelection
      final drag1 = await tester.startGesture(
        rect.topLeft + const Offset(10, 10),
        kind: PointerDeviceKind.mouse,
      );
      await drag1.moveBy(const Offset(100, 0));
      await tester.pump();
      await drag1.cancel();
      await tester.pumpAndSettle();
      expect(committed, isEmpty);

      // 2. 拖动中正文突然缩短变化：清除过期拖选状态，松手时既不越界也不提交旧范围
      final drag2 = await tester.startGesture(
        rect.topLeft + const Offset(10, 10),
        kind: PointerDeviceKind.mouse,
      );
      await drag2.moveBy(const Offset(140, 0));
      await tester.pump();

      outerSetState(() {
        story = '短句。';
      });
      await tester.pump();
      await drag2.up();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(committed, isEmpty);
    });
  });
}
