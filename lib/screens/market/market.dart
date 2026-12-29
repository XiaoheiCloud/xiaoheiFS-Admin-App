import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:html/dom.dart' as dom;
import '../../services/review_vault.dart';
import '../../services/review_images.dart';
import 'media.dart';
import 'package:flutter/services.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:markdown/markdown.dart' as md;
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../app_state.dart';
import '../../services/api_client.dart';
import '../../services/github_discussion.dart';
import '../../widgets/console.dart';
import '../settings_extra_screens.dart';
import 'controller.dart';
import 'capabilities.dart';

part 'actions.dart';
part 'detail.dart';
part 'sources.dart';
part 'reviews.dart';
part 'review_card.dart';
part 'publish.dart';
part 'versions.dart';
part 'system_update.dart';

const _gap = SizedBox(height: 12);
const _pad = EdgeInsets.all(12);
String _date(dynamic n) => number(n) <= 0
    ? '尚未同步'
    : DateTime.fromMillisecondsSinceEpoch(
        number(n) * 1000,
      ).toString().substring(0, 16);
String _size(dynamic bytes) => number(bytes) == 0
    ? '本地备份'
    : '${(number(bytes) / 1048576).toStringAsFixed(2)} MB';
void _message(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

class MarketLink extends StatefulWidget {
  const MarketLink({super.key});
  @override
  State<MarketLink> createState() => _MarketLinkState();
}

class _MarketLinkState extends State<MarketLink> {
  String badge = '';
  Timer? pending;
  @override
  void dispose() {
    pending?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _summary();
  }

  Future<void> _summary() async {
    final api = context.read<AppState>().apiClient;
    if (api == null) return;
    try {
      final s = await api.getJson('$marketBase/summary');
      if (!mounted) return;
      pending?.cancel();
      if (number(s['Active']) > 0 || s['Checking'] == true) {
        pending = Timer(const Duration(seconds: 5), () {
          if (mounted &&
              ModalRoute.of(context)?.isCurrent == true &&
              WidgetsBinding.instance.lifecycleState ==
                  AppLifecycleState.resumed) {
            _summary();
          }
        });
      }
      if (mounted) {
        setState(
          () => badge = s['Expired'] == true
              ? '安全信息过期'
              : number(s['Revoked']) > 0
              ? '${s['Revoked']} 个已撤销'
              : number(s['Active']) > 0
              ? '${s['Active']} 个任务'
              : s['Checking'] == true
              ? '正在检查'
              : number(s['Updates']) > 0
              ? '${s['Updates']} 个更新'
              : '',
        );
      }
    } catch (_) {
      /* Older servers do not expose the summary. */
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.extension_outlined, size: 20),
    title: const Text('插件中心'),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (badge.isNotEmpty)
          Tag(badge, color: badge.endsWith('更新') ? blue : amber),
        const Icon(Icons.chevron_right, size: 18),
      ],
    ),
    onTap: () async {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const PluginCenter()),
      );
      if (mounted) _summary();
    },
  );
}

