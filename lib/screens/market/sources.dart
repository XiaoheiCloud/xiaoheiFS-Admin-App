part of 'market.dart';

Widget _policy(
  Data choice,
  Map<String, String> options,
  VoidCallback changed, {
  String label = '下载策略',
  bool global = false,
}) {
  final mode = str(choice['Mode']);
  return Column(
    children: [
      _choice(label, mode, {if (!global) '': '沿用偏好', ...modes}, (v) {
        choice['Mode'] = v;
        if (!needsSource(v)) choice['Source'] = '';
        changed();
      }),
      if (needsSource(mode)) ...[
        _gap,
        _choice('下载源', str(choice['Source']), options, (v) {
          choice['Source'] = v;
          changed();
        }),
      ],
    ],
  );
}

class _Preferences extends StatefulWidget {
  const _Preferences(
    this.market,
    this.item,
    this.version,
    this.options, {
    super.key,
  });
  final MarketController market;
  final Data item;
  final String version;
  final Map<String, String> options;
  @override
  State<_Preferences> createState() => _PreferencesState();
}

class _PreferencesState extends State<_Preferences> {
  late final Data pref = {...widget.market.pref(widget.item)};
  @override
  Widget build(BuildContext context) {
    final ver = widget.version;
    final cfg = widget.market.config;
    final valid =
        !needsSource(str(pref['Mode'])) ||
        widget.options.containsKey(pref['Source']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('锁定当前版本'),
          value: pref['Locked'] == true,
          onChanged: (v) => setState(() => pref['Locked'] = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('跳过 v$ver'),
          value: pref['Skip'] == ver,
          onChanged: (v) => setState(() => pref['Skip'] = v == true ? ver : ''),
        ),
        if (str(pref['Skip']) != '' && pref['Skip'] != ver)
          Text('已跳过 v${pref['Skip']}', style: caption),
        _gap,
        _policy(pref, widget.options, () => setState(() {})),
        _gap,
        FilledButton(
          onPressed: !valid || widget.market.loading
              ? null
              : () => _confirm(
                  context,
                  widget.market,
                  'settings',
                  '保存插件偏好',
                  {
                    'settings': {
                      ...cfg,
                      'Preferences': {
                        ...object(cfg['Preferences']),
                        str(widget.item['ID']): pref,
                      },
                    },
                  },
                  '更新「${widget.item['Title']}」的版本与下载偏好。',
                ),
          child: const Text('保存插件偏好'),
        ),
      ],
    );
  }
}

String? validateMirrors(Data config) {
  final ids = builtin.keys.toSet();
  final mirrors = rows(config['Mirrors']);
  if (mirrors.length > 12) return '最多可添加 12 个镜像';
  for (final m in mirrors) {
    final id = str(m['source_id']);
    if (!RegExp(r'^[a-z0-9_]{1,64}$').hasMatch(id) || !ids.add(id)) {
      return '镜像标识须唯一，仅支持 1 至 64 个小写字母、数字或下划线';
    }
    final uri = Uri.tryParse(str(m['url']));
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo != '' ||
        uri.port != 443 ||
        !RegExp(
          r'^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}$',
        ).hasMatch(uri.host) ||
        uri.host.endsWith('.local') ||
        uri.host.endsWith('.localhost')) {
      return '镜像须为公开 HTTPS 目录，不能包含账号、查询参数或片段';
    }
    if (m['priority'] is! int || m['priority'] < 0) return '请输入非负整数优先级';
  }
  final available = {...builtin, ...sources(mirrors)};
  for (final entry in {
    '全局设置': config,
    ...object(config['Preferences']),
  }.entries) {
    final p = object(entry.value);
    if (needsSource(str(p['Mode'])) && !available.containsKey(p['Source'])) {
      return '请先为 ${entry.key} 选择可用下载源';
    }
  }
  return null;
}

class _Sources extends StatefulWidget {
  const _Sources(this.market, {super.key});
  final MarketController market;
  @override
  State<_Sources> createState() => _SourcesState();
}

