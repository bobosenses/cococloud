import 'dart:convert';
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';

import 'package:http/http.dart' as http;

import '../models/file_item.dart';
import 'token_storage.dart';

class _FilePart extends http.BaseRequest {
  _FilePart(Uri uri, this.bytes, int length) : super('POST', uri) {
    contentLength = length;
  }
  final Stream<List<int>> bytes;
  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(bytes);
  }
}

/// 登录失败时抛出的异常，携带服务端返回的提示文案。
class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}

/// pan-app 服务端 API 客户端（一期接口约定，见 README）：
///
/// - `POST /api/auth/login`      {username, password} -> {token, user}
/// - `GET  /api/files?prefix=`   -> {prefix, entries, files, objects}
/// - `GET  /api/files/download?key=`（流式下载见 [DownloadService]，不在此转发）
///
/// 鉴权：请求头 `Authorization: Bearer <token>`。
/// 服务端返回体固定为 `{error, message}`（错误）/`{token, user}`（登录），
/// 本类据此透传 `message` 给 UI；响应结构异常时给出明确中文提示。
class ApiClient {
  ApiClient({
    required this.baseUrl,
    required this.tokenStorage,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  /// 当前生效的服务器地址（无尾斜杠），由 [TokenStorage.resolveBaseUrl] 得出。
  final String baseUrl;

  final TokenStorage tokenStorage;
  final http.Client _http;

  // ---------------------------------------------------------------- 登录

  /// 登录并返回 token。请求体为 `application/json`
  /// `{"username": "...", "password": "..."}`。
  Future<String> login({
    required String username,
    required String password,
  }) async {
    final uri = _uri('/api/auth/login');
    final http.Response response;
    try {
      response = await _http
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'username': username,
              'password': password,
            }),
          )
          .timeout(const Duration(seconds: 20));
    } on http.ClientException catch (e) {
      throw _networkError(e);
    } catch (e) {
      throw ApiException('无法连接服务器（$baseUrl），请检查服务器地址与网络。\n$e');
    }

    final decoded = _decodeJson(response.body, response.statusCode);
    if (response.statusCode == 401) {
      throw ApiException(
        _serverMessage(decoded, fallback: '用户名或密码错误。'),
        statusCode: 401,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _serverMessage(
          decoded,
          fallback: '登录失败（HTTP ${response.statusCode}）。',
        ),
        statusCode: response.statusCode,
      );
    }

