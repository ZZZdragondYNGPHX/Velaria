import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/widgets/engines/lightbox_curtain_view.dart';

import 'test_helpers.dart';

void main() {
  group('NsfwFrostedVeil 折叠态零解码护栏', () {
    testWidgets('折叠态绝不调用 childBuilder，一键掀开后才按需构建', (tester) async {
      var buildCalls = 0;

      await tester.pumpWidget(
        wrapVelaTestApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                height: 240,
                child: NsfwFrostedVeil(
                  initiallyFolded: true,
                  childBuilder: (_) {
                    buildCalls += 1;
                    return const Text('已解码真实画面');
                  },
                ),
              ),
            ),
          ),
        ),
      );

      expect(buildCalls, 0);
      expect(find.text(VelaL10n.gallery.nsfwFoldedTitle), findsOneWidget);
      expect(find.text('已解码真实画面'), findsNothing);

      // 一键掀开
      await tester.tap(find.byKey(const Key('vela_nsfw_reveal')));
      await tester.pumpAndSettle();
      expect(buildCalls, 1);
      expect(find.text('已解码真实画面'), findsOneWidget);

      // 重新折叠
      await tester.tap(find.byKey(const Key('vela_nsfw_refold')));
      await tester.pumpAndSettle();
      expect(find.text('已解码真实画面'), findsNothing);
      expect(buildCalls, 1);
    });
  });

  group('LightboxCurtainView 全屏灯箱 + 茶金拉帘双图对比 + 谱系参数卡', () {
    testWidgets('拉帘拖拽实时改变比例，Seed 一键复制与父图跳转、动作回调全部生效', (
      tester,
    ) async {
      String? copiedClipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            copiedClipboard = args['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      var avatarSet = false;
      var referenceSet = false;
      var favorited = false;
      String? jumpedParent;
      var closed = false;

      final items = <LightboxImageItem>[
        LightboxImageItem(
          id: 'img-parent',
          image: MemoryImage(kTestPngRed),
          quote: '雨落雾港，灯塔亮起。',
          modelName: 'NovelAI V4.5',
          styleName: '油画暮光',
          seed: 4200918,
          width: 1024,
          height: 1536,
          generationDuration: const Duration(milliseconds: 3400),
          positivePrompt: 'misty harbor, amber lighthouse, painterly',
          negativePrompt: 'blurry, lowres',
          lineageOperation: 'generate',
        ),
        LightboxImageItem(
          id: 'img-child',
          image: MemoryImage(kTestPngBlue),
          quote: '重绘后的雾港灯塔。',
          modelName: 'NovelAI V4.5',
          seed: 998877,
          lineageOperation: 'inpaint',
          parentItemId: 'img-parent',
          parentLabel: '查看父图 #1',
        ),
      ];

      await tester.pumpWidget(
        wrapVelaTestApp(
          LightboxCurtainView(
            items: items,
            initialIndex: 1,
            onToggleFavorite: (_) => favorited = true,
            onSetAsAvatar: (_) => avatarSet = true,
            onSetAsReference: (_) => referenceSet = true,
            onJumpToParent: (id) => jumpedParent = id,
            onClose: () => closed = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 顶部操作回调
      expect(find.text('2 / 2'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vela_lightbox_favorite')));
      await tester.tap(find.byKey(const Key('vela_lightbox_set_avatar')));
      await tester.tap(find.byKey(const Key('vela_lightbox_set_reference')));
      await tester.pump();
      expect(favorited, isTrue);
      expect(avatarSet, isTrue);
      expect(referenceSet, isTrue);

      // 2. 切入茶金拉帘双图对比并水平拖动改变分割比例
      await tester.tap(find.byKey(const Key('vela_lightbox_compare')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_curtain_handle')), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);

      final stageRect = tester.getRect(
        find.byKey(const Key('vela_curtain_stage')),
      );
      await tester.dragFrom(
        stageRect.center,
        Offset(stageRect.width * 0.25, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('50%'), findsNothing);

      // 3. 展开参数与血缘谱系抽屉 -> Seed 一键复制 -> 跳转父图
      await tester.tap(find.byKey(const Key('vela_lightbox_inspector_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_lightbox_inspector')), findsOneWidget);
      expect(find.text('998877'), findsOneWidget);

      await tester.tap(find.byKey(const Key('vela_lightbox_copy_seed')));
      await tester.pump();
      expect(copiedClipboard, '998877');
      expect(find.text(VelaL10n.common.copied), findsOneWidget);

      await tester.tap(find.byKey(const Key('vela_lightbox_parent_jump')));
      await tester.pumpAndSettle();
      expect(jumpedParent, 'img-parent');
      expect(find.text('1 / 2'), findsOneWidget);

      // 4. Esc 逐级关闭：先关参数抽屉，再退出灯箱
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vela_lightbox_inspector')), findsNothing);
      expect(closed, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(closed, isTrue);
    });

    testWidgets('回归：候选列表缩短、重排与清空时按 id 保持选中、重算对比索引且零越界崩溃', (
      tester,
    ) async {
      var closed = false;
      var items = <LightboxImageItem>[
        LightboxImageItem(
          id: 'a',
          image: MemoryImage(kTestPngRed),
          quote: '图 A',
        ),
        LightboxImageItem(
          id: 'b',
          image: MemoryImage(kTestPngBlue),
          quote: '图 B',
        ),
        LightboxImageItem(
          id: 'c',
          image: MemoryImage(kTestPngRed),
          quote: '图 C',
        ),
      ];
      late void Function(VoidCallback) outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return wrapVelaTestApp(
              LightboxCurtainView(
                items: items,
                initialIndex: 2,
                initialCompareMode: true,
                onClose: () => closed = true,
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('3 / 3'), findsOneWidget);
      expect(find.byKey(const Key('vela_curtain_handle')), findsOneWidget);

      // 1. 删除第一项：当前选中的 'c' 仍在列表中，应按 id 自动追踪到 2 / 2 且保持对比合法
      outerSetState(() {
        items = items.sublist(1); // ['b', 'c']
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.text('图 C'), findsOneWidget);

      // 2. 删除当前选中项 'c'，仅剩 1 项 ['b']：不越界且自动退出拉帘对比模式
      outerSetState(() {
        items = <LightboxImageItem>[items.first]; // ['b']
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('1 / 1'), findsOneWidget);
      expect(find.text('图 B'), findsOneWidget);
      expect(find.byKey(const Key('vela_curtain_handle')), findsNothing);

      // 3. 缩短为空列表：展示优雅空态并保留「退出灯箱」入口与 Esc 退出
      outerSetState(() {
        items = const <LightboxImageItem>[];
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('vela_lightbox_empty')), findsOneWidget);
      expect(find.text(VelaL10n.gallery.exitLightbox), findsOneWidget);

      await tester.tap(find.byKey(const Key('vela_lightbox_empty_close')));
      await tester.pump();
      expect(closed, isTrue);
    });
  });
}
