import 'package:flutter/material.dart';

import 'config/app_config.dart';
import 'pages/file_list_page.dart';
import 'pages/login_page.dart';
import 'services/api_client.dart';
import 'services/download_service.dart';
import 'services/token_storage.dart';

void main() {
  runApp(const PanApp());
}

/// PanApp 根组件。
///
/// 一期状态管理：无第三方框架，用根组件持有的 [PanAppSession] +
/// `StatefulWidget` 的 `setState` 管理「未登录 / 已登录」切换。
/// 依赖注入方式：根组件负责创建 [TokenStorage]、[ApiClient]、[DownloadService]
/// 三件套，并通过构造函数参数传给登录页与文件列表页。
class PanApp extends StatefulWidget {
  const PanApp({super.key});

  @override
  State<PanApp> createState() => _PanAppState();
}

class _PanAppState extends State<PanApp> {
  final TokenStorage _tokenStorage = const TokenStorage();

  String? _baseUrl;
  String? _token;
  bool _bootstrapped = false;

  /// 冷启动恢复：读服务器地址（优先用户在登录页保存的地址）与 token。
  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final baseUrl = await _tokenStorage.resolveBaseUrl();
    final token = await _tokenStorage.readToken();
    if (!mounted) return;
    setState(() {
      _baseUrl = baseUrl;
      _token = token;
      _bootstrapped = true;
    });
  }

  /// 登录成功：保存 token 与服务器地址，切换到文件列表页。
  Future<void> _handleLoggedIn({
    required String token,
    required String baseUrl,
  }) async {
    await _tokenStorage.saveToken(token);
    await _tokenStorage.saveBaseUrl(baseUrl);
    if (!mounted) return;
    setState(() {
      _baseUrl = baseUrl;
      _token = token;
    });
  }

  /// 登出 / 401 跳回登录：只清 token，保留服务器地址，方便用户重新登录。
  Future<void> _handleLoggedOut() async {
    await _tokenStorage.clearToken();
    if (!mounted) return;
    setState(() => _token = null);
  }

  @override
  Widget build(BuildContext context) {
    if (!_bootstrapped) {
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    final baseUrl = _baseUrl ?? AppConfig.defaultBaseUrl;
    final token = _token;

    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff1677ff))
              .copyWith(
                  primary: const Color(0xff1167df),
                  surface: Colors.white,
                  surfaceContainerLow: const Color(0xfff3f6fb))),
      darkTheme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
                  seedColor: const Color(0xff4c9aff),
                  brightness: Brightness.dark)
              .copyWith(
                  primary: const Color(0xff86baff),
                  surface: const Color(0xff171a21),
                  surfaceContainerLow: const Color(0xff20252e))),
      home: token == null || token.isEmpty
          ? LoginPage(
              tokenStorage: _tokenStorage,
              initialBaseUrl: baseUrl,
              onLoggedIn: _handleLoggedIn,
            )
          : Builder(
              builder: (context) {
                final apiClient = ApiClient(
                  baseUrl: baseUrl,
                  tokenStorage: _tokenStorage,
                );
                final downloadService = DownloadService(
                  baseUrl: baseUrl,
                  tokenStorage: _tokenStorage,
                );
                return FileListPage(
                  apiClient: apiClient,
                  downloadService: downloadService,
                  tokenStorage: _tokenStorage,
                  onLoggedOut: _handleLoggedOut,
                );
              },
            ),
    );
  }
}
