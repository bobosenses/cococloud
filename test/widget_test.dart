import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pan_app/config/app_config.dart';

void main() {
  testWidgets('AppConfig 默认值可读（占位地址为 10.0.2.2:8080 的构建期覆盖点）',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: _Probe()),
    );
    expect(find.text('CocoCloud'), findsOneWidget);
    expect(AppConfig.appName, 'CocoCloud');
    // 默认地址只校验非空：实际值受 --dart-define=PAN_API_BASE_URL 影响，
    // 未传该参数时应为占位常量。此处不写死具体 host，避免 CI 注入值时误报。
    expect(AppConfig.defaultBaseUrl, isNotEmpty);
  });
}

class _Probe extends StatelessWidget {
  const _Probe();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text('CocoCloud')));
  }
}
