import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';

/// 登录态与服务器地址的本地持久化（SharedPreferences 薄封装）。
///
/// - token：登录成功后保存，冷启动自动恢复登录态；401 时由上层调用 [clear]；
/// - 服务器地址：用户在登录页填写后保存，覆盖 [AppConfig.defaultBaseUrl]；
/// - 用户名：仅用于回填登录页，不存密码。
class TokenStorage {
  const TokenStorage();

  Future<String?> readToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(AppConfig.tokenPrefsKey);
  }

  Future<void> saveToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConfig.tokenPrefsKey, token);
  }

  /// 清除登录态（登出、token 失效跳回登录页时调用）。不清除服务器地址。
  Future<void> clearToken() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(AppConfig.tokenPrefsKey);
  }

  Future<String?> readSavedBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(AppConfig.baseUrlPrefsKey);
  }

  Future<void> saveBaseUrl(String baseUrl) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConfig.baseUrlPrefsKey, baseUrl);
  }

  /// 解析最终生效的服务器地址：用户保存值优先，其次构建常量默认值。
  /// 用户值为空（或纯空白）时回退到默认值。
  Future<String> resolveBaseUrl() async {
    final saved = (await readSavedBaseUrl())?.trim();
    if (saved == null || saved.isEmpty) return AppConfig.defaultBaseUrl;
    return saved;
  }

  Future<String?> readUsername() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(AppConfig.usernamePrefsKey);
  }

  Future<void> saveUsername(String username) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConfig.usernamePrefsKey, username);
  }
}
