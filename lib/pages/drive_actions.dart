part of 'file_list_page.dart';

extension _DriveActions on _Drive {
  Future<void> run(Future<void> Function() fn, {bool refresh = true}) async {
    if (busy || !mounted) return;
    change(() => busy = true);
    try {
      await fn();
    } catch (e) {
      if (e is ApiException && e.isUnauthorized) {
        await logout();
        return;
      }
      message('$e');
    } finally {
      change(() {
        busy = false;
        activity = '';
        progress = null;
      });
    }
    if (mounted && refresh) await load();
  }

  Future<String?> input(String title,
      {String initial = '', String? hint, bool path = false}) async {
    var value = initial;
    final form = GlobalKey<FormState>();
    return showDialog<String>(
        context: context,
        builder: (c) {
          void submit() {
            if (form.currentState!.validate()) Navigator.pop(c, value.trim());
          }

          return AlertDialog(
              title: Text(title),
              content: Form(
                  key: form,
                  child: TextFormField(
                      autofocus: true,
                      initialValue: initial,
                      onChanged: (v) => value = v,
                      onFieldSubmitted: (_) => submit(),
                      decoration: InputDecoration(helperText: hint),
                      validator: (v) {
                        final s = v!.trim();
                        if (path && s.isEmpty) return null;
                        if (s.isEmpty ||
                            s.contains('\\') ||
                            (!path && s.contains('/')) ||
                            s.split('/').any(
                                (e) => e.isEmpty || e == '.' || e == '..')) {
                          return '请输入有效的${path ? '路径' : '名称'}';
                        }
                        return null;
                      })),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c), child: const Text('取消')),
                FilledButton(onPressed: submit, child: const Text('确定'))
              ]);
        });
  }

  Future<bool> confirm(String title, String info) async =>
      await showDialog<bool>(
          context: context,
          builder: (c) =>
              AlertDialog(title: Text(title), content: Text(info), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c), child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('确定'))
              ])) ??
      false;
  Future<void> mkdir() async {
    final dir = prefix;
    final name = await input('新建文件夹');
    if (name != null) {
      await run(() async {
        await api.drive('files/mkdir', {'path': '$dir$name'});
      });
    }
  }

  Future<void> rename(FileItem f) async {
    final name = await input('重命名', initial: f.name, hint: '改名后原分享链接将失效');
    if (name != null && name != f.name) {
      await run(() async {
        await api.drive('files/rename',
            {'from': clean(f.key), 'to': '${parentOf(f.key)}$name'});
      });
    }
  }

  Future<void> batch(String action, List<FileItem> items) async {
    final deleting = action == '删除';
    String dest = '';
    if (deleting) {
      if (!await confirm('移入回收站？',
          '${items.length == 1 ? items.first.name : '已选 ${items.length} 项'} 将移入回收站，原分享链接将失效。')) {
        return;
      }
    } else {
      final target =
          await input('$action到文件夹', hint: '填写相对路径，如 资料/工作，留空为根目录', path: true);
      if (target == null) return;
      dest = target.isEmpty ? '' : '$target/';
    }
    await run(() async {
      final failed = <String>[];
      for (final f in items) {
        if (!mounted) return;
        try {
          final key = clean(f.key);
          if (!deleting &&
              (dest + f.name == key ||
                  f.isDirectory && dest.startsWith('$key/'))) {
            throw ApiException('请选择其他目录');
          }
          await api.drive(
              'files/${deleting ? 'delete' : action == '复制' ? 'copy' : 'rename'}',
              deleting ? {'key': key} : {'from': key, 'to': '$dest${f.name}'});
        } catch (e) {
          if (e is ApiException && e.isUnauthorized) rethrow;
          failed.add('${f.name} · $e');
        }
      }
      message(
          '$action完成 ${items.length - failed.length}/${items.length}${failed.isEmpty ? '' : '，失败 ${failed.first}'}');
    });
  }

  Future<void> upload() async {
    final dir = prefix;
    await run(() async {
      final picked = await openFiles();
      if (picked.isEmpty || !mounted) return;
      var choice = 'public';
      final visibility = await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => AlertDialog(
                  title: const Text('文件可见性 · 必选'),
                  content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('共 ${picked.length} 个文件 · 上传至 我的文件 /$dir'),
                    for (final item in const [
                      ('public', '企业公开', '已登录成员可以预览和下载'),
                      ('private', '私有', '仅自己和管理员可见')
                    ])
                      RadioListTile<String>(
                          contentPadding: EdgeInsets.zero,
                          value: item.$1,
                          groupValue: choice,
                          title: Text(item.$2),
                          subtitle: Text(item.$3),
                          onChanged: (value) {
                            if (value != null) update(() => choice = value);
                          }),
                  ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, choice),
                        child: const Text('开始上传'))
                  ],
                )),
      );
      if (visibility == null) return;
      int count = 0;
      for (final file in picked) {
        if (!mounted) return;
        change(() {
          activity = '上传 ${file.name}';
          progress = 0;
        });
        try {
          await api.upload(dir, file, (p) => change(() => progress = p),
              visibility: visibility);
          history.insert(0, '上传成功 · ${file.name}');
          count++;
        } catch (e) {
          if (e is ApiException && e.isUnauthorized) rethrow;
          history.insert(0, '失败 · ${file.name} · $e');
        }
      }
      message(
          '上传完成 $count/${picked.length}${count < picked.length ? '，请在传输中心查看失败原因' : ''}');
    }, refresh: false);
    if (mounted) await load();
  }

  Future<void> download(FileItem f) => run(() async {
        change(() => activity = '下载 ${f.name}');
        try {
          final result = await widget.downloadService.downloadFile(
              key: f.key,
              fileName: f.name,
              onProgress: (n, total) => change(() =>
                  progress = total == null || total == 0 ? null : n / total));
          if (!mounted) return;
          change(() {
            history.insert(0, '下载完成 · ${f.name}\n${result.file.path}');
            activity = '';
          });
          if (await confirm(
                  '通过系统分享？', '文件已保存到 ${result.file.path}\n取消可仅保留本地文件。') &&
              mounted) {
            await widget.downloadService.shareDownloadedFile(result.file,
                text: '分享文件：${f.name}', subject: f.name);
          }
        } catch (e) {
          if (activity.isNotEmpty) history.insert(0, '失败 · ${f.name} · $e');
          rethrow;
        }
      }, refresh: false);
  Future<void> preview(FileItem f, {bool details = false}) async {
    final text = const [
      '.txt',
      '.log',
      '.md',
      '.csv',
      '.json',
      '.dart',
      '.js',
      '.yaml',
      '.xml',
      '.html',
      '.py',
      '.css'
    ].contains(f.extension.toLowerCase());
    final can = !details &&
        (f.isImage || text) &&
        (f.size ?? 0) <= (text ? 2 : 12) * 1024 * 1024;
    final future = can ? api.preview(f.key) : null;
    final save = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title:
                    Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                content: can
                    ? SizedBox(
                        width: 740,
                        height: 460,
                        child: FutureBuilder<Uint8List>(
                            future: future,
                            builder: (_, snap) {
                              if (snap.hasError) {
                                return Center(
                                    child: Text('预览失败，${snap.error}'));
                              }
                              if (!snap.hasData) {
                                return const Center(
                                    child: CircularProgressIndicator());
                              }
                              return text
                                  ? SingleChildScrollView(
                                      child: SelectableText(utf8.decode(
                                          snap.data!,
                                          allowMalformed: true)))
                                  : InteractiveViewer(
                                      maxScale: 8,
                                      child: Image.memory(snap.data!,
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, e, s) =>
                                              const Center(
                                                  child: Text('该图片无法解码'))));
                            }))
                    : SingleChildScrollView(
                        child: SelectableText(
                            '位置  /${f.key}\n大小  ${formatFileSize(f.size)}\n修改  ${date(f.lastModified)}${details ? '' : '\n\n该文件请下载后查看'}')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('关闭')),
                  if (!f.isDirectory)
                    FilledButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('下载'))
                ]));
    if (save == true && mounted) await download(f);
  }

  Future<void> menu(FileItem f, [Offset? position]) async {
    final options = team
        ? {
            '详情': Icons.info_outline,
            if (!f.isDirectory) '下载': Icons.download_outlined
          }
        : {
            '详情': Icons.info_outline,
            if (!f.isDirectory) ...{
              '下载': Icons.download_outlined,
              '创建分享': Icons.link
            },
            '重命名': Icons.edit_outlined,
            '移动': Icons.drive_file_move_outline,
            '复制': Icons.copy,
            '删除': Icons.delete_outline
          };
    final size = MediaQuery.sizeOf(context);
    final choices = position == null
        ? showModalBottomSheet<String>(
            context: context,
            showDragHandle: true,
            builder: (c) => SafeArea(
                    child: ListView(shrinkWrap: true, children: [
                  for (final e in options.entries)
                    ListTile(
                        leading: Icon(e.value),
                        title: Text(e.key),
                        onTap: () => Navigator.pop(c, e.key))
                ])))
        : showMenu<String>(
            context: context,
            position: RelativeRect.fromSize(position & Size.zero, size),
            items: [
                for (final e in options.entries)
                  PopupMenuItem(
                      value: e.key,
                      child: Row(children: [
                        Icon(e.value, size: 18),
                        const SizedBox(width: 12),
                        Text(e.key)
                      ]))
              ]);
    final choice = await choices;
    if (!mounted || choice == null) return;
    switch (choice) {
      case '详情':
        await preview(f, details: true);
      case '下载':
        await download(f);
      case '创建分享':
        await share(f);
      case '重命名':
        await rename(f);
      default:
        await batch(choice, [f]);
    }
  }

  Future<void> copyLink(String id, [String code = '']) async {
    final link = '${api.baseUrl}/static/share.html#$id';
    await Clipboard.setData(
        ClipboardData(text: code.isEmpty ? link : '$link\n提取码 $code'));
    message('分享链接已复制${code.isEmpty ? '' : '（含提取码）'}');
  }

  Future<void> share(FileItem f) async {
    int days = 7;
    String code = '';
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title: const Text('创建分享'),
                content: SingleChildScrollView(
                    child: Form(
                        key: form,
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(f.name),
                          DropdownButtonFormField<int>(
                              value: days,
                              items: [
                                for (final n in [1, 7, 30])
                                  DropdownMenuItem(
                                      value: n, child: Text('$n 天'))
                              ],
                              onChanged: (v) => days = v!),
                          TextFormField(
                              decoration:
                                  const InputDecoration(labelText: '提取码（可选）'),
                              onChanged: (v) => code = v,
                              validator: (v) =>
                                  v!.isEmpty || RegExp(r'^\d{4,8}$').hasMatch(v)
                                      ? null
                                      : '请输入 4–8 位数字')
                        ]))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () {
                        if (form.currentState!.validate()) {
                          Navigator.pop(c, true);
                        }
                      },
                      child: const Text('创建并复制'))
                ]));
    if (ok == true) {
      await run(() async {
        final data = await api
            .drive('shares', {'key': f.key, 'days': days, 'code': code});
        await copyLink(data['id'], code);
      }, refresh: false);
    }
  }

  Widget record(Map<String, dynamic> r) {
    final share = page == 2;
    final id = r['id'] as String;
    final time = date(DateTime.fromMillisecondsSinceEpoch(
        r[share ? 'expires_at' : 'deleted_at'] * 1000));
    return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(r['key'], maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text('$time ${share ? '到期' : '删除'}'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          button(
              share ? '复制链接' : '还原',
              share ? Icons.link : Icons.restore,
              busy
                  ? null
                  : () => run(() async {
                        if (share) {
                          await copyLink(id);
                        } else {
                          await api.drive('trash/restore', {'id': id});
                        }
                      }, refresh: !share)),
          button(
              share ? '撤销' : '永久删除',
              Icons.delete_forever_outlined,
              busy
                  ? null
                  : () async {
                      if (await confirm(
                          share ? '撤销分享？' : '永久删除且无法恢复？', r['key'])) {
                        await run(() async {
                          await api.drive(
                              share ? 'shares/revoke' : 'trash/purge',
                              {'id': id});
                        });
                      }
                    })
        ]));
  }
}