Widget _tabs(List<String> labels, int current, ValueChanged<int> select) =>
    Material(
      color: Colors.white,
      child: Row(
        children: [
          for (int i = 0; i < labels.length; i++)
            Expanded(
              flex: labels[i].length.clamp(4, 6),
              child: Semantics(
                selected: i == current,
                button: true,
                child: InkWell(
                  onTap: () => select(i),
                  child: Container(
                    height: 46,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: current == i ? blue : rule,
                          width: current == i ? 3 : 1,
                        ),
                      ),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        labels[i],
                        style: TextStyle(
                          fontSize: 14,
                          color: current == i ? blue : ink,
                          fontWeight: current == i
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

Widget _choice(
  String? label,
  String current,
  Map<String, String> choices,
  ValueChanged<String> select,
) {
  return InputDecorator(
    decoration: InputDecoration(
      isDense: true,
      labelText: label,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        isDense: true,
        isExpanded: true,
        value: choices.containsKey(current) ? current : null,
        hint: const Text('请选择'),
        style: const TextStyle(fontFamily: 'Roboto', color: ink, fontSize: 14),
        items: [
          for (final e in choices.entries)
            DropdownMenuItem(
              value: e.key,
              child: Text(e.value, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) {
          if (v != null) select(v);
        },
      ),
    ),
  );
}

class PluginCenter extends StatefulWidget {
  const PluginCenter({super.key});
  @override
  State<PluginCenter> createState() => _PluginCenterState();
}

class _PluginCenterState extends State<PluginCenter> {
  late final MarketController market;
  int tab = 0;
  final search = TextEditingController();
  String category = '', filter = '', sort = 'relevance';
  late final Timer _refresh;
  @override
  void initState() {
    super.initState();
    market = MarketController(context.read<AppState>().apiClient!)..start();
    _refresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.of(context)?.isCurrent != true ||
          tab == 4 ||
          market.running != null ||
          market.checking ||
          market.legacy) {
        return;
      }
      if (now - market.cache.checked >= 60) unawaited(market.load());
    });
  }

  @override
  void dispose() {
    _refresh.cancel();
    market.dispose();
    search.dispose();
    super.dispose();
  }

  void select(int index) => setState(() {
    tab = index;

    category = filter = '';
    search.clear();
    sort = 'relevance';
  });
  void details(Data p, {String? version}) async {
    final job = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => _Detail(market, str(p['ID']), version)),
    );
    if (mounted && job == true) select(3);
  }

  List<Data> visible() {
    final term = search.text.trim().toLowerCase();
    final list = market.items.where((p) {
      if (tab == 2 && p['Update'] != true) return false;
      if (category != '' && p['Category'] != category) return false;
      final installed = str(p['Current']).isNotEmpty;
      final matches = switch (filter) {
        'installed' => installed,
        'available' => !installed,
        'compatible' => str(p['Latest']).isNotEmpty,
        'official' => p['Publisher'] == 'xiaohei',
        'alert' => str(p['Warning']).isNotEmpty,
        _ => true,
      };
      return matches &&
          [
            p['Title'],
            p['Summary'],
            p['ID'],
            p['plugin_id'],
            p['Author'],
            p['Category'],
            categories[p['Category']],
            p['Keywords'],
          ].join(' ').toLowerCase().contains(term);
    }).toList();
    int relevance(Data p) =>
        (str(p['Title']).toLowerCase().contains(term) ? 2 : 0) +
        (str(p['ID']).toLowerCase().contains(term) ? 1 : 0);
    String recent(Data p) => str(rows(p['Versions']).lastOrNull?['Published']);
    if (sort != 'relevance' || term.isNotEmpty) {
      list.sort(
        (a, b) => switch (sort) {
          'rating' => score(
            market.comments(b),
          ).$1.compareTo(score(market.comments(a)).$1),
          'recent' => recent(b).compareTo(recent(a)),
          _ => relevance(b) - relevance(a),
        },
      );
    }
    return list;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: market,
    builder: (context, _) {
      final view = market.view;
      final count = market.items.where((p) => p['Update'] == true).length;
      final alert = market.items
          .where((p) => str(p['Warning']).isNotEmpty)
          .length;
      return Scaffold(
        appBar: AppBar(
          title: const Text('插件中心'),
          actions: [
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                disabledForegroundColor: Colors.white60,
              ),
              onPressed: market.loading || market.checking
                  ? null
                  : () => market.load(check: view.isNotEmpty),
              icon: const Icon(Icons.sync, size: 18),
              label: Text(
                market.checking
                    ? '正在检查'
                    : view.isEmpty
                    ? '刷新'
                    : '检查更新',
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (market.loading) const LinearProgressIndicator(minHeight: 2),
              if (!market.legacy)
                _tabs(
                  [
                    '插件市场',
                    '已安装',
                    '可用更新($count)',
                    market.remaining > 0 ? '任务(${market.remaining})' : '任务记录',
                    '源与信任',
                  ],
                  tab,
                  select,
                ),
              if (market.legacy) const Notice('当前主控或账号未开放插件市场，以下为已安装的插件。'),
              Expanded(
                child: market.legacy || tab == 1
                    ? PluginsSettingsScreen(
                        catalog: market.items,
                        revision: market.installedRevision,
                        onDetails: (p) => details(p),
                        onMarket: market.legacy ? null : () => select(0),
                        preventLaunch: view.isNotEmpty && market.expired,
                        onChanged: () => market.load(),
                      )
                    : view.isEmpty
                    ? Center(
                        child: market.loading
                            ? const Text('正在读取市场目录…')
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(market.error),
                                  TextButton(
                                    onPressed: market.load,
                                    child: const Text('重新加载'),
                                  ),
                                ],
                              ),
                      )
                    : _content(alert),
              ),
            ],
          ),
        ),
      );
    },
  );
  Widget _content(int alert) {
    final catalog = tab == 0 || tab == 2;
    final list = catalog ? visible() : market.jobs;
    final children = <Widget>[
      if (market.error != '')
        Notice(market.error, warning: true)
      else if (market.offline)
        const Notice('暂未取得最新目录，当前显示可信缓存。请检查源与信任设置。', warning: true),
      if (market.expired)
        const Notice('安全信息已过期，请检查更新后再安装或启动插件。', warning: true),
      if (market.progressError != '')
        Notice(market.progressError, warning: true),
      if (market.running != null && tab != 3)
        ListTile(
          tileColor: tint,
          title: Text(
            '任务 ${market.remaining} · ${market.running!['Plugin']} · ${market.running!['Phase']}',
            style: secondary,
          ),
          onTap: () => select(3),
          trailing: const Icon(Icons.chevron_right),
        ),
      if (catalog) ...[
        Panel(
          padding: _pad,
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${market.platform} · ${_date(market.view['LastCheck'])}',
                      style: caption,
                    ),
                  ),
                  Text('共 ${list.length} 个', style: caption),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  for (final e in const {'': '全部', ...categories}.entries)
                    Expanded(
                      flex: e.value.length,
                      child: InkWell(
                        onTap: () => setState(() => category = e.key),
                        child: Container(
                          alignment: Alignment.center,
                          height: 34,
                          color: category == e.key ? tint : null,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              e.value,
                              style: TextStyle(
                                color: category == e.key ? blue : ink,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索名称、作者、功能或 ID',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: search.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close, size: 17),
                          onPressed: () => setState(search.clear),
                        ),
                ),
              ),
              _gap,
              Row(
                children: [
                  Expanded(
                    child: _choice(null, filter, const {
                      '': '全部插件',
                      'installed': '已安装',
                      'available': '未安装',
                      'compatible': '兼容主控',
                      'official': '仅官方',
                      'alert': '需要处理',
                    }, (v) => setState(() => filter = v)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _choice(null, sort, const {
                      'relevance': '综合排序',
                      'rating': '按评分',
                      'recent': '最近发布',
                    }, (v) => setState(() => sort = v)),
                  ),
                ],
              ),
              if (alert > 0)
                TextButton(
                  onPressed: () {
                    select(0);
                    filter = 'alert';
                  },
                  child: Text(
                    '$alert 个插件需要处理，查看风险',
                    style: const TextStyle(color: danger),
                  ),
                ),
              if (market.reviewError) const Text('暂时无法加载评价', style: caption),
            ],
          ),
        ),
        if (list.isEmpty)
          Center(
            child: Text(
              tab == 2 && category == '' && search.text == '' && filter == ''
                  ? '暂无可用更新'
                  : '没有匹配的插件',
              style: secondary,
            ),
          ),
      ] else if (tab == 4)
        _Sources(market, key: ObjectKey(market.config))
      else if (list.isEmpty)
        const Center(child: Text('暂无安装任务', style: secondary)),
    ];
    return RefreshIndicator(
      onRefresh: market.load,
      child: ListView.separated(
        key: PageStorageKey('market-$tab'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: _pad,
        itemCount: children.length + (tab == 4 && !catalog ? 0 : list.length),
        separatorBuilder: (_, _) => _gap,
        itemBuilder: (_, i) {
          if (i < children.length) return children[i];
          final p = list[i - children.length];
          if (!catalog) return _Job(market, p, details);
          final ver = versionOf(p);
          final block = market.blocked(p, ver);
          return Panel(
            padding: _pad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(onTap: () => details(p), child: _Heading(p, market)),
                if (block.isNotEmpty &&
                    !market.queued(str(p['ID'])) &&
                    !market.expired)
                  Text(
                    block,
                    style: const TextStyle(color: amber, fontSize: 13),
                  ),
                _gap,
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: () => details(p),
                      child: const Text('查看详情'),
                    ),

                    FilledButton(
                      onPressed: block != '' || market.loading
                          ? null
                          : () async {
                              if (await _preview(context, market, p, ver) &&
                                  mounted) {
                                select(3);
                              }
                            },
                      child: Text(
                        str(p['Current']).isEmpty
                            ? '安装插件'
                            : p['Update'] == true
                            ? '升级'
                            : p['Current'] == ver
                            ? '重装'
                            : '切换版本',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.item, this.market);
  final Data item;
  final MarketController market;
  @override
  Widget build(BuildContext context) {
    final p = item;
    final (average, n) = score(market.comments(p));
    final current = str(p['Current']);
    final latest = str(p['Latest']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              color: tint,
              width: 46,
              height: 46,
              child: pluginIcon(item),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(str(p['Title']), style: titleStyle),
                  Wrap(
                    spacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(str(p['Author']), style: caption),
                      if (p['Publisher'] == 'xiaohei')
                        const Text(
                          '✓ 官方',
                          style: TextStyle(color: blue, fontSize: 12),
                        ),
                      Text(
                        categories[p['Category']] ?? str(p['Category']),
                        style: caption,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        _gap,
        Text(str(p['Summary']), style: secondary),
        _gap,
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (current.isNotEmpty)
              Tag('已安装 v$current', color: success)
            else
              const Tag('开源免费', color: success),
            if (latest != '' && latest != current) Tag('v$latest', color: blue),
            if (market.pref(p)['Locked'] == true)
              const Tag('已锁定', color: amber),

            Tag(
              n == 0 ? '暂无评分' : '${average.toStringAsFixed(1)} 分 · $n 人',
              color: muted,
            ),
          ],
        ),
        if (str(p['Warning']).isNotEmpty) ...[
          _gap,
          Notice(p['Warning'], warning: true),
        ],
      ],
    );
  }
}

// An incoming login or maintenance request may be above this dialog.
void _completeDialog(BuildContext context, Data response) {
  final route = ModalRoute.of<Data>(context);
  if (route == null || !route.isActive) return;
  if (route.isCurrent) {
    Navigator.pop(context, response);
  } else {
    Navigator.of(context).removeRoute(route, response);
  }
}
