import 'package:flutter/material.dart';

import '../models/file_item.dart';
import '../services/api_client.dart';
import '../services/download_service.dart';
import '../services/token_storage.dart';

/// 文件列表页（根目录浏览 + 文件夹下钻 + 点击下载 + 系统分享）。
///
/// - 初始按当前有效 [prefix] 拉取 `GET /api/files?prefix=<prefix>`；
/// - 文件夹点击 → 下钻一层（key 以 `/` 结尾，直接用作下一层 prefix）；
/// - 文件点击 → 流式下载到本地并显示进度，完成后弹窗确认是否调用系统
///   分享面板（share_plus）转发到微信等目标应用；
/// - 任一接口返回 401 → 清 token 并回调根组件跳回登录页；
/// - 一期状态管理为原生 [StatefulWidget] + [setState]，无重型框架。
class FileListPage extends StatefulWidget {
  const FileListPage({
    super.key,
    required this.apiClient,
    required this.downloadService,
    required this.tokenStorage,
    required this.onLoggedOut,
  });

  final ApiClient apiClient;
  final DownloadService downloadService;
  final TokenStorage tokenStorage;

  /// 登出 / 401 时回调根组件：清 token 并切回登录页。
  final Future<void> Function() onLoggedOut;

  @override
  State<FileListPage> createState() => _FileListPageState();
}

class _FileListPageState extends State<FileListPage> {
  /// 当前浏览目录（服务端 prefix，根目录为空串；文件夹 key 本身即下一层 prefix）。
  String _prefix = '';

  List<FileItem> _items = const [];
  bool _loading = true;
  String? _error;

  /// 正在下载的文件 key（同一时刻只允许一个下载任务）。
  String? _downloadingKey;

  /// 当前下载进度 0~1，未知总量时为 null（显示不定进度条）。
  double? _downloadProgress;
  int _downloadReceived = 0;
  int? _downloadTotal;

  @override
  void initState() {
    super.initState();
    _load();
  }

