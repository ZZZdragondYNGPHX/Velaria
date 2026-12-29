import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:velaria/app/app.dart';
import 'package:velaria/state/native_velaria_gateway.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('原生空库启动后可在书架找到内置剧本', (tester) async {
    final dir = await Directory.systemTemp.createTemp('velaria-launch-');
    addTearDown(() => dir.delete(recursive: true));
    final gateway = await NativeVelariaGateway.open(
      databasePath: '${dir.path}/velaria.db',
    );
    addTearDown(gateway.dispose);
    await tester.pumpWidget(VelaApp(gateway: gateway));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vela_nav_library')));
    final title = find.text('重生高中之我的大脑有AI');
    for (var i = 0; i < 100 && title.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(title, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
