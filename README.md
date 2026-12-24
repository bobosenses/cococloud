# CocoCloud

CocoCloud 是适用于 Windows、macOS、Android 和 iOS 的 Flutter 网盘客户端。登录页可以修改服务地址。本仓库只包含客户端。

## 1.1.1 界面预览

单文件上限为 2 GiB。超过 16 MiB 的文件通过分片接口上传，需使用支持 `/api/files/upload/start`、`part`、`finish`、`cancel` 的新版服务端。中断后请重新选择文件。

![CocoCloud 桌面文件管理界面，使用示例数据](docs/desktop-preview.png)

- 宽窗口显示侧栏，小屏从菜单打开导航。列表与网格视图、排序偏好自动保存，深色模式跟随系统。
- 在当前目录搜索文件，使用 Ctrl / ⌘ + F 聚焦搜索框，Ctrl / ⌘ + A 全选。右键或点击更多按钮查看文件操作，长按进入多选。
- 支持多文件上传、下载和系统分享。传输中心保留本次登录记录。复制、移动时可填写相对路径，留空表示根目录。
- 图片支持缩放（最大 12 MiB），UTF-8 文本支持预览（最大 2 MiB）。其他文件可下载后打开。
- 分享链接可设置有效期和提取码。删除的文件可从回收站还原，永久删除前会再次确认。

以上功能需要服务端支持对应的网盘接口。正式版下载与预览构建分开提供。

## 手动构建

前往 [GitHub Releases](https://github.com/bobosenses/cococloud/releases/latest) 下载客户端和 SHA256SUMS.txt。Windows 请完整解压后运行 pan_app.exe。iOS 为未签名的 Runner.app 验证包，无法直接安装。macOS 未公证。

在 GitHub Actions 中选择 **CocoCloud native builds → Run workflow**。选择单个平台只生成保留一天的临时产物。在 main 选择 all 会在三端成功后公开发布，使用 pubspec.yaml 中的版本号（例如 v1.0.0），发布新版本前请递增版本号。已发布版本不会覆盖。

1.1.3（构建号 5）在手机首页和侧栏增加「企业共享」。可按上传者的目录浏览公开文件、跨目录搜索、预览和下载。文件管理仍在「我的文件」中进行。

1.1.2（构建号 4）支持上传时选择企业公开或私有，普通上传和分片上传都会发送所选权限。图片缩略图和整目录上传目前在网页版提供。

Android 发行包在本地构建。发布前同步更新工作流中对应的版本、APK 地址及 SHA-256。请自行配置签名，不要提交签名文件、密码或本机 SDK 路径。

## 本地打包

在 `flutter_app` 下运行，使用 Python 3.9+、Flutter 3.24.5。脚本优先使用国内镜像，依次解析依赖、静态检查、测试和构建，不会发布文件。已有 Pub 缓存时可追加 `--offline`，Gradle 和 CocoaPods 仍可能联网。

| 命令 | 构建环境与结果 |
| --- | --- |
| `python3 tool/build_release.py android` | 配置 Android SDK 和 `android/key.properties` 后生成 `build/app/outputs/flutter-apk/app-release.apk` |
| `python3 tool/build_release.py ios` | macOS、Xcode、CocoaPods，生成未签名的验证用 `.app` |
| `python3 tool/build_release.py ipa` | 先在 Xcode 配好正式 Bundle ID、团队、证书与描述文件，再导出 IPA |
| `python3 tool/build_release.py macos` | macOS、Xcode、CocoaPods，生成 `build/PanApp-macos.zip`。对外分发还需签名和公证 |
| `py -3 tool/build_release.py windows` | Windows x64、Visual Studio 2022 桌面 C++ 工作负载，生成含 DLL 和资源的 `build/PanApp-windows-x64.zip` |

Android 已在 Linux 构建并验签。Windows、macOS 和 iOS 已通过原生构建，尚未完成实机运行验证。保留现有 `com.example` 应用标识，正式发布前需确认标识及升级兼容性。

