import 'dart:convert';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/file_item.dart';
import '../services/api_client.dart';
import '../services/download_service.dart';
import '../services/token_storage.dart';
part 'drive_actions.dart';

class FileListPage extends StatefulWidget {
  const FileListPage(
      {super.key,
      required this.apiClient,
      required this.downloadService,
      required this.tokenStorage,
      required this.onLoggedOut});
  final ApiClient apiClient;
  final DownloadService downloadService;
  final TokenStorage tokenStorage;
  final Future<void> Function() onLoggedOut;
  @override
  State<FileListPage> createState() => _Drive();
}

const sections = ['我的文件', '传输中心', '我的分享', '回收站', '企业共享'];
const teamPage = 4;
const symbols = [
  Icons.folder_rounded,
  Icons.swap_vert_rounded,
  Icons.link_rounded,
  Icons.delete_outline_rounded,
  Icons.groups_outlined
];
const blue = Color(0xff1677ff);
String date(DateTime? t) =>
    t == null ? '—' : t.toLocal().toString().substring(0, 16);
String clean(String s) => s.replaceFirst(RegExp(r'/+$'), '');
String parentOf(String s) {
  final p = clean(s);
  return p.substring(0, p.lastIndexOf('/') + 1);
}

class _Drive extends State<FileListPage> {
  final scaffold = GlobalKey<ScaffoldState>();
  final search = TextEditingController();
  final focus = FocusNode();
  final selected = <String>{};
  final history = <String>[];
  List<FileItem> files = [];
  List<dynamic> records = [];
  Map<String, dynamic>? quota;
  bool get team => page == teamPage;
  int page = 0, generation = 0, sort = 0;
  String prefix = '', error = '', activity = '';
  bool loading = false, grid = false, reverse = false, busy = false;
  double? progress;
  ApiClient get api => widget.apiClient;
  ColorScheme get colors => Theme.of(context).colorScheme;
  bool get wide => MediaQuery.sizeOf(context).width >= 820;
  void change(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  void initState() {
    super.initState();
    load();
    preferences();
  }

  Future<void> preferences() async {
    final p = await SharedPreferences.getInstance();
    change(() {
      grid = p.getBool('drive.grid') ?? false;
      sort = p.getInt('drive.sort') ?? 0;
      reverse = p.getBool('drive.reverse') ?? false;
    });
  }

  Future<void> savePrefs() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('drive.grid', grid);
    await p.setInt('drive.sort', sort);
    await p.setBool('drive.reverse', reverse);
  }