  // ---------------------------------------------------------------- 加载

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.apiClient.listFiles(prefix: _prefix);
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.isUnauthorized) {
        await _forceLogout();
        return;
      }
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载失败：$e';
      });
    }
  }

  /// 401 统一出口：清 token 并回到登录页（保留服务器地址方便重登）。
  Future<void> _forceLogout() async {
    await widget.tokenStorage.clearToken();
    if (!mounted) return;
    await widget.onLoggedOut();
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ---------------------------------------------------------------- 导航

  Future<void> _openFolder(FileItem folder) async {
    final previous = _prefix;
    setState(() => _prefix = folder.key);
    try {
      final items = await widget.apiClient.listFiles(prefix: folder.key);
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.isUnauthorized) {
        await _forceLogout();
        return;
      }
      setState(() {
        _prefix = previous;
        _error = e.message;
      });
      _showError(e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _prefix = previous);
      _showError('加载失败：$e');
    }
  }

  Future<bool> _goBack() async {
    if (_prefix.isEmpty) return true;
    final trimmed = _prefix.replaceAll(RegExp(r'/+$'), '');
    final index = trimmed.lastIndexOf('/');
    final parent = index >= 0 ? trimmed.substring(0, index + 1) : '';
    await _loadPrefix(parent, fallback: _prefix);
    return false;
  }

  Future<void> _loadPrefix(String prefix, {required String fallback}) async {
    setState(() {
      _prefix = prefix;
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.apiClient.listFiles(prefix: prefix);
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.isUnauthorized) {
        await _forceLogout();
        return;
      }
      setState(() {
        _prefix = fallback;
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _prefix = fallback;
        _loading = false;
        _error = '加载失败：$e';
      });
    }
  }

  // ---------------------------------------------------------------- 下载

  Future<void> _download(FileItem item) async {
    if (_downloadingKey != null) {
      _showError('已有下载任务在进行中，请等待完成。');
      return;
    }
    setState(() {
      _downloadingKey = item.key;
      _downloadProgress = null;
      _downloadReceived = 0;
      _downloadTotal = null;
    });

    DownloadedFile downloaded;
    try {
      downloaded = await widget.downloadService.downloadFile(
        key: item.key,
        fileName: item.name,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _downloadReceived = received;
            _downloadTotal = total;
            _downloadProgress =
                (total == null || total <= 0) ? null : received / total;
          });
        },
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _downloadingKey = null);
      if (e.isUnauthorized) {
        await _forceLogout();
        return;
      }
      _showError(e.message);
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() => _downloadingKey = null);
      _showError('下载失败：$e');
      return;
    }

    if (!mounted) return;
    setState(() => _downloadingKey = null);
    await _confirmShare(downloaded, item);
  }

  /// 下载完成后询问是否拉起系统分享面板。
  Future<void> _confirmShare(DownloadedFile downloaded, FileItem item) async {
    final path = downloaded.file.path;
    final share = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('下载完成'),
        content: Text(
          '已保存到：$path\n'
          '大小：${downloaded.bytesReceived} 字节。\n\n'
          '是否通过系统分享面板转发？（可选微信、QQ、邮件等）',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('仅保存'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('分享'),
          ),
        ],
      ),
    );
    if (share != true || !mounted) return;

    try {
      await widget.downloadService.shareDownloadedFile(
        downloaded.file,
        text: '分享文件：${item.name}',
        subject: item.name,
      );
    } catch (e) {
      if (!mounted) return;
      _showError('分享失败：$e');
    }
  }

  // ---------------------------------------------------------------- UI

  IconData _iconFor(FileItem item) {
    if (item.isDirectory) return Icons.folder;
    if (item.isImage) return Icons.image_outlined;
    if (item.isVideo) return Icons.play_circle_outline;
    if (item.isAudio) return Icons.music_note_outlined;
    if (item.isArchive) return Icons.archive_outlined;
    return Icons.description_outlined;
  }

  Color _colorFor(BuildContext context, FileItem item) {
    final scheme = Theme.of(context).colorScheme;
    if (item.isDirectory) return scheme.primary;
    if (item.isImage) return Colors.green;
    if (item.isVideo) return Colors.red;
    if (item.isAudio) return Colors.purple;
    if (item.isArchive) return Colors.orange;
    return scheme.onSurfaceVariant;
  }

  String _subtitleFor(FileItem item) {
    if (item.isDirectory) return '文件夹';
    final parts = <String>[formatFileSize(item.size)];
    if (item.mimeType != null && item.mimeType!.isNotEmpty) {
      parts.add(item.mimeType!);
    }
    final modified = item.lastModified;
    if (modified != null) {
      final local = modified.toLocal();
      String two(int value) => value.toString().padLeft(2, '0');
      parts.add(
        '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}',
      );
    }
    return parts.join(' · ');
  }

  Widget _buildProgressBanner(FileItem? item) {
    final total = _downloadTotal;
    final label = item == null
        ? '下载中… 已接收 $_downloadReceived 字节'
        : '正在下载 ${item.name}… 已接收 $_downloadReceived'
              '${total != null ? ' / $total 字节' : ' 字节'}';
    return Material(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(label)),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _downloadProgress),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final downloadingItem = _downloadingKey == null
        ? null
        : _items.where((e) => e.key == _downloadingKey).firstOrNull;

    return PopScope(
      canPop: _prefix.isEmpty,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _goBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_prefix.isEmpty ? '文件列表' : _prefix),
          leading: _prefix.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: _goBack,
                ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '刷新',
              onPressed: _loading ? null : _load,
            ),
            IconButton(
              icon: const Icon(Icons.logout),
              tooltip: '退出登录',
              onPressed: _forceLogout,
            ),
          ],
        ),
        body: Column(
          children: [
            if (_downloadingKey != null) _buildProgressBanner(downloadingItem),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.folder_open_outlined, size: 64),
            const SizedBox(height: 12),
            Text(_prefix.isEmpty ? '暂无文件' : '该文件夹为空'),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: const Text('刷新'),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        itemCount: _items.length,
        itemBuilder: (context, index) {
          final item = _items[index];
          final isDownloading = item.key == _downloadingKey;
          return ListTile(
            leading: Icon(
              _iconFor(item),
              color: _colorFor(context, item),
              size: 32,
            ),
            title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(_subtitleFor(item)),
            trailing: item.isDirectory
                ? const Icon(Icons.chevron_right)
                : IconButton(
                    icon: isDownloading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_outlined),
                    tooltip: isDownloading ? '下载中' : '下载',
                    onPressed: isDownloading ? null : () => _download(item),
                  ),
            onTap: () {
              if (item.isDirectory) {
                _openFolder(item);
              } else {
                _download(item);
              }
            },
          );
        },
      ),
    );
  }
}
