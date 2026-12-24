import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'api_client.dart';
import 'token_storage.dart';

/// 下载进度回调：[received]/[total] 为字节数，[total] 未知时为 null。
typedef DownloadProgress = void Function(int received, int? total);

/// 下载完成后交给 UI 展示结果的对象。
class DownloadedFile {
  const DownloadedFile({
    required this.file,
    required this.bytesReceived,
    required this.totalBytes,
  });

  /// 已落盘的本地文件。
  final File file;

  /// 实际写入字节数。
  final int bytesReceived;

  /// 服务端 `Content-Length`（未知时为 null）。
  final int? totalBytes;

  /// 0~1 的进度（未知总量时为 null）。
  double? get progress {
    final total = totalBytes;
    if (total == null || total <= 0) return null;
    return (bytesReceived / total).clamp(0.0, 1.0);
  }
}

/// 流式下载 + 系统分享服务。
///
/// 链路：`GET /api/files/download?key=<key>`（带 Bearer 头）→ 边下边写文件，
/// 每收到一块数据就通过 [DownloadProgress] 回报进度，下完后可选调用
/// [shareDownloadedFile] 拉起系统分享面板（share_plus），转发到微信等应用。
class DownloadService {
  DownloadService({
    required this.baseUrl,
    required this.tokenStorage,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  /// 当前生效的服务器地址（无尾斜杠），与 [ApiClient] 保持一致。
  final String baseUrl;

  final TokenStorage tokenStorage;
  final http.Client _http;

  /// 下载目录策略（按平台）：
  ///
  /// - **Android**：优先请求应用专属外部目录 `getExternalStorageDirectory()`
  ///   的 `pan_app` 子目录（`/storage/emulated/0/Android/data/<包名>/files/pan_app`）。
  ///   该目录无需存储权限即可读写，但仅本应用可见，用户在文件管理器里不容易找到。
  ///   若想让文件出现在系统「下载」文件夹（一期不做，涉及 Android 分区存储与
  ///   MediaStore/`MANAGE_EXTERNAL_STORAGE`，需另行评估权限方案），请参见 README
  ///   「Android 下载目录策略」一节；一期策略是 app 目录落盘 + 系统分享面板转发，
  ///   不申请存储权限。
  /// - **iOS**：`getApplicationDocumentsDirectory()`（应用沙盒文档目录，
  ///   可通过 Files 应用的「我的 iPhone / App 名」看到，也可走分享面板导出）。
  /// - **Windows / macOS / Linux**：`getApplicationDocumentsDirectory()`，
  ///   不可用时回退到 `getApplicationSupportDirectory()`。
  ///
  /// 注意：上面用的是「平台判断 + path_provider」，不是条件导入。path_provider
  /// 本身已在四平台提供实现，一期无需为它再拆一层条件导入；只有当某个平台
  /// 未来需要原生通道时才引入 `dart.library.io` 等条件导入。
  Future<Directory> resolveDownloadDirectory() async {
    Directory base;
    if (Platform.isAndroid) {
      final external = await getExternalStorageDirectory();
      base = external ?? await getApplicationDocumentsDirectory();
    } else {
      base = await getApplicationDocumentsDirectory();
      // 桌面端个别环境/打包方式下 documents 不可用时回退到 applicationSupport。
      if (!(await base.exists())) {
        try {
          base = await getApplicationSupportDirectory();
        } catch (_) {
          // documents 仍返回不存在的路径，下面的 create(recursive) 会把它建出来。
        }
      }
    }
    final dir = Directory('${base.path}/pan_app');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 流式下载 [key] 对应的文件，落盘到 [resolveDownloadDirectory]。
  ///
  /// - [onProgress] 每收到一块数据回调一次（字节累计值）；
  /// - 401（含 token 缺失/过期）抛 [ApiException] 且 `isUnauthorized == true`，
  ///   UI 收到后清 token 并跳回登录页；
  /// - 下载中断会删除残缺文件，避免把半截文件分享出去。
  Future<DownloadedFile> downloadFile({
    required String key,
    required String fileName,
    DownloadProgress? onProgress,
  }) async {
    final token = await tokenStorage.readToken();
    if (token == null || token.isEmpty) {
      throw ApiException('登录已失效，请重新登录。', statusCode: 401);
    }

    final uri = _downloadUri(key);
    final request = http.Request('GET', uri)
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Accept'] = 'application/octet-stream';

    final http.StreamedResponse response;
    try {
      response = await _http.send(request).timeout(const Duration(seconds: 30));
    } on http.ClientException catch (e) {
      throw ApiException('网络请求失败（${e.uri ?? uri}）：${e.message}');
    } catch (e) {
      throw ApiException('无法连接服务器（$baseUrl），请检查服务器地址与网络。\n$e');
    }

    if (response.statusCode == 401) {
      // 401 时响应体是 JSON 错误信息，先读干净再抛，避免连接挂起。
      await response.stream.drain<void>();
      throw ApiException('登录已失效，请重新登录。', statusCode: 401);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.stream.drain<void>();
      throw ApiException(
        '下载失败（HTTP ${response.statusCode}）：${_basename(key)}',
        statusCode: response.statusCode,
      );
    }

    final contentLength = response.contentLength;
    final dir = await resolveDownloadDirectory();
    final target = File('${dir.path}/${_sanitize(fileName)}');

    var received = 0;
    final sink = target.openWrite();
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, contentLength);
      }
      await sink.flush();
      await sink.close();
    } catch (e) {
      await sink.close();
      // 删掉残缺文件，避免把半截文件分享出去。
      try {
        if (await target.exists()) await target.delete();
      } catch (_) {
        // 删除失败不掩盖原始下载错误，UI 会提示用户重新下载。
      }
      if (e is ApiException) rethrow;
      throw ApiException('下载写入失败：$e');
    }

    return DownloadedFile(
      file: target,
      bytesReceived: received,
      totalBytes: contentLength,
    );
  }

