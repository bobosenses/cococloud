# CocoCloud

Flutter 网盘客户端，支持登录、目录浏览、文件下载和系统分享。登录页可设置兼容的服务地址。此仓库只包含客户端。

## 手动构建

在 GitHub Actions 中选择 **CocoCloud native builds → Run workflow**。可选 Windows、macOS、iOS 或全部三端。工作流仅手动触发，产物保留一天，不自动发布。iOS 产物是未签名的 Runner.app 压缩包，无法直接安装。macOS 产物未公证。

Android 发行包在本地构建。请自行配置签名，不要提交签名文件、密码或本机 SDK 路径。

## 本地打包

在 `flutter_app` 下运行，使用 Python 3.9+、Flutter 3.24.5。脚本优先使用国内镜像，依次解析依赖、静态检查、测试和构建，不会发布文件。已有 Pub 缓存时可追加 `--offline`，Gradle 和 CocoaPods 仍可能联网。

| 命令 | 构建环境与结果 |
| --- | --- |
| `python3 tool/build_release.py android` | 配置 Android SDK 和 `android/key.properties` 后生成 `build/app/outputs/flutter-apk/app-release.apk` |
| `python3 tool/build_release.py ios` | macOS、Xcode、CocoaPods，生成未签名的验证用 `.app` |
| `python3 tool/build_release.py ipa` | 先在 Xcode 配好正式 Bundle ID、团队、证书与描述文件，再导出 IPA |
| `python3 tool/build_release.py macos` | macOS、Xcode、CocoaPods，生成 `build/PanApp-macos.zip`。对外分发还需签名和公证 |
| `py -3 tool/build_release.py windows` | Windows x64、Visual Studio 2022 桌面 C++ 工作负载，生成含 DLL 和资源的 `build/PanApp-windows-x64.zip` |

Android 已在 Linux 构建并验签。Apple 和 Windows 工程仅做了静态核对，尚未在原生环境验证。保留现有 `com.example` 应用标识，正式发布前需确认标识及升级兼容性。