  @override
  void dispose() {
    generation++;
    focus.dispose();
    search.dispose();
    super.dispose();
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> logout() async {
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    await widget.onLoggedOut();
  }

  Future<void> load() async {
    final stamp = ++generation;
    change(() {
      loading = true;
      error = '';
      selected.clear();
      files = [];
      records = [];
    });
    try {
      if (page == 0) {
        final list = await api.listFiles(prefix: prefix);
        if (stamp == generation) files = list;
      } else if (team) {
        final list = await api.listFiles(team: true);
        if (stamp != generation) return;
        files = list
            .where((e) =>
                RegExp(r'^users/[^/]+/.+').hasMatch(e.key) && !e.isDirectory)
            .toList();
      } else if (page >= 2) {
        final data = await api.drive(page == 2 ? 'shares' : 'trash');
        if (stamp == generation) records = data['items'] as List;
      }
    } catch (e) {
      if (stamp != generation) return;
      if (e is ApiException && e.isUnauthorized) {
        await logout();
        return;
      }
      error = e.toString();
    }
    if (stamp != generation) return;
    change(() => loading = false);
    try {
      final q = await api.drive('quota');
      if (stamp == generation) change(() => quota = q);
    } catch (e) {
      if (stamp == generation && e is ApiException && e.isUnauthorized) {
        await logout();
      }
    }
  }

  void go(int index, [String path = '']) {
    search.clear();
    focus.unfocus();
    page = index;
    prefix = path;
    load();
  }

  void back() {
    if (selected.isNotEmpty) {
      change(selected.clear);
    } else if (team && prefix.isNotEmpty) {
      final parent = parentOf(prefix);
      go(teamPage, parent.split('/').length <= 3 ? '' : parent);
    } else if (page != 0 || prefix.isNotEmpty) {
      go(0, parentOf(prefix));
    }
  }

  // Group only public keys. Two owners can have identically named folders.
  Iterable<FileItem> sharedChildren() {
    final children = <String, FileItem>{};
    for (final item in files) {
      final parts = item.key.split('/');
      final base = prefix.isEmpty ? 'users/${parts[1]}/' : prefix;
      if (!item.key.startsWith(base)) continue;
      final tail = item.key.substring(base.length);
      final slash = tail.indexOf('/');
      if (slash < 0) {
        children[item.key] = item;
      } else {
        final folder = tail.substring(0, slash);
        final key = '$base$folder/';
        children.putIfAbsent(
            key, () => FileItem(key: key, name: folder, isDirectory: true));
      }
    }
    return children.values;
  }

  List<FileItem> get visible {
    final q = search.text.trim().toLowerCase();
    final source = team && q.isEmpty ? sharedChildren() : files;
    final list = source.where((e) => e.name.toLowerCase().contains(q)).toList();
    list.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      final cmp = switch (sort) {
        1 => (a.size ?? 0).compareTo(b.size ?? 0),
        2 => (a.lastModified?.millisecondsSinceEpoch ?? 0)
            .compareTo(b.lastModified?.millisecondsSinceEpoch ?? 0),
        _ => a.name.toLowerCase().compareTo(b.name.toLowerCase())
      };
      return reverse ? -cmp : cmp;
    });
    return list;
  }

  void toggle(FileItem f) => change(() {
        if (!selected.remove(f.key)) selected.add(f.key);
      });
  void all() {
    final list = visible;
    change(() {
      if (selected.length == list.length) {
        selected.clear();
      } else {
        selected.addAll(list.map((e) => e.key));
      }
    });
  }

  Widget button(String label, IconData icon, VoidCallback? fn) =>
      IconButton(tooltip: label, icon: Icon(icon, size: 21), onPressed: fn);
  Widget sidebar() {
    final q = quota;
    return ColoredBox(
        color: colors.surfaceContainerLow,
        child: Column(children: [
          const Padding(
              padding: EdgeInsets.fromLTRB(20, 26, 12, 27),
              child: Row(children: [
                Icon(Icons.cloud_rounded, color: blue, size: 34),
                SizedBox(width: 9),
                Flexible(
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('CocoCloud',
                            style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 20,
                                letterSpacing: -.6))))
              ])),
          Expanded(
              child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                for (final i in const [0, teamPage, 1, 2, 3])
                  Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Material(
                          color: i == page
                              ? blue.withOpacity(.12)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                          child: ListTile(
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                              selected: i == page,
                              selectedColor: colors.primary,
                              leading: Icon(symbols[i], size: 21),
                              title: Text(sections[i],
                                  style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600)),
                              onTap: () {
                                if (!wide) scaffold.currentState?.closeDrawer();
                                go(i);
                              }))),
                const Divider(height: 36),
                Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('存储空间',
                              style: TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 10),
                          if (q != null) ...[
                            if ((q['limit'] as int) > 0)
                              LinearProgressIndicator(
                                  value: (q['used'] / q['limit'] as double)
                                      .clamp(0, 1)),
                            Text(
                                '${formatFileSize(q['used'])} / ${q['limit'] == 0 ? '不限额' : formatFileSize(q['limit'])}'),
                            Text('回收站 ${formatFileSize(q['trash'])}',
                                style: Theme.of(context).textTheme.bodySmall)
                          ] else
                            const Text('暂无统计')
                        ]))
              ])),
          ListTile(
              leading: const Icon(Icons.logout, size: 20),
              title: const Text('退出登录'),
              enabled: !busy,
              onTap: logout)
        ]));
  }

  Widget header() => Row(children: [
        if (!wide)
          button('菜单', Icons.menu, () => scaffold.currentState?.openDrawer()),
        Expanded(
            child: Text(sections[page],
                style: const TextStyle(
                    fontSize: 21, fontWeight: FontWeight.bold))),
        if (page == 0) ...[
          if (wide)
            FilledButton.icon(
                onPressed: busy ? null : upload,
                icon: const Icon(Icons.cloud_upload_outlined, size: 20),
                label: const Text('上传文件'))
          else
            button('上传文件', Icons.cloud_upload_outlined, busy ? null : upload),
          button('新建文件夹', Icons.create_new_folder_outlined, busy ? null : mkdir)
        ],
        button('刷新', Icons.refresh, load)
      ]);
  Widget controls(List<FileItem> list) {
    final paths = prefix
        .split('/')
        .where((s) => s.isNotEmpty)
        .skip(team ? 2 : 0)
        .toList();
    final base = team && prefix.isNotEmpty
        ? "${prefix.split('/').take(2).join('/')}/"
        : '';
    return Column(children: [
      Row(children: [
        Expanded(
            child: TextField(
                controller: search,
                focusNode: focus,
                onChanged: (_) => change(selected.clear),
                decoration: InputDecoration(
                    hintText: '搜索当前目录',
                    isDense: true,
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: search.text.isEmpty
                        ? null
                        : button(
                            '清空',
                            Icons.close,
                            () => change(() {
                                  search.clear();
                                  selected.clear();
                                })),
                    filled: true,
                    fillColor: colors.surfaceContainerLow,
                    border: OutlineInputBorder(
                        borderSide: BorderSide.none,
                        borderRadius: BorderRadius.circular(12))))),
        PopupMenuButton<int>(
            tooltip: '排序',
            icon: Icon(reverse ? Icons.south : Icons.north, size: 20),
            onSelected: (i) {
              change(() {
                reverse = i == sort ? !reverse : i != 0;
                sort = i;
              });
              savePrefs();
            },
            itemBuilder: (_) => [
                  for (int i = 0; i < 3; i++)
                    CheckedPopupMenuItem(
                        value: i,
                        checked: sort == i,
                        child: Text(['名称', '大小', '修改时间'][i]))
                ]),
        button(grid ? '列表视图' : '网格视图',
            grid ? Icons.view_list_outlined : Icons.grid_view_rounded, () {
          change(() => grid = !grid);
          savePrefs();
        })
      ]),
      SizedBox(
          height: 48,
          child: Row(children: [
            if (prefix.isNotEmpty) button('上一级', Icons.arrow_back, back),
            Expanded(
                child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      TextButton(
                          onPressed: () => go(page),
                          child: Text(team ? '共享根目录' : '全部文件')),
                      for (int i = 0; i < paths.length; i++) ...[
                        const Icon(Icons.chevron_right, size: 16),
                        TextButton(
                            onPressed: () => go(
                                page, '$base${paths.take(i + 1).join('/')}/'),
                            child: Text(paths[i]))
                      ]
                    ]))),
            Text('${list.length} 项',
                style: Theme.of(context).textTheme.bodySmall)
          ])),
      if (!team && list.isNotEmpty)
        Row(children: [
          Checkbox(
              tristate: true,
              value: selected.isEmpty
                  ? false
                  : selected.length == list.length
                      ? true
                      : null,
              onChanged: (_) => all()),
          if (selected.isEmpty) ...[
            const Expanded(child: Text('名称')),
            if (wide) ...[
              const SizedBox(width: 100, child: Text('大小')),
              const SizedBox(width: 214, child: Text('修改时间'))
            ]
          ] else ...[
            Expanded(child: Text('已选 ${selected.length}')),
            for (final e in {
              '复制': Icons.copy_outlined,
              '移动': Icons.drive_file_move_outline,
              '删除': Icons.delete_outline
            }.entries)
              button(
                  e.key,
                  e.value,
                  busy
                      ? null
                      : () => batch(
                          e.key,
                          files
                              .where((f) => selected.contains(f.key))
                              .toList())),
            button('取消选择', Icons.close, () => change(selected.clear))
          ]
        ]),
      const Divider(height: 1)
    ]);
  }

  Widget glyph(FileItem f, {double size = 36}) {
    final (icon, tint) = switch (f.extension.toLowerCase()) {
      _ when f.isDirectory => (Icons.folder_rounded, const Color(0xffffb439)),
      _ when f.isImage => (Icons.image_rounded, Colors.teal),
      _ when f.isVideo => (Icons.smart_display_rounded, Colors.pink),
      _ when f.isAudio => (Icons.audiotrack, Colors.purple),
      _ when f.isArchive => (Icons.folder_zip_rounded, Colors.orange),
      '.apk' => (Icons.android, Colors.green),
      '.pdf' => (Icons.picture_as_pdf, Colors.red),
      '.xlsx' || '.csv' => (Icons.table_chart, Colors.teal),
      _ => (Icons.description_rounded, blue)
    };
    return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
            color: tint.withOpacity(.12),
            borderRadius: BorderRadius.circular(10)),
        child: Icon(icon, color: tint, size: size * .69));
  }

  Widget tile(FileItem f) {
    final active = selected.contains(f.key);
    final check = team
        ? const SizedBox(width: 8)
        : Checkbox(value: active, onChanged: (_) => toggle(f));
    final more = button('更多操作', Icons.more_horiz, busy ? null : () => menu(f));
    final name = Text(f.name,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        style: const TextStyle(fontWeight: FontWeight.w500));
    final info = f.isDirectory ? '文件夹' : formatFileSize(f.size);
    final size = team ? "${f.key.split('/')[1]} · $info" : info;
    final time = date(f.lastModified);
    return Material(
        color: active
            ? blue.withOpacity(.11)
            : grid
                ? colors.surfaceContainerLow
                : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onSecondaryTapDown: busy ? null : (d) => menu(f, d.globalPosition),
            onLongPress: team ? null : () => toggle(f),
            onTap: () {
              if (selected.isNotEmpty) {
                toggle(f);
              } else if (f.isDirectory) {
                go(page, f.key);
              } else if (!busy) {
                preview(f);
              }
            },
            child: grid
                ? Column(children: [
                    Row(children: [check, const Spacer(), more]),
                    glyph(f, size: 48),
                    const SizedBox(height: 10),
                    Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: name),
                    Text(size,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall)
                  ])
                : SizedBox(
                    height: 66,
                    child: Row(children: [
                      check,
                      glyph(f),
                      const SizedBox(width: 12),
                      Expanded(
                          child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            name,
                            if (!wide)
                              Text('$size · $time',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall)
                          ])),
                      if (wide) ...[
                        SizedBox(
                            width: 100,
                            child: Text(size,
                                maxLines: 2, overflow: TextOverflow.ellipsis)),
                        SizedBox(
                            width: 134,
                            child: Text(time,
                                style: Theme.of(context).textTheme.bodySmall)),
                        SizedBox(
                            width: 40,
                            child: f.isDirectory
                                ? null
                                : button('下载', Icons.file_download_outlined,
                                    busy ? null : () => download(f)))
                      ],
                      more
                    ]))));
  }

  Widget empty(String title, IconData icon, [Widget? action]) => Center(
          child: SingleChildScrollView(
              child: Column(children: [
        Icon(icon, color: colors.primary, size: 54),
        const SizedBox(height: 12),
        Text(title, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        if (action != null) action
      ])));
  Widget content(List<FileItem> list) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error.isNotEmpty) {
      return empty(error, Icons.cloud_off,
          TextButton(onPressed: load, child: const Text('重新加载')));
    }
    if (page == 1) {
      return history.isEmpty && activity.isEmpty
          ? empty('本次登录还没有传输记录', symbols[1])
          : ListView(children: [
              for (final h in history)
                ListTile(
                    leading: Icon(h.startsWith('失败')
                        ? Icons.error_outline
                        : Icons.check_circle_outline),
                    title: Text(h))
            ]);
    }
    if (page >= 2 && !team) {
      return records.isEmpty
          ? empty('${sections[page]}为空', symbols[page])
          : ListView.builder(
              itemCount: records.length,
              itemBuilder: (_, i) => record(records[i]));
    }
    if (list.isEmpty) {
      if (team && search.text.isEmpty) {
        return empty('暂无企业公开文件', Icons.groups_outlined);
      }
      return search.text.isNotEmpty
          ? empty('没有匹配的文件', Icons.search_off)
          : empty(
              '文件夹还是空的',
              Icons.folder_open,
              OutlinedButton(
                  onPressed: busy ? null : upload, child: const Text('上传到这里')));
    }
    return RefreshIndicator(
        onRefresh: load,
        child: grid
            ? GridView.builder(
                padding: const EdgeInsets.only(top: 12),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    mainAxisExtent: 168,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10),
                itemCount: list.length,
                itemBuilder: (_, i) => tile(list[i]))
            : ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: list.length,
                itemBuilder: (_, i) => tile(list[i]),
                separatorBuilder: (_, i) =>
                    const Divider(height: 1, indent: 48)));
  }

  @override
  Widget build(BuildContext context) {
    final list = visible;
    return PopScope(
        canPop: page == 0 && prefix.isEmpty && selected.isEmpty,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) back();
        },
        child: CallbackShortcuts(
            bindings: {
              for (final meta in [true, false]) ...{
                SingleActivator(LogicalKeyboardKey.keyA,
                    meta: meta, control: !meta): () {
                  if (page == 0 && !focus.hasFocus) all();
                },
                SingleActivator(LogicalKeyboardKey.keyF,
                    meta: meta, control: !meta): focus.requestFocus
              },
              const SingleActivator(LogicalKeyboardKey.escape): back,
              const SingleActivator(LogicalKeyboardKey.f5): load
            },
            child: Focus(
                autofocus: true,
                child: Scaffold(
                    key: scaffold,
                    drawer:
                        wide ? null : Drawer(child: SafeArea(child: sidebar())),
                    body: SafeArea(
                        child: Row(children: [
                      if (wide) SizedBox(width: 206, child: sidebar()),
                      Expanded(
                          child: Padding(
                              padding: EdgeInsets.fromLTRB(wide ? 26 : 10,
                                  wide ? 20 : 6, wide ? 26 : 10, 8),
                              child: Column(children: [
                                header(),
                                const SizedBox(height: 14),
                                if (activity.isNotEmpty) ...[
                                  Text(activity,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                  LinearProgressIndicator(value: progress),
                                  const SizedBox(height: 8)
                                ],
                                if (!wide && (page == 0 || team)) ...[
                                  SizedBox(
                                      width: double.infinity,
                                      child: SegmentedButton<int>(
                                          showSelectedIcon: false,
                                          segments: const [
                                            ButtonSegment(
                                                value: 0, label: Text('我的文件')),
                                            ButtonSegment(
                                                value: teamPage,
                                                label: Text('企业共享'))
                                          ],
                                          selected: {page},
                                          onSelectionChanged: (values) =>
                                              go(values.first))),
                                  const SizedBox(height: 8)
                                ],
                                if (page == 0 || team) controls(list),
                                Expanded(child: content(list))
                              ])))
                    ]))))));
  }
}
