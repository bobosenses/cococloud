/// 文件 / 文件夹条目模型。
///
/// 服务端 `GET /api/files` 的真实字段（见 server/app.py `build_folder_view`）：
/// `entries` 数组，元素含 `name`、`key`（文件夹以 `/` 结尾）、
/// `type: file|folder`、`size`（文件夹为 null）、`updated_at`。
/// [FileItem.fromJson] 在此基础上做兼容解析：也接受 `path/id`、`is_dir`、
/// `type=dir`、`mime_type/mimeType/content_type` 等常见别名，方便联调期切换。
class FileItem {
  const FileItem({
    required this.key,
    required this.name,
    required this.isDirectory,
    this.size,
    this.mimeType,
    this.lastModified,
  });

  /// 服务端文件唯一标识（完整路径或 key），下载接口的 `key` 参数使用本字段。
  /// 例如 `photos/2024/cat.jpg`；文件夹通常以 `/` 结尾，但不依赖该约定。
  final String key;

  /// 展示用文件名（不含目录）。
  final String name;

  /// 是否为文件夹。
  final bool isDirectory;

  /// 文件大小（字节），文件夹通常为 null。
  final int? size;

  /// MIME 类型（服务端未返回时为 null，UI 会按扩展名兜底展示图标）。
  final String? mimeType;

  /// 最后修改时间（服务端未返回时为 null）。
  final DateTime? lastModified;

  factory FileItem.fromJson(Map<String, dynamic> json) {
    String pickString(List<String> candidates) {
      for (final candidate in candidates) {
        final value = json[candidate];
        if (value != null && value.toString().isNotEmpty) {
          return value.toString();
        }
      }
      return '';
    }

    final rawKey = pickString(const ['key', 'path', 'id', 'name']);
    final type = pickString(const ['type', 'kind']).toLowerCase();
    final isDirFlag = json['is_dir'] == true ||
        json['isDir'] == true ||
        json['is_directory'] == true ||
        json['isDirectory'] == true;
    final isDirectory = isDirFlag ||
        type == 'dir' ||
        type == 'directory' ||
        type == 'folder' ||
        rawKey.endsWith('/');

    final nameCandidate =
        pickString(const ['name', 'filename', 'file_name']);
    final name = nameCandidate.isNotEmpty
        ? basenameOf(nameCandidate)
        : basenameOf(rawKey);

    return FileItem(
      key: rawKey,
      name: name,
      isDirectory: isDirectory,
      size: _parseSize(json['size'] ?? json['file_size'] ?? json['length']),
      mimeType: _stringOrNull(
        json['mime_type'] ??
            json['mimeType'] ??
            json['content_type'] ??
            json['mimetype'],
      ),
      lastModified: _parseTime(
        json['updated_at'] ??
            json['last_modified'] ??
            json['modified_at'] ??
            json['mtime'],
      ),
    );
  }

  /// 解析文件列表接口的响应体，兼容两种主流形态：
  /// - 裸数组：`[ {...}, {...} ]`；
  /// - 包裹对象：`{ "files": [...] }`，也接受 `items/data/result/list/entries`。
  static List<FileItem> listFromJson(dynamic body) {
    dynamic raw;
    if (body is List) {
      raw = body;
    } else if (body is Map) {
      for (final key in const [
        'files',
        'items',
        'data',
        'result',
        'list',
        'entries',
        'children',
      ]) {
        final value = body[key];
        if (value is List) {
          raw = value;
          break;
        }
      }
    }
    if (raw is! List) return const [];

    return raw
        .whereType<Map>()
        .map(
          (entry) => FileItem.fromJson(
            entry.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList();
  }

  /// 小写扩展名（含点号），无扩展名时返回空串。
  String get extension {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot).toLowerCase();
  }

  bool get _typeSaysMedia {
    final mime = mimeType?.toLowerCase() ?? '';
    return mime.startsWith('image/') ||
        mime.startsWith('video/') ||
        mime.startsWith('audio/');
  }

  bool get isImage =>
      (mimeType?.toLowerCase().startsWith('image/') ?? false) ||
      const {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.svg', '.heic'}
          .contains(extension);

  bool get isVideo =>
      (mimeType?.toLowerCase().startsWith('video/') ?? false) ||
      const {'.mp4', '.mov', '.mkv', '.avi', '.webm', '.m4v'}.contains(extension);

  bool get isAudio =>
      (mimeType?.toLowerCase().startsWith('audio/') ?? false) ||
      const {'.mp3', '.wav', '.flac', '.aac', '.m4a', '.ogg'}.contains(extension);

  bool get isArchive => const {
        '.zip', '.rar', '.7z', '.tar', '.gz', '.bz2', '.xz',
      }.contains(extension);

  /// 是否可按「媒体类型」归类（图标着色兜底用）。
  bool get isMedia => _typeSaysMedia || isImage || isVideo || isAudio;

  @override
  String toString() =>
      'FileItem(key: $key, name: $name, isDirectory: $isDirectory, size: $size)';
}

/// 取路径最后一段（兼容 `/` 与 `\` 分隔符），去掉尾部斜杠。
String basenameOf(String path) {
  var result = path.trim();
  while (result.endsWith('/') || result.endsWith(r'\')) {
    result = result.substring(0, result.length - 1);
  }
  if (result.isEmpty) return result;
  final slash = result.lastIndexOf('/');
  final backslash = result.lastIndexOf(r'\');
  final index = slash > backslash ? slash : backslash;
  return index >= 0 ? result.substring(index + 1) : result;
}

String? _stringOrNull(dynamic value) {
  if (value == null) return null;
  final text = value.toString();
  return text.isEmpty ? null : text;
}

int? _parseSize(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

DateTime? _parseTime(dynamic value) {
  if (value == null) return null;
  if (value is num) {
    // 秒级时间戳 * 1000；毫秒级时间戳本身已足够大，不再放大。
    final millis = value > 100000000000 ? value.toInt() : value.toInt() * 1000;
    return DateTime.fromMillisecondsSinceEpoch(millis);
  }
  if (value is String) return DateTime.tryParse(value);
  return null;
}

/// 人类可读的文件大小，UI 副标题与测试共用。
String formatFileSize(int? size) {
  if (size == null) return '-';
  if (size < 1024) return '$size B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = size.toDouble();
  for (final unit in units) {
    value /= 1024;
    if (value < 1024 || unit == units.last) {
      return '${value.toStringAsFixed(1)} $unit';
    }
  }
  return '$size B';
}
