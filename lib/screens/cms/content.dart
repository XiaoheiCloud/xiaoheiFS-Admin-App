import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:html/parser.dart' as html;
import '../../app_state.dart';
import '../../services/api_client.dart';
import '../../services/list_query.dart';
import '../../widgets/console.dart';
import '../../widgets/records.dart';
import '../audit_logs_screen.dart';
import 'media.dart';
import 'editor.dart';

typedef Item = Map<String, dynamic>;

enum ContentKind {
  posts('文章管理', '文章', Icons.article_outlined),
  categories('内容分类', '分类', Icons.folder_open),
  blocks('模块管理', '模块', Icons.dashboard_outlined),
  navigation('顶部导航', '导航', Icons.menu_open),
  media('媒体库', '图片', Icons.photo_library_outlined);

  const ContentKind(this.title, this.label, this.icon);
  final String title, label;
  final IconData icon;
  Widget screen() =>
      this == media ? const MediaScreen() : ContentList(kind: this);
}

class ContentHub extends StatelessWidget {
  const ContentHub({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('内容运营')),
    body: ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final k in ContentKind.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: Colors.white,
              child: ListTile(
                leading: Icon(k.icon, color: blue),
                title: Text(k.title),
                subtitle: Text(
                  const [
                    '草稿、发布与置顶',
                    '分类标识、语言和可见性',
                    '页面模块与自定义内容',
                    '菜单链接、顺序与打开方式',
                    '上传图片、预览与复制链接',
                  ][k.index],
                  style: caption,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => k.screen()),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

const _navKey = 'site_nav_items';
const _base = '/admin/api/v1';
List<Item> records(Item data) => [
  for (final row in data['items'] ?? []) Map<String, dynamic>.from(row),
];
Future<String> navigation(ApiClient api) async {
  final data = records(await api.getJson('$_base/settings'));
  return data
          .where((r) => r['key'] == _navKey)
          .firstOrNull?['value']
          ?.toString() ??
      '';
}

List<Item> parseMenu(String text) {
  final entries = text.trim().isEmpty ? [] : jsonDecode(text) as List;
  if (entries.isNotEmpty) {
    return [for (final r in entries) Map<String, dynamic>.from(r)];
  }
  return [
    for (final lang in ['zh-CN', 'en-US'])
      for (final (i, path) in [
        '/products',
        '/solutions',
        '/activities',
        '/docs',
      ].indexed)
        {
          'id': '$lang-$i',
          'url': path,
          'label': (lang == 'zh-CN'
              ? ['产品', '解决方案', '最新活动', '文档与支持']
              : ['Products', 'Solutions', 'Activities', 'Docs'])[i],
          'target': '_self',
          'lang': lang,
          'enabled': true,
        },
  ];
}

class ContentList extends StatefulWidget {
  const ContentList({required this.kind, super.key});
  final ContentKind kind;
  @override
  State<ContentList> createState() => _ContentState();
}

class _ContentState extends State<ContentList> {
  ContentKind get kind => widget.kind;
  bool get posts => kind == ContentKind.posts;
  bool get nav => kind == ContentKind.navigation;
  String get path => '$_base/cms/${kind.name}';
  ApiClient get api => context.read<AppState>().apiClient!;
  final search = TextEditingController();
  int page = 1, total = 0, generation = 0;
  String status = '', menuSnapshot = '';
  int? category;
  String? error;
  List<Item> rows = [], categories = [];
  bool loading = false, saving = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final now = ++generation, key = search.text.trim().toLowerCase();
    setState(() {
      loading = true;
      error = null;
    });
    bool matches(Item r) => [
      'title',
      'label',
      'summary',
      'url',
      'name',
      'type',
      'key',
      'slug',
      'page',
    ].any((k) => '${r[k] ?? ''}'.toLowerCase().contains(key));
    try {
      if (posts) {
        final client = api;
        final (result, cats) = await (
          listQuery<Item>(
            client,
            path,
            (r) => r,
            limit: 20,
            offset: (page - 1) * 20,
            query: {
              if (category != null) 'category_id': '$category',
              if (status.isNotEmpty) 'status': status,
            },
            matches: key.isEmpty ? null : matches,
            cancelled: () => !mounted || now != generation,
          ),
          client.getJson('$_base/cms/categories'),
        ).wait;
        if (!mounted || now != generation) return;
        categories = records(cats);
        rows = result.items;
        total = result.total;
        if (page > 1 && rows.isEmpty) {
          page = 1;
          return load();
        }
      } else if (nav) {
        final raw = await navigation(api);
        if (!mounted || now != generation) return;
        menuSnapshot = raw;
        rows = parseMenu(raw);
        total = rows.length;
      } else {
        final data = await api.getJson(path);
        if (!mounted || now != generation) return;
        rows = records(data)
            .where(
              (r) =>
                  matches(r) &&
                  (status.isEmpty || r['visible'] == (status == 'shown')),
            )
            .toList();
        total = rows.length;
      }
    } catch (e) {
      if (now == generation) error = failure(e);
    } finally {
      if (mounted && now == generation) setState(() => loading = false);
    }
  }

  Future<void> write(Future<void> Function() operation) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await operation();
      if (!mounted) return;
      toast(context, '操作成功');
      await load();
    } catch (e) {
      if (mounted) toast(context, failure(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> menu(List<Item> next) async {
    final client = api;
    if (await navigation(client) != menuSnapshot) {
      throw const FormatException('导航已在其他地方更改，请刷新后重试');
    }
    await client.patchJson(
      '$_base/settings',
      body: {'key': _navKey, 'value': jsonEncode(next)},
    );
  }

  Future<void> edit([Item? row]) async {
    if (saving || loading) return;
    if (posts && categories.isEmpty) {
      if (!await confirmAction(
            context,
            '请先创建分类',
            '文章需要关联一个分类。',
            confirm: '管理分类',
          ) ||
          !mounted) {
        return;
      }
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ContentKind.categories.screen()),
      );
      if (mounted) await load();
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ContentForm(
          kind: kind,
          initial: row,
          categories: categories,
          submit: (data) async {
            if (nav) {
              final items = [...rows];
              if (row == null) {
                items.add(data);
              } else {
                items[items.indexOf(row)] = data;
              }
              await menu(items);
            } else if (row == null) {
              await api.postJson(path, body: data);
            } else {
              await api.patchJson('$path/${row['id']}', body: data);
            }
          },
        ),
      ),
    );
    if (mounted) await load();
  }

  String label(Item r) =>
      '${r['title'] ?? r['label'] ?? r['name'] ?? r['type'] ?? '-'}';
  Future<void> remove(Item r) async {
    if (!await confirmAction(
          context,
          '删除${kind.label}',
          '确认删除「${label(r)}」？删除后无法恢复。',
          destructive: true,
          confirm: '删除',
        ) ||
        !mounted) {
      return;
    }
    await write(() async {
      if (nav) {
        await menu([...rows]..remove(r));
      } else {
        await api.deleteJson('$path/${r['id']}');
      }
    });
  }

  void searchNow() {
    page = 1;
    load();
  }

  Widget tile(Item r) {
    final index = rows.indexOf(r);
    final enabled = posts
        ? r['status'] == 'published'
        : r[nav ? 'enabled' : 'visible'] != false;
    final subtitle = switch (kind) {
      ContentKind.posts => [
        categories
                .where((c) => c['id'] == r['category_id'])
                .firstOrNull?['name'] ??
            '未分类',
        r['lang'],
        if (r['pinned'] == true) '置顶',
        localTime(r['published_at'] ?? r['updated_at'] ?? r['created_at']),
      ].join('  ·  '),
      ContentKind.navigation => '${r['url']}　${r['lang'] ?? '全部语言'}',
      ContentKind.categories =>
        "${r['key']}　${r['lang']}　排序 ${r['sort_order']}",
      _ => "${r['page']} / ${r['type']}　${r['lang']}",
    };
    void move(int to) => write(() async {
      final items = [...rows];
      items.removeAt(index);
      items.insert(to, r);
      await menu(items);
    });
    return RecordCard(
      title: label(r),
      status: Tag(
        posts ? (enabled ? '已发布' : '草稿') : (enabled ? '显示' : '隐藏'),
        color: enabled ? success : muted,
      ),
      tap: () => edit(r),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (posts && validUrl('${r['cover_url']}'))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Image.network(
                mediaUrl(context, r['cover_url']),
                height: 115,
                fit: BoxFit.cover,
                cacheWidth: 680,
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            ),
          Text(subtitle, style: secondary),
          if (posts && '${r['summary'] ?? ''}'.isNotEmpty)
            Text(
              r['summary'],
              style: caption,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
      actions: [
        if (nav) ...[
          IconButton(
            tooltip: '上移',
            onPressed: index == 0 ? null : () => move(index - 1),
            icon: const Icon(Icons.arrow_upward),
          ),
          IconButton(
            tooltip: '下移',
            onPressed: index == rows.length - 1 ? null : () => move(index + 1),
            icon: const Icon(Icons.arrow_downward),
          ),
        ],
        if (posts)
          TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ArticleEditor(
                  initial: r['content_html'] ?? '',
                  preview: true,
                ),
              ),
            ),
            child: const Text('预览'),
          ),
        if (!posts)
          Switch(
            value: enabled,
            onChanged: (v) => write(() async {
              if (nav) {
                await menu([
                  for (final e in rows)
                    if (e == r) {...e, 'enabled': v} else e,
                ]);
              } else {
                await api.patchJson('$path/${r['id']}', body: {'visible': v});
              }
            }),
          ),
        TextButton(
          onPressed: () => remove(r),
          child: const Text('删除', style: TextStyle(color: danger)),
        ),
        OutlinedButton(onPressed: () => edit(r), child: const Text('编辑')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(kind.title)),
    body: AbsorbPointer(
      absorbing: saving,
      child: Records(
        title: nav ? '站点菜单' : '${kind.label}列表',
        refresh: load,
        page: page,
        total: total,
        pageSize: posts ? 20 : total + 1,
        busy: loading || saving,
        error: error,
        onPage: (p) {
          page = p;
          load();
        },
        create: FilledButton.icon(
          onPressed: loading || error != null ? null : () => edit(),
          icon: const Icon(Icons.add),
          label: Text('新增${kind.label}'),
        ),
        filters: nav
            ? const Notice('上下移动调整顺序，每次修改自动保存。空菜单使用网站默认导航。')
            : Column(
                children: [
                  if (posts)
                    DropdownButtonFormField<int>(
                      key: ValueKey(category),
                      isExpanded: true,
                      initialValue: categories.any((c) => c['id'] == category)
                          ? category
                          : 0,
                      items: [
                        const DropdownMenuItem(value: 0, child: Text('全部分类')),
                        for (final c in categories)
                          DropdownMenuItem(
                            value: c['id'],
                            child: Text('${c['name']} · ${c['lang']}'),
                          ),
                      ],
                      onChanged: (v) {
                        category = v == 0 ? null : v;
                        searchNow();
                      },
                    ),
                  Filters(
                    controller: search,
                    hint: '搜索${kind.label}',
                    onSearch: searchNow,
                    status: status,
                    choices: posts
                        ? const {'': '全部', 'draft': '草稿', 'published': '已发布'}
                        : const {'': '全部', 'shown': '显示', 'hidden': '隐藏'},
                    onStatus: (s) {
                      status = s;
                      searchNow();
                    },
                    reset: () {
                      search.clear();
                      status = '';
                      category = null;
                      searchNow();
                    },
                  ),
                ],
              ),
        children: [for (final row in rows) tile(row)],
      ),
    ),
  );
}

class ContentForm extends StatefulWidget {
  const ContentForm({
    super.key,
    required this.kind,
    this.initial,
    this.categories = const [],
    required this.submit,
  });
  final ContentKind kind;
  final Item? initial;
  final List<Item> categories;
  final Future<void> Function(Item) submit;
  @override
  State<ContentForm> createState() => _FormState();
}

class _FormState extends State<ContentForm> {
  final fields = GlobalKey<FormState>();
  late final bool nav = widget.kind == ContentKind.navigation,
      post = widget.kind == ContentKind.posts,
      block = widget.kind == ContentKind.blocks;
  late final Item data = {
    if (nav) ...{
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'target': '_self',
      'enabled': true,
      'lang': '',
    } else ...{
      'sort_order': 0,
      'lang': 'zh-CN',
      if (!post) 'visible': true,
    },
    if (post) ...{
      'status': 'draft',
      'pinned': false,
      'slug': 'post-${DateTime.now().millisecondsSinceEpoch}',
    },
    if (block) ...{'page': 'home', 'type': 'custom_html', 'content_json': '{}'},
    ...?widget.initial,
  };
  bool busy = false, dirty = false;
  String get bodyKey => block ? 'custom_html' : 'content_html';
  String get content => data[bodyKey] ?? '';
  String str(String k) => '${data[k] ?? ''}';
  Widget input(
    String key,
    String label, {
    bool required = false,
    int lines = 1,
    bool number = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      key: ValueKey(key),
      initialValue: str(key),
      decoration: InputDecoration(labelText: required ? '$label *' : label),
      maxLines: lines,
      keyboardType: number ? TextInputType.number : null,
      validator: (v) {
        final text = v?.trim() ?? '';
        if (required && text.isEmpty) return '请填写$label';
        if (number && int.tryParse(text) == null) return '请输入整数';
        if ((key == 'url' || key == 'cover_url') &&
            text.isNotEmpty &&
            !validUrl(text)) {
          return '请输入站内路径或 HTTP(S) 地址';
        }
        if (key == 'content_json') {
          try {
            jsonDecode(text);
          } catch (_) {
            return '请检查模块数据格式';
          }
        }
        return null;
      },
      onChanged: (v) {
        dirty = true;
        data[key] = number ? int.tryParse(v) : v.trim();
      },
    ),
  );
  Widget select(String key, String label, Map<dynamic, String> options) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: DropdownButtonFormField<dynamic>(
          isExpanded: true,
          initialValue: options.containsKey(data[key]) ? data[key] : null,
          decoration: InputDecoration(labelText: label),
          items: [
            for (final e in options.entries)
              DropdownMenuItem(
                value: e.key,
                child: Text(e.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          validator: (v) => v == null ? '请选择$label' : null,
          onChanged: (v) {
            setState(() {
              data[key] = v;
              dirty = true;
            });
          },
        ),
      );
  Widget flag(String key, String label) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    value: data[key] == true,
    onChanged: (v) => setState(() {
      data[key] = v;
      dirty = true;
    }),
  );
  Future<void> body() async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => ArticleEditor(initial: content)),
    );
    if (result != null && mounted) {
      setState(() {
        data[bodyKey] = result;
        dirty = true;
      });
    }
  }

  Future<void> cover() async {
    setState(() => busy = true);
    try {
      final url = await choosePhoto(context);
      if (mounted && url != null) {
        setState(() {
          data['cover_url'] = url;
          dirty = true;
        });
      }
    } catch (e) {
      if (mounted) toast(context, failure(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> date() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(str('published_at'))?.toLocal() ?? now,
      firstDate: DateTime(1970),
      lastDate: DateTime(2200),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (time != null && mounted) {
      setState(() {
        dirty = true;
        data['published_at'] = DateTime(
          day.year,
          day.month,
          day.day,
          time.hour,
          time.minute,
        ).toUtc().toIso8601String();
      });
    }
  }

  Future<void> save() async {
    if (busy || !fields.currentState!.validate()) return;
    final payload = Map<String, dynamic>.of(data)
      ..remove('created_at')
      ..remove('updated_at');
    if (!nav) payload.remove('id');
    if (post) {
      final published = data['status'] == 'published';
      final clean = cleanArticle(content);
      final fragment = html.parseFragment(clean);
      if (published &&
          (fragment.text ?? '').trim().isEmpty &&
          fragment.querySelector('img') == null) {
        toast(context, '发布前请填写正文');
        return;
      }
      payload[bodyKey] = clean;
      payload['published_at'] = published
          ? (data['published_at'] ?? DateTime.now().toUtc().toIso8601String())
          : null;
      if (published &&
          !await confirmAction(
            context,
            '确认发布',
            '将「${str('title')}」保存为已发布文章。',
            confirm: '发布',
          )) {
        return;
      }
    }
    if (!mounted) return;
    setState(() => busy = true);
    try {
      await widget.submit(payload);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, failure(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> leave() async {
    if (!busy &&
        (!dirty ||
            await confirmAction(
              context,
              '退出编辑',
              '尚有未保存的修改，确定放弃吗？',
              destructive: true,
            )) &&
        mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final published = post && data['status'] == 'published';
    final heading =
        '${widget.initial == null ? '新增' : '编辑'}${widget.kind.label}';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) {
        if (!did) leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(heading),
          leading: BackButton(onPressed: leave),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(
              onPressed: busy ? null : save,
              child: Text(
                busy
                    ? '处理中…'
                    : post
                    ? (published ? '保存并发布' : '保存草稿')
                    : '保存',
              ),
            ),
          ),
        ),
        body: AbsorbPointer(
          absorbing: busy,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Form(
              key: fields,
              child: Column(
                children: [
                  Panel(
                    title: '基本信息',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (post || block) input('title', '标题', required: true),
                        if (post) ...[
                          select('category_id', '文章分类', {
                            for (final c in widget.categories)
                              c['id']: '${c['name']} · ${c['lang']}',
                          }),
                          input('slug', '网址标识', required: true),
                          input('summary', '摘要', lines: 3),
                        ],
                        if (nav) ...[
                          input('label', '导航名称', required: true),
                          input('url', '链接地址', required: true),
                          select('target', '打开方式', const {
                            '_self': '当前页面',
                            '_blank': '新窗口',
                          }),
                        ],
                        if (widget.kind == ContentKind.categories) ...[
                          input('name', '分类名称', required: true),
                          input('key', '分类标识', required: true),
                        ],
                        if (block) ...[
                          input('subtitle', '副标题'),
                          input('page', '页面标识', required: true),
                          input('type', '模块类型', required: true),
                          input('content_json', '模块数据（JSON）', lines: 4),
                        ],
                        select('lang', '显示语言', {
                          if (nav) '': '全部语言',
                          'zh-CN': '简体中文',
                          'en-US': 'English',
                          if (!['', 'zh-CN', 'en-US'].contains(data['lang']))
                            str('lang'): str('lang'),
                        }),
                        if (!nav) input('sort_order', '排序', number: true),
                        if (nav)
                          flag('enabled', '显示导航')
                        else if (!post)
                          flag('visible', '对外显示'),
                      ],
                    ),
                  ),
                  if (post || block) ...[
                    const SizedBox(height: 12),
                    Panel(
                      title: block ? '自定义内容' : '正文',
                      action: TextButton(
                        onPressed: body,
                        child: const Text('编辑正文'),
                      ),
                      child: InkWell(
                        onTap: body,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            content.isEmpty
                                ? '点击编写正文、插入图片'
                                : (html.parseFragment(content).text ?? '')
                                      .trim()
                                      .isEmpty
                                ? '已插入图片'
                                : html.parseFragment(content).text!,
                            maxLines: 5,
                            overflow: TextOverflow.ellipsis,
                            style: secondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (post) ...[
                    const SizedBox(height: 12),
                    Panel(
                      title: '封面与发布',
                      child: Column(
                        children: [
                          if (validUrl(str('cover_url')))
                            Image.network(
                              mediaUrl(context, str('cover_url')),
                              height: 120,
                              errorBuilder: (_, _, _) => const Text('无法预览封面'),
                            ),
                          Row(
                            children: [
                              TextButton.icon(
                                onPressed: cover,
                                icon: const Icon(Icons.photo_outlined),
                                label: const Text('选择封面'),
                              ),
                              if (str('cover_url').isNotEmpty)
                                TextButton(
                                  onPressed: () => setState(() {
                                    data['cover_url'] = '';
                                    dirty = true;
                                  }),
                                  child: const Text('移除'),
                                ),
                            ],
                          ),
                          KeyedSubtree(
                            key: ValueKey('cover-${data['cover_url']}'),
                            child: input('cover_url', '封面地址'),
                          ),
                          flag('pinned', '置顶文章'),
                          select('status', '发布状态', const {
                            'draft': '草稿',
                            'published': '已发布',
                          }),
                          if (published)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              onTap: date,
                              title: const Text('发布时间'),
                              subtitle: Text(
                                data['published_at'] == null
                                    ? '当前时间'
                                    : localTime(data['published_at']),
                              ),
                              trailing: const Icon(
                                Icons.calendar_today_outlined,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