  /// 把已下载文件交给系统分享面板（share_plus）。
  ///
  /// 面板里会出现微信、QQ、邮件等目标应用；这是一期「分享到微信」的实现路径——
  /// 走系统分享不需要微信开放 SDK，但也不保证微信一定出现在目标列表中
  /// （取决于系统与微信版本）。若业务需要微信内直达分享，请按 README
  /// 「分享到微信」一节另行接入微信开放 SDK。
  ///
  /// 分享参数说明：
  /// - iOS 需要在 `Info.plist` 的 `UIMenuController` / 定位锚点处理上注意
  ///   iPad 的 popover 定位（share_plus 在 iOS 会自动处理 shareOrigin，
  ///   本脚手架不传 origin，在部分 iPad 布局下可能需要补传，见 README）；
  /// - 原始文件 Uri（`file.path`）由 share_plus 在各平台内部转换，
  ///   调用方无需处理 Android FileProvider（share_plus 已在自身
  ///   AndroidManifest 中处理文件 Uri 转换）。
  Future<void> shareDownloadedFile(
    File file, {
    String? text,
    String? subject,
  }) async {
    // share_plus 10.1.x 实际 API 为静态 Share.shareXFiles（SharePlus.instance /
    // ShareParams 是 11+ 的新 API，本工程锁定 ^10.1.2，故用 10.x 接口）。
    await Share.shareXFiles(
      [XFile(file.path)],
      text: text,
      subject: subject,
    );
  }

  /// 拼下载地址：`GET /api/files/download?key=<key>`，
  /// key 用查询参数整体编码，斜杠与中文都能被服务端正确还原。
  Uri _downloadUri(String key) {
    final base = Uri.parse(baseUrl);
    final path = '${base.path.replaceAll(RegExp(r'/+$'), '')}/api/files/download';
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: path,
    ).replace(queryParameters: {'key': key});
  }

  String _basename(String key) {
    final trimmed = key.replaceAll(RegExp(r'/+$'), '');
    final index = trimmed.lastIndexOf('/');
    return index >= 0 ? trimmed.substring(index + 1) : trimmed;
  }

  /// 文件名清洗：去掉路径分隔符与危险字符，避免服务端名（含 `:`、`*` 等
  /// Windows 非法字符或 `../`）写出下载目录。
  String _sanitize(String fileName) {
    final cleaned = fileName
        .replaceAll(RegExp(r'[/\\]'), '_')
        .replaceAll(RegExp(r'[:*?"<>|]'), '_')
        .trim();
    return cleaned.isEmpty ? 'download' : cleaned;
  }
}