    final token = _firstString(decoded, const ['token', 'access_token']);
    if (token == null || token.isEmpty) {
      throw ApiException('登录响应缺少 token，请确认服务端版本。');
    }
    return token;
  }

  // ---------------------------------------------------------------- 列表

  /// 列出 [prefix] 目录下的文件夹与文件（服务端 `entries`，文件夹在前、文件在后）。
  Future<List<FileItem>> listFiles(
      {String prefix = '', bool team = false}) async {
    final token = await tokenStorage.readToken();
    if (token == null || token.isEmpty) {
      throw ApiException('登录已失效，请重新登录。', statusCode: 401);
    }

    final query = <String, String>{'scope': team ? 'team' : 'mine'};
    if (prefix.isNotEmpty) query['prefix'] = prefix;
    final uri = _uri('/api/files', query);

    final http.Response response;
    try {
      response = await _http
          .get(uri, headers: _authHeaders(token))
          .timeout(const Duration(seconds: 30));
    } on http.ClientException catch (e) {
      throw _networkError(e);
    } catch (e) {
      throw ApiException('无法连接服务器（$baseUrl），请检查服务器地址与网络。\n$e');
    }

    if (response.statusCode == 401) {
      throw ApiException('登录已失效，请重新登录。', statusCode: 401);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _serverMessage(
          _tryDecode(response.body),
          fallback: '文件列表加载失败（HTTP ${response.statusCode}）。',
        ),
        statusCode: response.statusCode,
      );
    }

    final decoded = _decodeJson(response.body, response.statusCode);
    // 服务端形态是 {entries: [...]}；兼容裸数组与其他包裹键名见 FileItem.listFromJson。
    return FileItem.listFromJson(decoded is Map && decoded['entries'] is List
        ? decoded['entries']
        : decoded);
  }

  // ---------------------------------------------------------------- 工具

  /// 拼出带查询参数的完整 URI。查询参数用 `Uri.replace` 编码，
  /// key 中的 `/`、中文、空格都能正确转义。
  Future<Uint8List> _send(http.BaseRequest request,
      {int limit = 12 * 1024 * 1024}) async {
    final token = await tokenStorage.readToken();
    if (token == null || token.isEmpty) {
      throw ApiException('请重新登录', statusCode: 401);
    }
    request.headers['Authorization'] = 'Bearer $token';
    request.followRedirects = false;
    final response =
        await _http.send(request).timeout(const Duration(minutes: 15));
    final bytes = await response.stream
        .fold<BytesBuilder>(BytesBuilder(copy: false), (buffer, chunk) {
      if (buffer.length + chunk.length > limit) {
        throw ApiException('文件过大，请下载后查看');
      }
      return buffer..add(chunk);
    }).timeout(const Duration(seconds: 60));
    final result = bytes.takeBytes();
    final code = response.statusCode;
    if (code < 200 || code >= 300) {
      throw ApiException(
          _serverMessage(_tryDecode(utf8.decode(result, allowMalformed: true)),
              fallback: '请求失败 ($code)'),
          statusCode: code);
    }
    return result;
  }

  Future<Map<String, dynamic>> drive(String route,
      [Map<String, dynamic>? data]) async {
    final request =
        http.Request(data == null ? 'GET' : 'POST', _uri('/api/$route'));
    if (data != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.bodyBytes = utf8.encode(jsonEncode(data));
    }
    return jsonDecode(utf8.decode(await _send(request)))
        as Map<String, dynamic>;
  }

  Future<Uint8List> preview(String key) =>
      _send(http.Request('GET', _uri('/api/files/download', {'key': key})));
  Future<void> upload(String prefix, XFile file, void Function(double) progress,
      {required String visibility}) async {
    final size = await file.length();
    if (size > 2147483648) throw ApiException('单文件不能超过 2 GiB', statusCode: 413);
    if (size > 16 * 1024 * 1024) {
      final session = await drive('files/upload/start', {
        'prefix': prefix,
        'name': file.name,
        'size': size,
        'visibility': visibility
      });
      final id = session['id'] as String;
      final partSize = session['partSize'] as int;
      if (partSize <= 0 || partSize > 16 * 1024 * 1024) {
        throw ApiException('分片参数无效');
      }
      http.Request command(String action) =>
          http.Request('POST', _uri('/api/files/upload/$action'))
            ..headers['X-Upload-Id'] = id;
      try {
        for (int start = 0; start < size; start += partSize) {
          final end = (start + partSize).clamp(0, size);
          var sent = start;
          final part = _FilePart(
              _uri('/api/files/upload/part'),
              file.openRead(start, end).map((bytes) {
                sent += bytes.length;
                progress(sent / size * .99);
                return bytes;
              }),
              end - start);
          part.headers.addAll({
            'X-Upload-Id': id,
            'X-Upload-Offset': '$start',
            'Content-Type': 'application/octet-stream'
          });
          final ack = jsonDecode(utf8.decode(await _send(part)));
          if (ack['offset'] != end) throw ApiException('分片长度校验失败');
        }
        final done = jsonDecode(utf8.decode(await _send(command('finish'))));
        if (done['size'] != size) throw ApiException('文件长度不一致');
        progress(1);
      } catch (_) {
        try {
          await _send(command('cancel')).timeout(const Duration(seconds: 5));
        } catch (_) {}
        rethrow;
      }
      return;
    }
    var sent = 0;
    final request = http.MultipartRequest('POST', _uri('/api/files/upload'));
    request.fields['visibility'] = visibility;
    request.fields.addAll(
        {'prefix': prefix.replaceFirst(RegExp(r'/+$'), ''), 'name': file.name});
    request.files.add(http.MultipartFile(
        'file',
        file.openRead().map((part) {
          sent += part.length;
          if (size > 0) progress(sent / size);
          return part;
        }),
        size,
        filename: 'upload.bin'));
    await _send(request);
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = Uri.parse(baseUrl);
    final merged = Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '${base.path.replaceAll(RegExp(r'/+$'), '')}$path',
    );
    return query == null || query.isEmpty
        ? merged
        : merged.replace(queryParameters: query);
  }

  Map<String, String> _authHeaders(String token) => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
      };

  ApiException _networkError(http.ClientException e) =>
      ApiException('网络请求失败（${e.uri ?? baseUrl}）：${e.message}');

  dynamic _tryDecode(String body) {
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  /// 严格解析：非法 JSON 直接报错并附带 HTTP 状态码，便于定位版本不匹配。
  dynamic _decodeJson(String body, int statusCode) {
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      throw ApiException(
        '服务器返回了非 JSON 内容（HTTP $statusCode），请确认地址指向 pan-app 服务端。',
        statusCode: statusCode,
      );
    }
  }

  String _serverMessage(dynamic decoded, {required String fallback}) {
    final message = _firstString(decoded, const ['message', 'error', 'detail']);
    return (message == null || message.isEmpty) ? fallback : message;
  }

  String? _firstString(dynamic decoded, List<String> candidates) {
    if (decoded is! Map) return null;
    for (final key in candidates) {
      final value = decoded[key];
      if (value != null && value.toString().isNotEmpty) {
        return value.toString();
      }
    }
    return null;
  }
}
