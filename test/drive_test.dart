import 'dart:convert';
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pan_app/pages/file_list_page.dart';
import 'package:pan_app/services/api_client.dart';
import 'package:pan_app/services/download_service.dart';
import 'package:pan_app/services/token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const storage = TokenStorage();
  const host = 'https://cloud.example';
  const long = 'CocoAgent-android-0.3.3-非常非常长的文件名测试超出可视区域.apk';
  final requests = <http.Request>[];
  late ApiClient api;
  Future<void> setupDrive() async {
    SharedPreferences.setMockInitialValues({});
    await storage.saveToken('fixture');
    requests.clear();
    api = ApiClient(
        baseUrl: host,
        tokenStorage: storage,
        httpClient: MockClient((req) async {
          requests.add(req);
          expect(req.headers['authorization'], 'Bearer fixture');
          final data = switch (req.url.path) {
            '/api/files' when req.url.queryParameters['scope'] == 'team' => {
                'entries': [
                  for (final key in [
                    'users/a/test/子目录/共享.txt',
                    'users/b/test/另一个.txt',
                    'users/a/根.txt'
                  ])
                    {
                      'key': key,
                      'name': key.split('/').last,
                      'type': 'file',
                      'size': 6
                    }
                ]
              },
            '/api/files' => {
                'files': [],
                'entries': [
                  {'key': '资料/', 'name': '资料', 'type': 'folder'},
                  {'key': long, 'name': long, 'size': 352000, 'type': 'file'},
                  {
                    'key': 'note.txt',
                    'name': 'note.txt',
                    'size': 6,
                    'type': 'file'
                  }
                ]
              },
            '/api/quota' => {'used': 86, 'limit': 1000, 'trash': 10},
            '/api/trash' => {
                'items': [
                  {'id': 'r1', 'key': '旧文件', 'deleted_at': 1200}
                ]
              },
            '/api/shares' => {
                'items': [
                  {'id': 's1', 'key': '共享', 'expires_at': 1200}
                ]
              },
            _ => {'ok': true}
          };
          if (req.url.path.endsWith('/download')) {
            return http.Response.bytes(utf8.encode('预览'), 200);
          }
          return http.Response.bytes(utf8.encode(jsonEncode(data)), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }));
  }

  Future<void> mount(WidgetTester t, double width) async {
    await setupDrive();
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 805);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
        theme: width < 500 ? ThemeData.dark() : ThemeData.light(),
        home: FileListPage(
            apiClient: api,
            downloadService:
                DownloadService(baseUrl: host, tokenStorage: storage),
            tokenStorage: storage,
            onLoggedOut: () async {})));
    await t.pumpAndSettle();
  }

  testWidgets(
      'phone team files: separate owners, navigation, preview and read-only menu',
      (t) async {
    await mount(t, 360);
    Future<void> tap(Finder target) async {
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap(find.text('企业共享'));
    expect(find.text('test'), findsNWidgets(2));
    expect(find.text('根.txt'), findsOneWidget);
    expect(find.text('共享.txt'), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    await tap(find.textContaining('a · 文件夹').first);
    await tap(find.text('子目录'));
    await tap(find.text('共享.txt'));
    expect(requests.last.url.queryParameters['key'], 'users/a/test/子目录/共享.txt');
    Navigator.of(t.element(find.byType(AlertDialog))).pop();
    await t.pumpAndSettle();
    await tap(find.byTooltip('更多操作'));
    expect(find.text('删除'), findsNothing);
    expect(find.text('下载'), findsOneWidget);
    Navigator.of(t.element(find.byType(BottomSheet))).pop();
    await t.pumpAndSettle();
    await tap(find.byTooltip('上一级'));
    await tap(find.byTooltip('上一级'));
    expect(find.text('test'), findsNWidgets(2));
    await t.enterText(find.byType(TextField), '另一个');
    await t.pumpAndSettle();
    expect(find.text('另一个.txt'), findsOneWidget);
    await tap(find.text('我的文件'));
    expect(find.text('note.txt'), findsOneWidget);
  });

  for (final w in [320.0, 820.0, 1024.0]) {
    testWidgets('responsive drive $w', (t) async {
      await mount(t, w);
      expect(find.text(long), findsOneWidget);
      expect(find.text('CocoCloud'), w < 820 ? findsNothing : findsOneWidget);
      await t.tap(find.byType(Checkbox).first);
      await t.pumpAndSettle();
      expect(find.text('已选 3'), findsOneWidget);
      await t.tap(find.byTooltip('取消选择'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'note');
      await t.pumpAndSettle();
      expect(find.text(long), findsNothing);
      await t.tap(find.byTooltip('网格视图'));
      await t.pumpAndSettle();
      expect(find.byType(GridView), findsOneWidget);
      await t.tap(find.text('note.txt'));
      await t.pumpAndSettle();
      expect(find.byType(SelectableText), findsOneWidget);
      expect(t.widget<SelectableText>(find.byType(SelectableText)).data, '预览');
    });
  }
  testWidgets('secondary click, trash and restore', (t) async {
    await mount(t, 1024);
    await t.tap(find.text(long),
        buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    await t.tap(find.text('删除'));
    await t.pumpAndSettle();
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
    await t.tap(find.text('确定'));
    await t.pumpAndSettle();
    expect(
        jsonDecode(requests
            .firstWhere((r) => r.url.path.endsWith('/delete'))
            .body)['key'],
        long);
    await t.tap(find.text('回收站'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('还原'));
    await t.pumpAndSettle();
    expect(requests.any((r) => r.url.path == '/api/trash/restore'), isTrue);
  });
  test('large upload sends exact ranges and commits only after the final byte',
      () async {
    await setupDrive();
    const part = 16 * 1024 * 1024;
    final offsets = <int>[];
    final client = ApiClient(
        baseUrl: host,
        tokenStorage: storage,
        httpClient: MockClient((req) async {
          final action = req.url.pathSegments.last;
          if (action == 'start') {
            return http.Response(
                jsonEncode({'id': 'unit', 'partSize': part}), 200);
          }
          expect(req.headers['x-upload-id'], 'unit');
          if (action == 'part') {
            final start = int.parse(req.headers['x-upload-offset']!);
            offsets.add(start);
            expect(req.bodyBytes.length, start == 0 ? part : 3);
            if (start == part) expect(req.bodyBytes.last, 123);
            return http.Response(
                jsonEncode({'offset': start + req.bodyBytes.length}), 200);
          }
          expect(action, 'finish');
          expect(offsets, [0, part]);
          return http.Response(jsonEncode({'size': part + 3}), 201);
        }));
    final bytes = Uint8List(part + 3)..last = 123;
    double fraction = 0;
    await client.upload(
        '', XFile.fromData(bytes, path: 'test.dmg'), (p) => fraction = p,
        visibility: 'public');
    expect(fraction, 1);
    expect(offsets, [0, part]);
  });
  test('multipart upload with Chinese folder and file name', () async {
    await setupDrive();
    double fraction = 0;
    await api.upload(
        '目录/',
        XFile.fromData(Uint8List.fromList([65, 66]), path: '中文.txt'),
        (p) => fraction = p,
        visibility: 'public');
    final req = requests.single;
    expect(req.url.path, '/api/files/upload');
    expect(utf8.decode(req.bodyBytes), contains('中文.txt'));
    expect(utf8.decode(req.bodyBytes), contains('目录\r\n'));
    expect(fraction, 1);
  });
}
