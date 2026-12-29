import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/widgets/engines/karaoke_sweep_text.dart';

import 'test_helpers.dart';

void main() {
  group('标点加权扫光时间轴与 60Hz 时钟插值', () {
    test('按字素区分正文、标点、拉丁数字与空白', () {
      final weights = computeKaraokeCharWeights('你好，世界。');
      expect(weights, <double>[1.0, 1.0, 0.35, 1.0, 1.0, 0.35]);

      expect(computeKaraokeCharWeights('你 A1.'), [1.0, 0.1, 0.45, 0.45, 0.35]);
      expect(karaokeRange('风🌙落。', 1, 3).textInside('风🌙落。'), '🌙落');
      const text = '风停了。云散开。';
      const dur = Duration(seconds: 4);
      final p1 = computeKaraokeProgress(text, const Duration(milliseconds: 500), dur);
      final p2 = computeKaraokeProgress(text, const Duration(milliseconds: 2000), dur);
      final p3 = computeKaraokeProgress(text, const Duration(milliseconds: 3960), dur);

      expect(p1.ratio, greaterThan(0));
      expect(p2.revealedGraphemes, greaterThanOrEqualTo(p1.revealedGraphemes));
      expect(p3.ratio, 1.0);
      expect(p3.revealedUtf16Offset, text.length);
    });

    testWidgets('KaraokeSweepText 60fps 推进全程零重排（layoutCount == 1）', (
      tester,
    ) async {
      final controller = KaraokeClockController();
      final diagnostics = KaraokeSweepDiagnostics();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        wrapVelaTestApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: SizedBox(
                width: 260,
                child: KaraokeSweepText(
                  text: '夜色温柔地覆过石板路，Velaria 的灯火在雨雾里轻轻摇曳。',
                  active: true,
                  controller: controller,
                  diagnostics: diagnostics,
                ),
              ),
            ),
          ),
        ),
      );

      expect(diagnostics.layoutCount, 1);
      final initialPaints = diagnostics.paintCount;

      // 同步真实音频后以 60Hz 帧间隔连续推进 15 帧
      controller.syncAudioPosition(
        Duration.zero,
        const Duration(seconds: 3),
        playing: true,
        playbackRate: 1.25,
      );

      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      // 播放全程 TextPainter 零重排，仅 Canvas 局部裁剪重绘
      expect(diagnostics.layoutCount, 1);
      expect(diagnostics.paintCount, greaterThan(initialPaints + 5));
      expect(controller.position, greaterThan(Duration.zero));

      // 暂停后静止 0 重绘
      controller.pause();
      await tester.pump();
      final pausedPaints = diagnostics.paintCount;
      await tester.pump(const Duration(milliseconds: 200));
      expect(diagnostics.paintCount, pausedPaints);
    });

    testWidgets('减动效模式下 KaraokeSweepText 优雅整句高亮且零崩溃', (tester) async {
      await tester.pumpWidget(
        wrapVelaTestApp(
          reduceMotion: true,
          const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(24),
              child: KaraokeSweepText(
                text: '这句台词在减动效模式下整句茶金高亮。',
                active: true,
                position: Duration(milliseconds: 500),
                duration: Duration(seconds: 2),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.byType(KaraokeSweepText), findsOneWidget);
    });

    testWidgets('回归：共享时钟交接给新视图后，旧视图卸载绝不误停新视图时钟', (tester) async {
      final sharedController = KaraokeClockController();
      addTearDown(sharedController.dispose);

      sharedController.syncAudioPosition(
        Duration.zero,
        const Duration(seconds: 4),
        playing: true,
      );

      var showOld = true;
      var showNew = false;
      late void Function(VoidCallback) outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return wrapVelaTestApp(
              Scaffold(
                body: Column(
                  children: <Widget>[
                    if (showOld)
                      KaraokeSweepText(
                        key: const Key('old_karaoke'),
                        text: '旧段落正在朗读。',
                        controller: sharedController,
                      ),
                    if (showNew)
                      KaraokeSweepText(
                        key: const Key('new_karaoke'),
                        text: '新段落已无缝接管共享时钟。',
                        controller: sharedController,
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      );

      await tester.pump(const Duration(milliseconds: 50));
      expect(sharedController.hasActiveTicker, isTrue);

      // 1. 新视图挂载并接管同一个共享时钟（同时旧视图仍在树中）
      outerSetState(() => showNew = true);
      await tester.pump(const Duration(milliseconds: 32));
      expect(sharedController.hasActiveTicker, isTrue);

      // 2. 旧视图卸载：绝不可把新视图已接管的时钟停掉
      outerSetState(() => showOld = false);
      await tester.pump(const Duration(milliseconds: 16));
      expect(sharedController.hasActiveTicker, isTrue);

      final posAfterUnmount = sharedController.position;
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(sharedController.position, greaterThan(posAfterUnmount));
    });

    testWidgets('回归：同组件切换 controller 与减动效往返零 Ticker 断言', (tester) async {
      final ctrlA = KaraokeClockController();
      final ctrlB = KaraokeClockController();
      addTearDown(ctrlA.dispose);
      addTearDown(ctrlB.dispose);

      ctrlA.syncAudioPosition(
        Duration.zero,
        const Duration(seconds: 3),
        playing: true,
      );
      ctrlB.syncAudioPosition(
        Duration.zero,
        const Duration(seconds: 3),
        playing: true,
      );

      KaraokeClockController? activeCtrl = ctrlA;
      var reduceMotion = false;
      late void Function(VoidCallback) outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return wrapVelaTestApp(
              reduceMotion: reduceMotion,
              Scaffold(
                body: KaraokeSweepText(
                  text: '切换时钟与减动效往返测试。',
                  controller: activeCtrl,
                ),
              ),
            );
          },
        ),
      );
      await tester.pump(const Duration(milliseconds: 32));

      // ctrlA -> null -> ctrlA -> ctrlB，叠加减动效往返
      outerSetState(() => activeCtrl = null);
      await tester.pump(const Duration(milliseconds: 16));
      outerSetState(() {
        activeCtrl = ctrlA;
        reduceMotion = true;
      });
      await tester.pump(const Duration(milliseconds: 16));
      outerSetState(() {
        activeCtrl = ctrlB;
        reduceMotion = false;
      });
      await tester.pump(const Duration(milliseconds: 32));

      expect(tester.takeException(), isNull);
      expect(ctrlB.hasActiveTicker, isTrue);
    });
  });
}