class _SourcesState extends State<_Sources> {
  MarketController get market => widget.market;
  late final Data original = market.config;
  late final Data config = {
    ...original,
    'Mirrors': [
      for (final m in rows(original['Mirrors'])) {...m},
    ],
  };
  List<Data> get mirrors => config['Mirrors'];
  void change() => setState(() {});
  Future<void> save() async {
    final error = validateMirrors(config);
    if (error != null) {
      _message(context, error);
      return;
    }
    final removing =
        original['AllowLocal'] == true && config['AllowLocal'] != true;
    await _confirm(
      context,
      market,
      'settings',
      '保存设置',
      {'settings': config},
      removing ? '关闭本地授权会清除全部已授权文件，请确认。' : '将更新主控的插件渠道、下载源与本地信任设置。',
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = market.view;
    final allowed = market.config['AllowLocal'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          title: '源与信任',
          child: Column(
            children: [
              _choice(
                '市场索引',
                str(config['Index']),
                const {'auto': '自动选择', ...builtin},
                (s) => setState(() => config['Index'] = s),
              ),
              _gap,
              _choice(
                '插件渠道',
                str(config['Channel']),
                const {'release': '正式版', 'beta': '含 Beta'},
                (s) => setState(() => config['Channel'] = s),
              ),
              _gap,
              _policy(
                config,
                {...builtin, ...sources(mirrors)},
                change,
                global: true,
              ),
              _gap,
              _choice(
                '保留备份数',
                str(config['Keep']),
                {for (int n = 1; n <= 10; n++) '$n': '$n 份'},
                (s) => setState(() => config['Keep'] = int.parse(s)),
              ),
              _gap,
              const Text('下载顺序优先采用本次选择，其次是插件偏好，最后是全局策略。', style: secondary),
            ],
          ),
        ),
        _gap,
        Panel(
          title: '自定义 HTTPS 镜像',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('填写公开的 HTTPS 目录，优先级数值小的先用。', style: secondary),
              for (final m in mirrors)
                Column(
                  key: ObjectKey(m),
                  children: [
                    _gap,
                    TextFormField(
                      initialValue: str(m['source_id']),
                      decoration: const InputDecoration(
                        labelText: '镜像标识，如 mirror_1',
                      ),
                      onChanged: (s) =>
                          setState(() => m['source_id'] = s.trim()),
                    ),
                    _gap,
                    TextFormField(
                      initialValue: str(m['url']),
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'https://镜像域名/目录',
                      ),
                      onChanged: (s) => m['url'] = s.trim(),
                    ),
                    _gap,
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            initialValue: str(m['priority']),
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            decoration: const InputDecoration(labelText: '优先级'),
                            onChanged: (s) => m['priority'] = int.tryParse(s),
                          ),
                        ),
                        Switch(
                          value: m['enabled'] == true,
                          onChanged: (b) => setState(() => m['enabled'] = b),
                        ),
                        IconButton(
                          tooltip: '移除',
                          onPressed: () => setState(() => mirrors.remove(m)),
                          icon: const Icon(Icons.delete_outline, color: danger),
                        ),
                      ],
                    ),
                    const Divider(),
                  ],
                ),
              TextButton.icon(
                onPressed: mirrors.length >= 12
                    ? null
                    : () => setState(
                        () => mirrors.add({
                          'source_id': '',
                          'url': '',
                          'enabled': true,
                          'priority': 10,
                        }),
                      ),
                icon: const Icon(Icons.add),
                label: const Text('添加镜像'),
              ),
            ],
          ),
        ),
        _gap,
        Panel(
          title: '本地插件',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('允许逐个授权未签名插件'),
                value: config['AllowLocal'] == true,
                onChanged: (b) => setState(() => config['AllowLocal'] = b),
              ),
              const Notice('先保存开关，再按文件摘要单独授权。关闭后将清除全部本地授权。', warning: true),
              _gap,
              FilledButton(
                onPressed: market.loading ? null : save,
                child: const Text('保存设置'),
              ),
              for (final l in rows(v['Local'])) ...[
                const Divider(),
                Text('${l['ID']} · v${l['Version']}', style: titleStyle),
                InfoLine('文件摘要', str(l['Hash']), copy: true),
                OutlinedButton(
                  onPressed:
                      !allowed ||
                          config['AllowLocal'] != true ||
                          l['Status'] != 'unsigned' ||
                          str(l['Hash']).length != 64
                      ? null
                      : () => _confirm(context, market, 'trust', '授权未签名插件', {
                          'id': l['ID'],
                          'hash': l['Hash'],
                        }, str(l['ID'])),
                  child: Text(l['Status'] == 'approved' ? '已授权' : '核对风险'),
                ),
              ],
            ],
          ),
        ),
        _gap,
        Panel(
          title: '同步状态',
          child: Column(
            children: [
              const Text(
                '主控每 6 小时检查版本，每 15 分钟核对撤销信息。更新需手动安装。',
                style: secondary,
              ),
              _gap,
              InfoLine('当前主控', str(v['Host'])),
              InfoLine('平台', market.platform),
              InfoLine('目录序号', str(v['Sequence'])),
              InfoLine('撤销序号', str(v['Security'])),
              InfoLine('上次检查', _date(v['LastCheck'])),
              InfoLine('有效期至', _date(v['Expires'])),
              for (final n in rows(v['Network']))
                InfoLine(
                  str(n['Source']),
                  str(n['Error']) != ''
                      ? str(n['Error'])
                      : '连接正常 · ${n['Latency']} ms',
                ),
            ],
          ),
        ),
      ],
    );
  }
}
