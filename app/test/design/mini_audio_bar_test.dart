import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/widgets/engines/engines.dart';

import 'test_helpers.dart';

void main() {
  group('MiniAudioBar 贴底纤薄磨砂迷你播控条', () {
    testWidgets('播放/暂停、连续播控、重配、切声线、关闭与 60fps 进度丝滑联动', (tester) async {
      final clock = KaraokeClockController();
      addTearDown(clock.dispose);
      clock.syncAudioPosition(
        const Duration(seconds: 1),
        const Duration(seconds: 4),
        playing: false,
      );

      var isPlaying = true;
      var continuous = true;
      var regenCount = 0;
      var voiceCount = 0;
      var closed = false;

      await tester.pumpWidget(
        wrapVelaTestApp(
          theme: VelaTheme.stageDark,
          StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: MiniAudioBar(
                    clockController: clock,
                    state: MiniAudioPlaybackState(
                      speakerName: '林雾',
                      currentLineText: '灯塔在雨雾里亮起，仿佛在等待远航者归来。',
                      voiceName: '温润女声',
                      isPlaying: isPlaying,
                      continuousPlay: continuous,
                      currentIndex: 1,
                      totalCount: 5,
                    ),
                    onTogglePlayPause: () =>
                        setState(() => isPlaying = !isPlaying),
                    onToggleContinuous: () =>
                        setState(() => continuous = !continuous),
                    onRegenerate: () => regenCount += 1,
                    onSwitchVoice: () => voiceCount += 1,
                    onClose: () => closed = true,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('vela_mini_audio_bar')), findsOneWidget);
      expect(find.text('林雾'), findsOneWidget);
      expect(find.text('2/5'), findsOneWidget);
      expect(find.text('温润女声'), findsOneWidget);
      expect(find.textContaining('灯塔在雨雾里亮起'), findsOneWidget);

      // 切换播放/暂停
      await tester.tap(find.byKey(const Key('vela_mini_audio_play_pause')));
      await tester.pump();
      expect(isPlaying, isFalse);

      // 切换连续播放
      await tester.tap(find.byKey(const Key('vela_mini_audio_continuous')));
      await tester.pump();
      expect(continuous, isFalse);

      // 重配与切声线
      await tester.tap(find.byKey(const Key('vela_mini_audio_regenerate')));
      await tester.tap(find.byKey(const Key('vela_mini_audio_switch_voice')));
      await tester.pump();
      expect(regenCount, 1);
      expect(voiceCount, 1);

      // 外部时钟更新触发纤细进度条同步无报错
      clock.syncAudioPosition(
        const Duration(seconds: 3),
        const Duration(seconds: 4),
        playing: false,
      );
      await tester.pump();

      // 关闭播控条
      await tester.tap(find.byKey(const Key('vela_mini_audio_close')));
      await tester.pump();
      expect(closed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('窄屏（360px）自动精简声线胶囊为图标且零溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        wrapVelaTestApp(
          mediaSize: const Size(360, 640),
          Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: MiniAudioBar(
                  state: const MiniAudioPlaybackState(
                    speakerName: '林雾',
                    currentLineText: '这是一句很长很长的台词文本，用于测试窄屏单行省略与控件零溢出。',
                    voiceName: '沉稳旁白声线',
                    isPlaying: true,
                  ),
                  onTogglePlayPause: () {},
                  onToggleContinuous: () {},
                  onRegenerate: () {},
                  onSwitchVoice: () {},
                  onClose: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('vela_mini_audio_switch_voice')), findsOneWidget);
      expect(find.text('沉稳旁白声线'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
