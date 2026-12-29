import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/app/theme.dart';

import 'test_helpers.dart';

void main() {
  group('VelaTheme 四套材质分化与排版/动效体系', () {
    test('浅色暖绒纸页与石膏工坊、深色暗场剧幕与黑曜石工坊色值精准分化', () {
      // 1. 浅色前台：暖绒纸页
      expect(VelaTheme.stageLight.canvas, const Color(0xFFF5F1E9));
      expect(VelaTheme.stageLight.surface, const Color(0xFFFCFBF7));
      expect(VelaTheme.stageLight.surfaceAlt, const Color(0xFFEFE9DF));
      expect(VelaTheme.stageLight.border, const Color(0xFFDFD6C7));
      expect(VelaTheme.stageLight.ink, const Color(0xFF211D19));
      expect(VelaTheme.stageLight.inkSoft, const Color(0xFF645C54));
      expect(VelaTheme.stageLight.terracotta, const Color(0xFFC85228));
      expect(VelaTheme.stageLight.teaGold, const Color(0xFFA6752D));
      expect(VelaTheme.stageLight.isWorkshop, isFalse);

      // 2. 浅色设置：冷静石膏工坊
      expect(VelaTheme.workshopLight.canvas, const Color(0xFFECEAE5));
      expect(VelaTheme.workshopLight.surface, const Color(0xFFF7F6F3));
      expect(VelaTheme.workshopLight.border, const Color(0xFFDCD8D0));
      expect(VelaTheme.workshopLight.isWorkshop, isTrue);
      expect(
        VelaTheme.workshopLight.canvas,
        isNot(VelaTheme.stageLight.canvas),
      );

      // 3. 深色前台：暗场剧幕
      expect(VelaTheme.stageDark.canvas, const Color(0xFF141316));
      expect(VelaTheme.stageDark.surface, const Color(0xFF1B1C22));
      expect(VelaTheme.stageDark.surfaceAlt, const Color(0xFF23252E));
      expect(
        VelaTheme.stageDark.border,
        const Color.fromRGBO(255, 255, 255, 0.09),
      );
      expect(VelaTheme.stageDark.ink, const Color(0xFFEFEAE1));
      expect(VelaTheme.stageDark.inkSoft, const Color(0xFF9B958C));
      expect(VelaTheme.stageDark.terracotta, const Color(0xFFE06D44));
      expect(VelaTheme.stageDark.teaGold, const Color(0xFFDDA958));
      expect(VelaTheme.stageDark.isWorkshop, isFalse);

      // 4. 深色设置：黑曜石工坊
      expect(VelaTheme.workshopDark.canvas, const Color(0xFF0E1015));
      expect(VelaTheme.workshopDark.surface, const Color(0xFF151821));
      expect(
        VelaTheme.workshopDark.border,
        const Color.fromRGBO(255, 255, 255, 0.07),
      );
      expect(VelaTheme.workshopDark.isWorkshop, isTrue);
      expect(VelaTheme.workshopDark.canvas, isNot(VelaTheme.stageDark.canvas));

      // 星盘矿物语义色
      expect(VelaTheme.stageLight.entity, const Color(0xFF2C5266));
      expect(VelaTheme.stageDark.entity, const Color(0xFF6FA3B5));
      expect(VelaTheme.stageLight.event, const Color(0xFFB85D3B));
      expect(VelaTheme.stageDark.event, const Color(0xFFD97757));
      expect(VelaTheme.stageLight.loop, const Color(0xFFC88A2B));
      expect(VelaTheme.stageDark.loop, const Color(0xFFE0A94D));
      expect(VelaTheme.stageLight.rift, const Color(0xFF7A4B7B));
      expect(VelaTheme.stageDark.rift, const Color(0xFFB584B8));
      expect(VelaTheme.stageLight.success, const Color(0xFF25855A));
      expect(VelaTheme.stageDark.success, const Color(0xFF4EA67B));
      expect(VelaTheme.stageLight.danger, const Color(0xFFB83232));
      expect(VelaTheme.stageDark.danger, const Color(0xFFE06060));
    });

    test('排版回退链、17px/1.82 正文、等宽数字与圆角阶梯符合总纲', () {
      final reading = VelaTypography.reading();
      expect(reading.fontSize, 17.0);
      expect(reading.height, 1.82);
      expect(reading.fontFamily, 'Noto Serif CJK SC');
      expect(reading.fontFamilyFallback, contains('Source Han Serif SC'));
      expect(reading.fontFamilyFallback, contains('Songti SC'));

      final tabular = VelaTypography.tabular();
      expect(tabular.fontFeatures, contains(const FontFeature.tabularFigures()));

      expect(VelaRadius.sm, 8);
      expect(VelaRadius.md, 12);
      expect(VelaRadius.lg, 18);
      expect(VelaRadius.pill, 999);

      final mid = VelaTheme.stageLight.lerp(VelaTheme.stageDark, 0.5);
      expect(
        mid.canvas,
        Color.lerp(VelaTheme.stageLight.canvas, VelaTheme.stageDark.canvas, 0.5),
      );
    });

    testWidgets('VelaWorkshopScope 自动按当前明暗切换石膏/黑曜石工坊材质', (tester) async {
      late VelaTheme stageRead;
      late VelaTheme workshopRead;

      await tester.pumpWidget(
        wrapVelaTestApp(
          theme: VelaTheme.stageDark,
          Builder(
            builder: (context) {
              stageRead = VelaTheme.of(context);
              return VelaWorkshopScope(
                child: Builder(
                  builder: (inner) {
                    workshopRead = VelaTheme.of(inner);
                    return const SizedBox.shrink();
                  },
                ),
              );
            },
          ),
        ),
      );

      expect(stageRead.kind, VelaMaterialKind.stageDark);
      expect(workshopRead.kind, VelaMaterialKind.workshopDark);
      expect(workshopRead.canvas, const Color(0xFF0E1015));
    });

    testWidgets('velaDuration 同时尊重系统 disableAnimations 与应用减动效开关', (
      tester,
    ) async {
      late Duration normalDuration;
      late Duration appReducedDuration;
      late Duration systemDisabledDuration;

      await tester.pumpWidget(
        wrapVelaTestApp(
          Builder(
            builder: (context) {
              normalDuration = velaDuration(context, VelaMotion.drawerMs);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(normalDuration, const Duration(milliseconds: 200));

      await tester.pumpWidget(
        wrapVelaTestApp(
          reduceMotion: true,
          Builder(
            builder: (context) {
              appReducedDuration = velaDuration(context, VelaMotion.drawerMs);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(appReducedDuration, Duration.zero);

      await tester.pumpWidget(
        wrapVelaTestApp(
          disableSystemAnimations: true,
          Builder(
            builder: (context) {
              systemDisabledDuration = velaDuration(
                context,
                VelaMotion.cgFadeMs,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(systemDisabledDuration, Duration.zero);
    });
  });

  group('VelaL10n 奥卡姆自然中文词库校验', () {
    test('不含工程黑话与 GPT 腔，高频文案自然直白', () {
      final allStrings = <String>[
        VelaL10n.brandName,
        VelaL10n.brandSubtitle,
        VelaL10n.nav.stage,
        VelaL10n.nav.library,
        VelaL10n.nav.settings,
        VelaL10n.nav.expandRail,
        VelaL10n.nav.collapseRail,
        VelaL10n.nav.tasksTitle,
        VelaL10n.nav.tasksIdle,
        VelaL10n.nav.noActiveTasks,
        VelaL10n.stage.sending,
        VelaL10n.stage.stopGenerating,
        VelaL10n.stage.regenerate,
        VelaL10n.stage.reroll,
        VelaL10n.stage.branchWorldline,
        VelaL10n.stage.nextTurn,
        VelaL10n.stage.edit,
        VelaL10n.stage.readAloud,
        VelaL10n.stage.stopReading,
        VelaL10n.stage.illustrate,
        VelaL10n.stage.switchOpening,
        VelaL10n.stage.annotateIllustrate,
        VelaL10n.stage.thinkingTitle,
        VelaL10n.stage.evolutionLabel,
        VelaL10n.stage.directorLog,
        VelaL10n.stage.intentIllustration,
        VelaL10n.stage.intentComic,
        VelaL10n.stage.intentMultiPanel,
        VelaL10n.stage.autoPickGenerate,
        VelaL10n.stage.generatePrompts(3),
        VelaL10n.audio.play,
        VelaL10n.audio.pause,
        VelaL10n.audio.continuousPlay,
        VelaL10n.audio.regenerateVoice,
        VelaL10n.audio.switchVoice,
        VelaL10n.gallery.compare,
        VelaL10n.gallery.exitLightbox,
        VelaL10n.gallery.nsfwFoldedTitle,
        VelaL10n.gallery.nsfwReveal,
        VelaL10n.memory.worldAndState,
        VelaL10n.memory.starMap,
        VelaL10n.memory.recallXRay,
        VelaL10n.memory.branchesAndGallery,
        VelaL10n.memory.kindEntity,
        VelaL10n.memory.kindFact,
        VelaL10n.memory.kindLoop,
        VelaL10n.memory.kindRift,
        VelaL10n.memory.loadingStarMap,
        VelaL10n.memory.recallLivePreview,
        VelaL10n.game.statusTrackers,
        VelaL10n.game.inventory,
        VelaL10n.game.actionSuggestions,
        VelaL10n.game.diceRoll,
        VelaL10n.game.interactiveCard,
        VelaL10n.game.sandboxIsolated,
        VelaL10n.library.characters,
        VelaL10n.library.worlds,
        VelaL10n.library.skills,
        VelaL10n.library.trackers,
        VelaL10n.workshop.modelsAndMedia,
        VelaL10n.workshop.searchAndMcp,
        VelaL10n.common.confirm,
        VelaL10n.common.cancel,
      ];

      const banned = <String>[
        '接纳',
        '本步已采用',
        '处理方法',
        '参考选取策略',
        '固定版本',
        '选用记录',
        '世界值',
        '时间步',
        'connectionEpoch',
        '切换变体',
        '换个写法',
        '续写',
        '群聊',
        '轮流发言',
        '静音角色',
        '有声剧场',
        '全屏放映',
        '资料条目',
        '我的身份',
        'Persona',
      ];

      for (final text in allStrings) {
        expect(text.trim(), isNotEmpty);
        for (final forbidden in banned) {
          expect(
            text.contains(forbidden),
            isFalse,
            reason: '文案「$text」不应包含禁用词「$forbidden」',
          );
        }
      }

      expect(VelaL10n.brandName, 'Velaria');
      expect(VelaL10n.stage.sending, '发送中');
      expect(VelaL10n.stage.regenerate, '重新生成');
      expect(VelaL10n.stage.reroll, '重刷');
      expect(VelaL10n.stage.branchWorldline, '分叉');
      expect(VelaL10n.stage.nextTurn, '续一轮');
      expect(VelaL10n.stage.edit, '编辑');
      expect(VelaL10n.stage.readAloud, '朗读');
      expect(VelaL10n.stage.illustrate, '配图');
      expect(VelaL10n.stage.switchOpening, '切换开场白');
      expect(VelaL10n.stage.annotateIllustrate, '划词配图');
      expect(VelaL10n.stage.evolutionLabel, '世界演化');
      expect(VelaL10n.stage.directorLog, '导演场记');
      expect(VelaL10n.library.skills, 'Agent 技艺');
      expect(VelaL10n.library.trackers, '玩法轨道');
      expect(VelaL10n.memory.worldAndState, '世界与状态');
      expect(VelaL10n.memory.starMap, '记忆星图');
      expect(VelaL10n.memory.recallXRay, '召回透视');
      expect(VelaL10n.memory.branchesAndGallery, '分支与插画');
    });
  });
}
