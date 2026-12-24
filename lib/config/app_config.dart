/// 全局配置：服务器地址、本地持久化 key。
///
/// 服务器地址优先级（从高到低）：
/// 1. 登录页手动填写并保存到 SharedPreferences 的地址（`server_base_url`）；
/// 2. 构建参数 `--dart-define=PAN_API_BASE_URL=...` 指定的地址；
/// 3. [defaultBaseUrl] 占位常量（见下）。
class AppConfig {
  AppConfig._();

  /// 默认服务器地址占位常量。
  ///
  /// - Android 模拟器：`http://10.0.2.2:<port>`，模拟器内 `10.0.2.2` 指向宿主机
  ///   的 localhost，所以填这里不需要改成 127.0.0.1；
  /// - iOS 模拟器 / Windows / macOS 桌面：`http://127.0.0.1:<port>`；
  /// - 真机（Android / iOS）：宿主机局域网 IP，例如 `http://192.168.1.10:<port>`；
  /// - 正式环境：请使用 `https://` 域名（明文 HTTP 在真机上会受系统明文流量
  ///   策略限制，Android 见 `android:usesCleartextTraffic`、iOS 见 ATS 例外域名）。
  ///
  /// `<port>` 请替换为服务端实际监听端口。用户在登录页改地址并点「登录」
  /// 后会覆盖该默认值并持久化，组员联调时无需改代码。
  static const String defaultBaseUrl = String.fromEnvironment(
    'PAN_API_BASE_URL',
    defaultValue: 'https://pan.yexiaochong.cn',
  );

  /// 应用显示名。
  static const String appName = 'CocoCloud';

  // --- SharedPreferences key（TokenStorage 使用）---

  /// 登录 token（Bearer）。
  static const String tokenPrefsKey = 'auth_token';

  /// 用户在登录页填写的服务器地址（覆盖 [defaultBaseUrl]）。
  static const String baseUrlPrefsKey = 'server_base_url';

  /// 上次登录用户名（仅回填登录页输入框，不存储密码）。
  static const String usernamePrefsKey = 'username';
}
