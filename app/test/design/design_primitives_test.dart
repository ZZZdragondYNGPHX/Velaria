import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:velaria/app/l10n.dart';
import 'package:velaria/app/theme.dart';
import 'package:velaria/design/design.dart';

import 'test_helpers.dart';

void main() {
  group('设计原语（Surface / Controls / Sheet / Modal）', () {
    testWidgets('VelaPortraitFrame 无图时渲染精装书封篆印首字占位', (tester) async {
      await tester.pumpWidget(
        wrapVelaTestApp(
          const Scaffold(
            body: Center(
              child: VelaPortraitFrame(
                name: '林雾',
                subtitle: '旧港守灯人',
                width: 112,
                height: 152,
                shape: VelaPortraitShape.bookCover,
              ),
            ),
          ),
        ),
      );

      expect(find.text('林'), findsOneWidget);
      expect(find.text('林雾'), findsOneWidget);
      expect(find.text('旧港守灯人'), findsOneWidget);
    });

    testWidgets('VelaShimmerBox 在减动效模式下零动画静默渲染', (tester) async {
      await tester.pumpWidget(
        wrapVelaTestApp(
          reduceMotion: true,
          const Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: VelaShimmerBox(aspectRatio: 16 / 9),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.byType(VelaShimmerBox), findsOneWidget);
    });

    testWidgets('VelaSegmentedSwitch 与 VelaPillButton 交互正常', (tester) async {
      var selected = 'a';
      var taps = 0;

      await tester.pumpWidget(
        wrapVelaTestApp(
          StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Column(
                children: <Widget>[
                  VelaSegmentedSwitch<String>(
                    value: selected,
                    onChanged: (v) => setState(() => selected = v),
                    options: const <VelaSegmentOption<String>>[
                      VelaSegmentOption(value: 'a', label: '纸页'),
                      VelaSegmentOption(value: 'b', label: '剧幕'),
                    ],
                  ),
                  VelaPillButton(
                    label: '继续演绎',
                    variant: VelaButtonVariant.primary,
                    onPressed: () => taps += 1,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('剧幕'));
      await tester.pumpAndSettle();
      expect(selected, 'b');

      await tester.tap(find.text('继续演绎'));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('showVelaSideSheet 支持 Escape 关闭且尊重 IME 组字保护', (tester) async {
      final textController = TextEditingController();
      addTearDown(textController.dispose);

      await tester.pumpWidget(
        wrapVelaTestApp(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: VelaPillButton(
                  label: '打开抽屉',
                  onPressed: () {
                    showVelaSideSheet<void>(
                      context: context,
                      title: '记忆抽屉',
                      builder: (_) => Padding(
                        padding: const EdgeInsets.all(16),
                        child: TextField(
                          key: const Key('sheet_ime_input'),
                          controller: textController,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开抽屉'));
      await tester.pumpAndSettle();
      expect(find.text('记忆抽屉'), findsOneWidget);

      // 模拟正在拼音 IME 组字中，按 Escape 不应关闭抽屉
      await tester.tap(find.byKey(const Key('sheet_ime_input')));
      await tester.pump();
      textController.value = const TextEditingValue(
        text: 'weimu',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('记忆抽屉'), findsOneWidget);

      // 组字完成后，再按 Escape 正常关闭抽屉
      textController.value = const TextEditingValue(
        text: 'Velaria',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange.empty,
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('记忆抽屉'), findsNothing);
    });

    testWidgets('showVelaModal 展示统一弹框并支持 Escape 关闭', (tester) async {
      await tester.pumpWidget(
        wrapVelaTestApp(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: VelaPillButton(
                  label: '打开弹框',
                  onPressed: () {
                    showVelaModal<void>(
                      context: context,
                      title: '新建角色',
                      subtitle: '纯净书页模态',
                      builder: (_) => const Text('角色设定正文'),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开弹框'));
      await tester.pumpAndSettle();
      expect(find.text('新建角色'), findsOneWidget);
      expect(find.text('角色设定正文'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('新建角色'), findsNothing);
    });
  });

  group('VelaRailShell 宽窄屏自适应 3 域外壳', () {
    testWidgets('宽屏默认 64px 精巧图标栏，可展开至 208px，切设置自动切工坊材质，任务点可弹任务抽屉', (
      tester,
    ) async {
      var destination = VelaDestination.stage;
      VelaMaterialKind? activeBodyKind;

      await tester.pumpWidget(
        wrapVelaTestApp(
          mediaSize: const Size(1080, 720),
          StatefulBuilder(
            builder: (context, setState) => VelaRailShell(
              destination: destination,
              onDestinationSelected: (d) => setState(() => destination = d),
              tasks: const <VelaRailTaskItem>[
                VelaRailTaskItem(
                  id: 't1',
                  title: '正在生成插画',
                  detail: '第 2 句 · 雾港灯塔',
                  progress: 0.65,
                ),
              ],
              child: Builder(
                builder: (inner) {
                  activeBodyKind = VelaTheme.of(inner).kind;
                  return Center(child: Text('当前域: ${destination.name}'));
                },
              ),
            ),
          ),
        ),
      );

      // 默认收起 64px
      expect(find.byKey(const Key('vela_desktop_rail')), findsOneWidget);
      expect(find.byKey(const Key('vela_narrow_bottom_bar')), findsNothing);
      expect(
        tester.getSize(find.byKey(const Key('vela_desktop_rail'))).width,
        64,
      );
      expect(activeBodyKind, VelaMaterialKind.stageLight);

      // 点击徽标展开至 208px，显示 3 域中文标签（分帧推进，验证动画过程零溢出）
      await tester.tap(find.byKey(const Key('vela_rail_toggle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 220));
      expect(
        tester.getSize(find.byKey(const Key('vela_desktop_rail'))).width,
        208,
      );
      expect(find.text(VelaL10n.nav.stage), findsOneWidget);
      expect(find.text(VelaL10n.nav.library), findsOneWidget);
      expect(find.text(VelaL10n.nav.settings), findsOneWidget);

      // 切换至设置域 -> 子树自动切入石膏工坊材质
      await tester.tap(find.byKey(const Key('vela_nav_settings')));
      await tester.pump();
      expect(destination, VelaDestination.settings);
      expect(activeBodyKind, VelaMaterialKind.workshopLight);

      // 点击底角任务脉冲指示点 -> 展开任务抽屉
      await tester.tap(find.byKey(const Key('vela_task_pulse')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('正在生成插画'), findsOneWidget);
      expect(find.text('65%'), findsOneWidget);
    });

    testWidgets('窄屏 (< 720px) 自动切换轻盈底栏且可切换 3 域', (tester) async {
      var destination = VelaDestination.stage;
      tester.view.physicalSize = const Size(480, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        wrapVelaTestApp(
          mediaSize: const Size(480, 800),
          reduceMotion: true,
          StatefulBuilder(
            builder: (context, setState) => VelaRailShell(
              destination: destination,
              onDestinationSelected: (d) => setState(() => destination = d),
              child: Center(child: Text('域: ${destination.name}')),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('vela_narrow_bottom_bar')), findsOneWidget);
      expect(find.byKey(const Key('vela_desktop_rail')), findsNothing);

      await tester.tap(find.byKey(const Key('vela_nav_library')));
      await tester.pumpAndSettle();
      expect(destination, VelaDestination.library);
    });

    testWidgets('回归：任务脉冲点「进行→完成→再进行」与减动效往返零重复创建 Ticker 断言', (
      tester,
    ) async {
      var tasks = const <VelaRailTaskItem>[
        VelaRailTaskItem(id: 't1', title: '生成插画', isActive: true),
      ];
      var reduceMotion = false;
      late void Function(VoidCallback) outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return wrapVelaTestApp(
              mediaSize: const Size(1080, 720),
              reduceMotion: reduceMotion,
              VelaRailShell(
                destination: VelaDestination.stage,
                onDestinationSelected: (_) {},
                tasks: tasks,
                child: const SizedBox.shrink(),
              ),
            );
          },
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // 进行 -> 完成（空闲）
      outerSetState(() {
        tasks = const <VelaRailTaskItem>[
          VelaRailTaskItem(id: 't1', title: '生成插画', isActive: false),
        ];
      });
      await tester.pump(const Duration(milliseconds: 100));

      // 完成 -> 再次进行（复现原 SingleTickerProviderStateMixin 重复创建 Ticker 崩溃）
      outerSetState(() {
        tasks = const <VelaRailTaskItem>[
          VelaRailTaskItem(id: 't2', title: '语音合成', isActive: true),
        ];
      });
      await tester.pump(const Duration(milliseconds: 200));

      // 减动效往返：false -> true -> false
      outerSetState(() => reduceMotion = true);
      await tester.pump(const Duration(milliseconds: 50));
      outerSetState(() => reduceMotion = false);
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('vela_task_pulse')), findsOneWidget);
    });

    testWidgets('回归：VelaShimmerBox 减动效往返（false→true→false）复用 Controller 零断言', (
      tester,
    ) async {
      var reduceMotion = false;
      late void Function(VoidCallback) outerSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            outerSetState = setState;
            return wrapVelaTestApp(
              reduceMotion: reduceMotion,
              const Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 240,
                    child: VelaShimmerBox(aspectRatio: 16 / 9),
                  ),
                ),
              ),
            );
          },
        ),
      );
      await tester.pump(const Duration(milliseconds: 180));

      outerSetState(() => reduceMotion = true);
      await tester.pump(const Duration(milliseconds: 50));

      outerSetState(() => reduceMotion = false);
      await tester.pump(const Duration(milliseconds: 180));

      outerSetState(() => reduceMotion = true);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(VelaShimmerBox), findsOneWidget);
    });

    testWidgets('回归：showVelaSideSheet 在 IME 组字态按 Esc 交还输入法（skipRemainingHandlers）且不触发外层关闭', (
      tester,
    ) async {
      final textController = TextEditingController();
      addTearDown(textController.dispose);
      var ancestorSawEscape = false;

      await tester.pumpWidget(
        wrapVelaTestApp(
          Focus(
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                ancestorSawEscape = true;
              }
              return KeyEventResult.ignored;
            },
            child: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: VelaPillButton(
                    label: '打开组字抽屉',
                    onPressed: () {
                      showVelaSideSheet<void>(
                        context: context,
                        title: '组字保护抽屉',
                        builder: (_) => Padding(
                          padding: const EdgeInsets.all(16),
                          child: TextField(
                            key: const Key('ime_skip_input'),
                            controller: textController,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开组字抽屉'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('ime_skip_input')));
      await tester.pump();
      textController.value = const TextEditingValue(
        text: 'nihao',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      await tester.pump();

      // 返回 skipRemainingHandlers：既不让上层 Focus/ModalRoute 误关抽屉，也不向平台报告 handled（保留给 IME 取消候选）
      final handledByFramework = await tester.sendKeyDownEvent(
        LogicalKeyboardKey.escape,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(handledByFramework, isFalse);
      expect(ancestorSawEscape, isFalse);
      expect(find.text('组字保护抽屉'), findsOneWidget);
    });
  });
}
