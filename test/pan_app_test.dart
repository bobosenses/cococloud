import 'package:flutter_test/flutter_test.dart';
import 'package:pan_app/models/file_item.dart';

void main() {
  group('FileItem.listFromJson（与 server/app.py build_folder_view 对齐）', () {
    test('解析服务端 entries：文件夹在前、type=file|folder、size 可空', () {
      final body = {
        'prefix': '',
        'entries': [
          {
            'name': 'subdir',
            'key': 'subdir/',
            'type': 'folder',
            'size': null,
            'updated_at': null,
          },
          {
            'name': 'hello.txt',
            'key': 'hello.txt',
            'type': 'file',
            'size': 12,
            'updated_at': '2024-01-01T00:00:00Z',
          },
        ],
      };

      final items = FileItem.listFromJson(body);

      expect(items, hasLength(2));
      expect(items[0].isDirectory, isTrue);
      expect(items[0].name, 'subdir');
      expect(items[0].key, 'subdir/');
      expect(items[1].isDirectory, isFalse);
      expect(items[1].name, 'hello.txt');
      expect(items[1].size, 12);
      expect(items[1].extension, '.txt');
    });

    test('兼容裸数组与别名字段（is_dir / mime_type）', () {
      final items = FileItem.listFromJson([
        {'key': 'a/b/cat.jpg', 'is_dir': false, 'size': '2048', 'mime_type': 'image/jpeg'},
        {'key': 'docs/', 'type': 'dir', 'size': null},
      ]);

      expect(items, hasLength(2));
      expect(items[0].name, 'cat.jpg');
      expect(items[0].isDirectory, isFalse);
      expect(items[0].isImage, isTrue);
      expect(items[0].size, 2048);
      expect(items[1].isDirectory, isTrue);
    });

    test('空响应返回空列表，不抛异常', () {
      expect(FileItem.listFromJson(null), isEmpty);
      expect(FileItem.listFromJson({'entries': <dynamic>[]}), isEmpty);
    });
  });

  group('formatFileSize', () {
    test('常见单位换算', () {
      expect(formatFileSize(null), '-');
      expect(formatFileSize(512), '512 B');
      expect(formatFileSize(2048), '2.0 KB');
      expect(formatFileSize(5 * 1024 * 1024), '5.0 MB');
    });
  });
}
