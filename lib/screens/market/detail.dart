part of 'market.dart';

class _Detail extends StatefulWidget {
  const _Detail(this.market, this.id, this.initial);
  final MarketController market;
  final String id;
  final String? initial;
  @override
  State<_Detail> createState() => _DetailState();
}

class _DetailState extends State<_Detail> {
  MarketController get market => widget.market;
  late String version;
  int tab = 0;
  Data once = {};
  final drafts = <String, _ReviewDraft>{};
  @override
  void initState() {
    super.initState();
    final item = market.find(widget.id)!;
    version = releaseOf(item, widget.initial ?? '').isEmpty
        ? versionOf(item)
        : widget.initial!;
  }

  void choose(String value) => setState(() {
    version = value;
    once = {};
  });
  Future<void> preview(Data item, {Data? backup}) async {
    final accepted = await _preview(
      context,
      market,
      item,
      backup?['Version'] ?? version,
      backup: str(backup?['ID']),
      mode: str(once['Mode']),
      source: str(once['Source']),
    );
    if (accepted && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: market,
    builder: (context, _) {
      final p = market.find(widget.id);
      if (p == null) {
        return Scaffold(
          appBar: AppBar(title: const Text('插件详情')),
          body: const Notice('目录发生变化，请返回刷新。'),
        );
      }
      final v = releaseOf(p, version);
      final asset = assetOf(v, market.platform);
      final available = sources([
        ...rows(asset['Sources']),
        ...rows(market.config['Mirrors']),
      ]);
      final block = market.blocked(p, version);
      final missing =
          needsSource(str(once['Mode'])) &&
          !available.containsKey(once['Source']);
      final current = str(p['Current']);
      final versions = rows(p['Versions']).reversed;
      final signature =
          const {
            'official': '官方已验证',
            'local': '开发者已验证',
            'unsigned': '未签名',
            'untrusted': '未知密钥',
            'invalid': '签名无效',
            'modified': '内容被修改',
          }[p['Signature']] ??
          '未验证';
      final repo = str(p['Repo']);
      final action = FilledButton(
        onPressed: block != '' || missing || market.loading
            ? null
            : () => preview(p),
        child: Text(
          current == ''
              ? '安装插件'
              : current == version
              ? '重新安装'
              : (p['Update'] == true && p['Latest'] == version)
              ? '升级'
              : '切换版本',
        ),
      );
      final warning = block != ''
          ? block
          : missing
          ? '请为本次下载选择有效的源'
          : '';
      return Scaffold(
        appBar: AppBar(title: Text(str(p['Title']))),
        bottomNavigationBar: tab == 2 && versions.isNotEmpty
            ? Material(
                color: Colors.white,
                elevation: 6,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: _pad,
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('已选版本', style: caption),
                              Text(
                                'v$version',
                                style: titleStyle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        action,
                      ],
                    ),
                  ),
                ),
              )
            : null,
        body: SafeArea(
          child: ListView(
            padding: _pad,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Panel(
                padding: _pad,
                child: Column(
                  children: [
                    _Heading(p, market),
                    if (versions.isNotEmpty && tab < 2) ...[
                      _gap,
                      Row(
                        children: [
                          Expanded(
                            child: _choice('目标版本', version, {
                              for (final r in versions)
                                str(r['Version']): 'v${r['Version']}',
                            }, choose),
                          ),
                          const SizedBox(width: 8),
                          action,
                        ],
                      ),
                    ],
                    if (warning != '' && tab != 3) ...[
                      _gap,
                      Notice(warning, warning: true),
                    ],
                  ],
                ),
              ),
              _gap,
              _tabs(
                ['详细介绍', '功能与权限', '版本管理', '评价与讨论'],
                tab,
                (i) => setState(() => tab = i),
              ),
              if (tab == 0)
                Panel(
                  padding: _pad,
                  child: _Readme(
                    str(v['Readme']),
                    item: p,
                    commit: str(v['Commit']),
                  ),
                ),
              if (tab == 1) ...[
                Panel(
                  title: '权限声明',
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                  child: PermissionList(p['Permissions'] as List? ?? []),
                ),
                _gap,
                Panel(
                  title: '支持的功能',
                  action: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 125),
                    child: Text(
                      'v$version',
                      style: caption,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: PluginCapabilities(v['Capabilities']),
                ),
              ],
              if (tab == 2) ...[
                _gap,
                _Versions(
                  market: market,
                  item: p,
                  target: version,
                  options: available,
                  choose: choose,
                  rollback: (b) => preview(p, backup: b),
                ),
              ],
              if (tab == 3)
                _Reviews(
                  p,
                  market.comments(p),
                  version,
                  market.reviewError,
                  market.refreshReviews,
                  drafts.putIfAbsent(version, _ReviewDraft.new),
                  (rows) => market.published(widget.id, rows),
                ),
              if (tab == 0 || tab == 2) ...[
                _gap,
                Panel(
                  padding: EdgeInsets.zero,
                  child: ExpansionTile(
                    title: const Text('安装信息', style: titleStyle),
                    subtitle: Text(
                      '${market.platform} · ${asset.isEmpty ? '无兼容安装包' : _size(asset['Size'])}',
                      style: caption,
                    ),
                    initiallyExpanded: tab == 0,
                    leading: const Icon(
                      Icons.inventory_2_outlined,
                      color: blue,
                      size: 21,
                    ),
                    shape: const Border(),
                    collapsedShape: const Border(),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [
                      InfoLine(
                        '当前版本',
                        current == '' ? '未安装' : '$current · $signature',
                      ),
                      InfoLine(
                        '兼容版本',
                        '${p['Latest'] ?? ''} · 最新 ${p['Newest'] ?? ''}',
                      ),
                      InfoLine(
                        '主程序',
                        '${p['Host'] ?? ''} · 协议 v${p['Protocol'] ?? ''}',
                      ),
                      InfoLine('可用源', available.values.join('、')),
                      InfoLine('许可证', str(p['License'])),
                      InfoLine('插件 ID', widget.id, copy: true),
                      InfoLine('发布日期', str(v['Published'])),
                      InfoLine('签名密钥', str(asset['key_id']), copy: true),
                      if (str(p['external_cost']) != '')
                        Notice(p['external_cost']),
                      _gap,
                      _policy(
                        once,
                        available,
                        () => setState(() {}),
                        label: '本次下载',
                      ),
                      if (repo != '')
                        Wrap(
                          children: [
                            _link('查看源码', '$repo/tree/${v['Commit']}'),
                            _link('反馈问题', '$repo/issues'),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

Widget _link(String title, String url) {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo != '') {
    return const SizedBox.shrink();
  }
  return Builder(
    builder: (context) => TextButton.icon(
      icon: const Icon(Icons.open_in_new, size: 15),
      label: Text(title),
      onPressed: () async {
        try {
          if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
            return;
          }
        } catch (_) {}
        if (context.mounted) _message(context, '无法打开外部浏览器');
      },
    ),
  );
}

// Resolve images using the selected release metadata, never the admin origin.
class _Readme extends StatelessWidget {
  const _Readme(this.source, {this.item, this.commit = ''});
  final String source, commit;
  final Data? item;

  Iterable<Widget> illustrated(dom.Node node) sync* {
    if (node is dom.Text) {
      if (node.data.trim().isNotEmpty) {
        yield Text(node.data.trim(), style: const TextStyle(height: 1.55));
      }
      return;
    }
    if (node is! dom.Element ||
        ['script', 'style', 'iframe', 'template'].contains(node.localName)) {
      return;
    }
    if (node.localName == 'img') {
      final url = readmeImage(
        node.attributes['src'] ?? '',
        str(item?['Repo']),
        commit,
        str(item?['Category']),
        str(item?['plugin_id']),
      );
      final alt = node.attributes['alt'] ?? '';
      yield url == null
          ? Text(alt.isEmpty ? '图片来源不受支持' : alt, style: caption)
          : MarketImage(url, alt: alt);
    } else if (node.querySelector('img') == null) {
      if (node.text.trim().isNotEmpty) {
        yield Text(node.text.trim(), style: const TextStyle(height: 1.55));
      }
    } else {
      for (final child in node.nodes) {
        yield* illustrated(child);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (source.isEmpty) return const Text('暂无介绍');
    final doc = html.parseFragment(
      md.markdownToHtml(source, extensionSet: md.ExtensionSet.gitHubFlavored),
    );
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final e in doc.children) ...[
            if (item != null &&
                (e.localName == 'img' || e.querySelector('img') != null))
              ...illustrated(e)
            else if (e.localName == 'table')
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Table(
                  defaultColumnWidth: const FixedColumnWidth(155),
                  border: TableBorder.all(color: rule),
                  children: [
                    for (final r in e.querySelectorAll('tr'))
                      TableRow(
                        children: [
                          for (final c in r.children)
                            Padding(
                              padding: const EdgeInsets.all(6),
                              child: Text(
                                c.text,
                                style: c.localName == 'th'
                                    ? const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      )
                                    : secondary,
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              )
            else if (['ul', 'ol'].contains(e.localName))
              for (final (i, li) in e.children.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Text(
                    '${e.localName == 'ol' ? '${i + 1}.' : '•'} ${li.text}',
                    style: secondary,
                  ),
                )
            else if (e.localName == 'pre')
              ColoredBox(
                color: canvas,
                child: Padding(
                  padding: _pad,
                  child: Text(e.text, style: secondary),
                ),
              )
            else if (!['script', 'style'].contains(e.localName))
              Text(
                e.text,
                style: e.localName!.startsWith('h')
                    ? titleStyle
                    : const TextStyle(height: 1.6),
              ),
            for (final a
                in e
                    .querySelectorAll('a[href]')
                    .where((a) => a.text.trim().isNotEmpty))
              Align(
                alignment: Alignment.centerLeft,
                child: _link(a.text, a.attributes['href']!),
              ),
            _gap,
          ],
        ],
      ),
    );
  }
}
