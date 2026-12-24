import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../services/api_client.dart';
import '../services/token_storage.dart';

/// 登录页。
///
/// 字段：服务器地址（可改，默认 [AppConfig.defaultBaseUrl]，保存后下次自动回填）、
/// 用户名、密码。提交后调用 `POST /api/auth/login`，拿到 token 后回调根组件
/// 切换到文件列表页。错误用 SnackBar 提示（含 401「用户名或密码错误」）。
class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    required this.tokenStorage,
    required this.initialBaseUrl,
    required this.onLoggedIn,
  });

  final TokenStorage tokenStorage;

  /// 启动时解析出的生效地址（用户保存值或占位默认），作为输入框初值。
  final String initialBaseUrl;

  /// 登录成功回调：把 token 与用户填写的地址回传给根组件保存并切页。
  final Future<void> Function({required String token, required String baseUrl})
      onLoggedIn;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _baseUrlController;
  late final TextEditingController _usernameController;
  final TextEditingController _passwordController = TextEditingController();

  bool _submitting = false;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _baseUrlController = TextEditingController(text: widget.initialBaseUrl);
    _usernameController = TextEditingController();
    _restoreUsername();
  }

  Future<void> _restoreUsername() async {
    final saved = await widget.tokenStorage.readUsername();
    if (saved == null || saved.isEmpty || !mounted) return;
    if (_usernameController.text.isEmpty) {
      setState(() => _usernameController.text = saved);
    }
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  String get _trimmedBaseUrl => _baseUrlController.text.trim();

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    final baseUrl = _trimmedBaseUrl.replaceAll(RegExp(r'/+$'), '');
    if (baseUrl.isEmpty) {
      _showError('请填写服务器地址，例如 http://192.168.1.10:8091。');
      return;
    }

    setState(() => _submitting = true);
    try {
      final client = ApiClient(baseUrl: baseUrl, tokenStorage: widget.tokenStorage);
      final token = await client.login(username: username, password: password);
      // 先把地址与用户名记下来（根组件在 onLoggedIn 里还会保存一遍地址），
      // 这样即使立刻杀掉进程，下次也能回填登录页。
      await widget.tokenStorage.saveBaseUrl(baseUrl);
      await widget.tokenStorage.saveUsername(username);
      await widget.onLoggedIn(token: token, baseUrl: baseUrl);
    } on ApiException catch (e) {
      if (!mounted) return;
      _showError(e.message);
    } catch (e) {
      if (!mounted) return;
      _showError('登录失败：$e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('登录')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '登录 CocoCloud',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '填写服务器地址与账号后登录。地址保存后下次将自动回填。',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  TextFormField(
                    controller: _baseUrlController,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: '服务器地址',
                      hintText: 'http://192.168.1.10:8091',
                      prefixIcon: Icon(Icons.dns_outlined),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final text = (value ?? '').trim();
                      if (text.isEmpty) return '请填写服务器地址';
                      final uri = Uri.tryParse(text);
                      if (uri == null ||
                          uri.scheme.isEmpty ||
                          uri.host.isEmpty) {
                        return '地址格式不正确，应形如 http://192.168.1.10:8091';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _usernameController,
                    keyboardType: TextInputType.text,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: '用户名',
                      prefixIcon: Icon(Icons.person_outline),
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) =>
                        (value ?? '').trim().isEmpty ? '请输入用户名' : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _passwordController,
                    obscureText: _obscurePassword,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: '密码',
                      prefixIcon: const Icon(Icons.lock_outline),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                        onPressed: () =>
                            setState(() => _obscurePassword = !_obscurePassword),
                      ),
                    ),
                    validator: (value) =>
                        (value ?? '').isEmpty ? '请输入密码' : null,
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _submitting ? null : _submit,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: _submitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('登录'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '默认地址：${AppConfig.defaultBaseUrl}\n'
                    'Android 模拟器用 10.0.2.2，真机填局域网 IP，'
                    '桌面与 iOS 模拟器可用 127.0.0.1。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
