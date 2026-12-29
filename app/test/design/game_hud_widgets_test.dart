import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/design/vela_controls.dart';
import 'package:velaria/widgets/engines/game_hud_widgets.dart';

import 'test_helpers.dart';

void main() {
  group('A 层原生声明式游戏 HUD（Tracker / Inventory / Suggestions / Dice）', () {
    testWidgets('TrackerHudStrip 渲染数值进度条、等宽数字、增减浮动微标与文本状态卡；空列表零渲染', (
      tester,
    ) async {
      String? tappedId;

      await tester.pumpWidget(
        wrapVelaTestApp(
          Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const TrackerHudStrip(trackers: <TrackerItemData>[]),
                TrackerHudStrip(
                  padding: const EdgeInsets.all(12),
                  onTrackerTap: (t) => tappedId = t.id,
                  trackers: const <TrackerItemData>[
                    TrackerItemData.numeric(
                      id: 'hp',
                      label: '生命值',
                      value: 68,
                      max: 100,
                      delta: -12,
                      tone: VelaBadgeTone.terracotta,
                      icon: Icons.favorite_border_rounded,
                    ),
                    TrackerItemData.numeric(
                      id: 'trust',
                      label: '信任度',
                      value: 45,
                      max: 100,
                      delta: 5,
                      tone: VelaBadgeTone.gold,
                    ),
                    TrackerItemData.text(
                      id: 'weather',
                      label: '雾港气象',
                      textValue: '骤雨初歇',
                      deltaLabel: '转晴',
                      tone: VelaBadgeTone.entity,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 空列表不占任何节点，非空列表正确渲染
      expect(find.byKey(const Key('vela_tracker_hud_strip')), findsOneWidget);
      expect(find.text('68 / 100'), findsOneWidget);
      expect(find.text('-12'), findsOneWidget);
      expect(find.text('45 / 100'), findsOneWidget);
      expect(find.text('+5'), findsOneWidget);
      expect(find.text('骤雨初歇'), findsOneWidget);
      expect(find.text('转晴'), findsOneWidget);

      await tester.tap(find.byKey(const Key('vela_tracker_card_hp')));
      await tester.pump();
      expect(tappedId, 'hp');
    });

    testWidgets('InventoryGridCard 支持空态、网格展示、点击展开物品详情浮卡与使用回调', (
      tester,
    ) async {
      String? usedItemId;
      var items = const <InventoryItemData>[
        InventoryItemData(
          id: 'key',
          name: '黄铜钥匙',
          quantity: 1,
          category: '关键线索',
          description: '刻有旧港徽记的沉重铜钥匙，齿痕尚新。',
          tone: VelaBadgeTone.gold,
          tags: <String>['可开锁', '灯塔'],
          usable: true,
        ),
        InventoryItemData(
          id: 'lantern',
          name: '煤油提灯',
          quantity: 2,
          category: '装备',
          description: '能在浓雾里照亮十步石阶。',
          tone: VelaBadgeTone.entity,
        ),
      ];
      late void Function(VoidCallback) outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return wrapVelaTestApp(
              theme: VelaTheme.stageDark,
              Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: InventoryGridCard(
                    items: items,
                    onUseItem: (item) => usedItemId = item.id,
                  ),
                ),
              ),
            );
          },
        ),
      );

      expect(find.text('黄铜钥匙'), findsOneWidget);
      expect(find.text('×2'), findsOneWidget);
      expect(find.byKey(const Key('vela_inv_detail_card')), findsNothing);

      // 点击物品展开详情浮卡并使用
      await tester.tap(find.byKey(const Key('vela_inv_item_key')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_inv_detail_card')), findsOneWidget);
      expect(find.text('刻有旧港徽记的沉重铜钥匙，齿痕尚新。'), findsOneWidget);
      expect(find.text('关键线索'), findsOneWidget);

      await tester.tap(find.byKey(const Key('vela_inv_use_button')));
      await tester.pump();
      expect(usedItemId, 'key');

      // 物品被移除后自动关闭详情并展示优雅空态
      outerSetState(() => items = const <InventoryItemData>[]);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_inv_detail_card')), findsNothing);
      expect(find.text(VelaL10n.game.emptyInventory), findsOneWidget);
    });

    testWidgets('ActionSuggestionChips 支持轻点填入、直发回调、减动效与数量上限', (
      tester,
    ) async {
      String? filled;
      String? directSent;

      await tester.pumpWidget(
        wrapVelaTestApp(
          reduceMotion: true,
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: ActionSuggestionChips(
                maxVisible: 3,
                suggestions: const <ActionSuggestionItem>[
                  ActionSuggestionItem(
                    id: 'a1',
                    label: '推开灯塔铁门',
                    promptText: '我握紧铜钥匙，试探着推开灯塔锈蚀的铁门。',
                  ),
                  ActionSuggestionItem(id: 'a2', label: '追问钟楼失火'),
                  ActionSuggestionItem(id: 'a3', label: '留在原处观察'),
                  ActionSuggestionItem(id: 'a4', label: '第四条被上限折叠'),
                ],
                onSelect: (item) => filled = item.effectivePrompt,
                onDirectSend: (item) => directSent = item.effectivePrompt,
              ),
            ),
          ),
        ),
      );

      expect(find.text('推开灯塔铁门'), findsOneWidget);
      expect(find.text('追问钟楼失火'), findsOneWidget);
      expect(find.text('留在原处观察'), findsOneWidget);
      expect(find.text('第四条被上限折叠'), findsNothing);

      await tester.tap(find.byKey(const Key('vela_suggestion_chip_a1')));
      await tester.pump();
      expect(filled, '我握紧铜钥匙，试探着推开灯塔锈蚀的铁门。');

      await tester.tap(find.byKey(const Key('vela_suggestion_send_a2')));
      await tester.pump();
      expect(directSent, '追问钟楼失火');
    });

    testWidgets('DiceRollBadge 准确呈现等宽公式、分解明细与结果色阶', (tester) async {
      const record = DiceRollRecord(
        expression: '2d6+3',
        total: 12,
        rolls: <int>[4, 5],
        modifier: 3,
        label: '侦查检定',
        outcome: DiceRollOutcome.criticalSuccess,
      );

      expect(record.formulaSummary, '2d6+3 → 12');
      expect(record.breakdownText, '2d6+3: [4, 5] + 3 = 12');

      var tapped = false;
      await tester.pumpWidget(
        wrapVelaTestApp(
          Scaffold(
            body: Center(
              child: DiceRollBadge(
                record: record,
                onTap: () => tapped = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('侦查检定'), findsOneWidget);
      expect(find.text('2d6+3 → 12'), findsOneWidget);

      await tester.tap(find.byType(DiceRollBadge));
      await tester.pump();
      expect(tapped, isTrue);
    });
  });
}
