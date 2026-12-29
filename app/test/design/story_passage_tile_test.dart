import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'test_helpers.dart';

void main() {
  group('StoryPassageTile 一体化书页 + 轻量气泡原位舞台', () {
    testWidgets('旁白书页、角色轻气泡与玩家暖赤陶卡三态清晰渲染，思考过程默认折叠可展开', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapVelaTestApp(
          Scaffold(
            body: ListView(
              children: const <Widget>[
                StoryPassageTile(
                  id: 'p-narr',
                  kind: StoryPassageKind.narration,
                  content: '夜雾漫过石桥，河面漂起几盏微弱的灯火。',
                ),
                StoryPassageTile(
                  id: 'p-dial',
                  kind: StoryPassageKind.dialogue,
                  speakerName: '林雾',
                  speakerSubtitle: '旧港守灯人',
                  thinking: '先确认钥匙是否还在她衣袋里，再决定是否说出钟楼的事。',
                  content: '“这把铜钥匙，我替你留到天亮。”',
                ),
                StoryPassageTile(
                  id: 'p-player',
                  kind: StoryPassageKind.player,
                  speakerName: '我',
                  content: '我接过铜钥匙，顺着雾气望向灯塔方向。',
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('vela_passage_narration_p-narr')), findsOneWidget);
      expect(find.byKey(const Key('vela_passage_dialogue_p-dial')), findsOneWidget);
      expect(find.byKey(const Key('vela_passage_player_p-player')), findsOneWidget);
      expect(find.text('林雾'), findsOneWidget);
      expect(find.text('旧港守灯人'), findsOneWidget);

      // 思考过程默认折叠，点击后展开，再点收起
      expect(find.byKey(const Key('vela_passage_thinking_body_p-dial')), findsNothing);
      await tester.tap(find.byKey(const Key('vela_passage_thinking_toggle_p-dial')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_passage_thinking_body_p-dial')), findsOneWidget);
      expect(find.textContaining('先确认钥匙'), findsOneWidget);

      await tester.tap(find.byKey(const Key('vela_passage_thinking_toggle_p-dial')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_passage_thinking_body_p-dial')), findsNothing);
    });

    testWidgets('原位朗读零模式切换（AnnotatableStoryText ↔ KaraokeSweepText），末楼才显示重刷', (
      tester,
    ) async {
      final clock = KaraokeClockController();
      addTearDown(clock.dispose);
      clock.syncAudioPosition(
        const Duration(milliseconds: 500),
        const Duration(seconds: 3),
        playing: true,
      );

      var isSpeaking = false;
      var speakCalls = 0;
      var rerollCalls = 0;
      var branchCalls = 0;
      var editCalls = 0;
      late void Function(VoidCallback) outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return wrapVelaTestApp(
              Scaffold(
                body: ListView(
                  children: <Widget>[
                    // 非末楼：不应出现重刷
                    StoryPassageTile(
                      id: 'p-old',
                      kind: StoryPassageKind.narration,
                      content: '前一段落内容。',
                      isLastPassage: false,
                      alwaysShowActions: true,
                      onSpeak: () {},
                      onReroll: () => rerollCalls += 1,
                      onBranch: () {},
                    ),
                    // 末楼：支持全部动作与原位朗读切换
                    StoryPassageTile(
                      id: 'p-last',
                      kind: StoryPassageKind.dialogue,
                      speakerName: '林雾',
                      content: '雾色将尽，现在就启程吧。',
                      isLastPassage: true,
                      isSpeaking: isSpeaking,
                      karaokeController: clock,
                      alwaysShowActions: true,
                      onSpeak: () {
                        speakCalls += 1;
                        setState(() => isSpeaking = !isSpeaking);
                      },
                      onIllustrate: () {},
                      onReroll: () => rerollCalls += 1,
                      onBranch: () => branchCalls += 1,
                      onEdit: () => editCalls += 1,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );

      // 非末楼无重刷，末楼有重刷
      expect(find.byKey(const Key('vela_action_reroll_p-old')), findsNothing);
      expect(find.byKey(const Key('vela_action_reroll_p-last')), findsOneWidget);

      // 常态原位为 AnnotatableStoryText
      expect(find.byKey(const Key('vela_passage_annotatable_p-last')), findsOneWidget);
      expect(find.byKey(const Key('vela_passage_karaoke_p-last')), findsNothing);

      // 点击「朗读」-> 原位直接切为 KaraokeSweepText（零弹窗、零模式切换）
      await tester.tap(find.byKey(const Key('vela_action_speak_p-last')));
      await tester.pump(const Duration(milliseconds: 50));
      expect(speakCalls, 1);
      expect(find.byKey(const Key('vela_passage_karaoke_p-last')), findsOneWidget);
      expect(find.byKey(const Key('vela_passage_annotatable_p-last')), findsNothing);

      // 再次点击停止朗读 -> 无缝回到 AnnotatableStoryText
      outerSetState(() => isSpeaking = false);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('vela_passage_annotatable_p-last')), findsOneWidget);

      await tester.tap(find.byKey(const Key('vela_action_reroll_p-last')));
      await tester.tap(find.byKey(const Key('vela_action_branch_p-last')));
      await tester.tap(find.byKey(const Key('vela_action_edit_p-last')));
      await tester.pump();
      expect(rerollCalls, 1);
      expect(branchCalls, 1);
      expect(editCalls, 1);
    });

    testWidgets('InlineIllustrationCard 引文胶囊触发 1.2s 原文脉冲、候选计数 2/4、NSFW 折叠与直进灯箱', (
      tester,
    ) async {
      String? quoteTappedCardId;
      int? openedLightboxIndex;
      int? candidateChangedTo;

      final normalCard = InlineIllustrationData(
        id: 'ill-1',
        anchorId: 'anc-1',
        quote: '琥珀灯塔在雨幕里亮起',
        activeIndex: 1,
        candidates: <LightboxImageItem>[
          LightboxImageItem(id: 'c1', image: MemoryImage(kTestPngRed)),
          LightboxImageItem(id: 'c2', image: MemoryImage(kTestPngBlue)),
          LightboxImageItem(id: 'c3', image: MemoryImage(kTestPngRed)),
          LightboxImageItem(id: 'c4', image: MemoryImage(kTestPngBlue)),
        ],
      );

      final nsfwCard = InlineIllustrationData(
        id: 'ill-nsfw',
        candidates: <LightboxImageItem>[
          LightboxImageItem(
            id: 'n1',
            image: MemoryImage(kTestPngRed),
            isNsfw: true,
          ),
        ],
      );

      await tester.pumpWidget(
        wrapVelaTestApp(
          Scaffold(
            body: ListView(
              children: <Widget>[
                StoryPassageTile(
                  id: 'p-illus',
                  kind: StoryPassageKind.narration,
                  content: '雨幕深处，琥珀灯塔在雨幕里亮起，照亮了归航的航道。',
                  savedAnchors: const <StoryAnnotationAnchor>[
                    StoryAnnotationAnchor(id: 'anc-1', start: 5, end: 15),
                  ],
                  illustrations: <InlineIllustrationData>[normalCard, nsfwCard],
                  onIllustrationQuoteTap: (card) => quoteTappedCardId = card.id,
                  onIllustrationOpenLightbox: (_, idx) =>
                      openedLightboxIndex = idx,
                  onIllustrationCandidateChanged: (_, next) =>
                      candidateChangedTo = next,
                ),
              ],
            ),
          ),
        ),
      );

      // 1. 候选计数 2/4 准确展示，点击切换至 3/4
      expect(find.text('2/4'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_inline_illus_counter_ill-1')));
      await tester.pump();
      expect(find.text('3/4'), findsOneWidget);
      expect(candidateChangedTo, 2);

      // 2. 点击左上引文胶囊触发原文 1.2s 茶金脉冲与回调
      await tester.tap(find.byKey(const Key('vela_inline_illus_quote_ill-1')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(quoteTappedCardId, 'ill-1');
      final annotatable = tester.widget<AnnotatableStoryText>(
        find.byKey(const Key('vela_passage_annotatable_p-illus')),
      );
      expect(annotatable.highlightedAnchorId, 'anc-1');

      // 1.2s 后脉冲自然结束，恢复安静阅读态
      await tester.pump(const Duration(milliseconds: 1100));
      final afterPulse = tester.widget<AnnotatableStoryText>(
        find.byKey(const Key('vela_passage_annotatable_p-illus')),
      );
      expect(afterPulse.highlightedAnchorId, isNull);

      // 3. 点击画框直进灯箱
      await tester.tap(find.byKey(const Key('vela_inline_illus_image_ill-1')));
      await tester.pump();
      expect(openedLightboxIndex, 2);

      // 4. NSFW 画框默认受 NsfwFrostedVeil 折叠保护
      expect(find.text(VelaL10n.gallery.nsfwFoldedTitle), findsOneWidget);
      expect(find.byKey(const Key('vela_inline_illus_image_ill-nsfw')), findsNothing);
    });

    testWidgets('EvolutionMicroGlyph 无变化隐身、世界演化亮茶金微点、待补抽亮提醒微点且可点击回调', (
      tester,
    ) async {
      var goldTaps = 0;
      var backfillTaps = 0;

      await tester.pumpWidget(
        wrapVelaTestApp(
          theme: VelaTheme.stageDark,
          Scaffold(
            body: ListView(
              children: <Widget>[
                const StoryPassageTile(
                  id: 'p-silent',
                  kind: StoryPassageKind.narration,
                  content: '安静无后台变化的纯文学段落。',
                  evolution: PassageEvolutionSummary(),
                ),
                StoryPassageTile(
                  id: 'p-gold',
                  kind: StoryPassageKind.narration,
                  content: '后台静默记录了线索与真随机掷骰。',
                  evolution: const PassageEvolutionSummary(
                    worldChangesCount: 2,
                    diceRolls: <DiceRollRecord>[
                      DiceRollRecord(expression: '1d100', total: 42),
                    ],
                  ),
                  onEvolutionTap: () => goldTaps += 1,
                ),
                StoryPassageTile(
                  id: 'p-backfill',
                  kind: StoryPassageKind.dialogue,
                  speakerName: '林雾',
                  content: '她说昨晚未曾见过钟楼失火。',
                  evolution: const PassageEvolutionSummary(
                    chronicleStatus: 'failed',
                  ),
                  onEvolutionTap: () => backfillTaps += 1,
                ),
              ],
            ),
          ),
        ),
      );

      // 无变化时不渲染微标
      expect(find.byKey(const Key('vela_evolution_glyph_p-silent')), findsNothing);

      // 静默演化亮茶金微点
      expect(find.byKey(const Key('vela_evolution_glyph_p-gold')), findsOneWidget);
      expect(find.byKey(const Key('vela_evolution_gold_dot')), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_evolution_glyph_p-gold')));
      await tester.pump();
      expect(goldTaps, 1);

      // 待补抽/失败亮提醒微点
      expect(find.byKey(const Key('vela_evolution_glyph_p-backfill')), findsOneWidget);
      expect(find.byKey(const Key('vela_evolution_backfill_dot')), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_evolution_glyph_p-backfill')));
      await tester.pump();
      expect(backfillTaps, 1);
    });

    testWidgets('窄屏移动端（360px）渲染零溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        wrapVelaTestApp(
          mediaSize: const Size(360, 760),
          Scaffold(
            body: ListView(
              children: <Widget>[
                StoryPassageTile(
                  id: 'm-1',
                  kind: StoryPassageKind.dialogue,
                  speakerName: '林雾',
                  speakerSubtitle: '旧港守灯人',
                  content: '这是一段用于校验 360px 窄屏下轻气泡、动作条与静默演化微标均零溢出的对话。',
                  isLastPassage: true,
                  alwaysShowActions: true,
                  evolution: const PassageEvolutionSummary(worldChangesCount: 1),
                  onSpeak: () {},
                  onIllustrate: () {},
                  onReroll: () {},
                  onBranch: () {},
                  onEdit: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
