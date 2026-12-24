part of 'market.dart';

const _systemBase = '/admin/api/v1/system-update';
const _states = {
  'preparing': '准备更新',
  'download': '正在下载',
  'verify': '正在校验签名',
  'extract': '正在解压',
  'backup': '备份并替换程序',
  'restarting': '正在重启',
  'restoring': '正在恢复旧版',
  'restored': '已恢复旧版',
  'success': '成功',
  'failed': '失败',
};
const _origins = {'auto': '自动（优先腾讯 CNB）', ...builtin};

String _time(dynamic value) {
  final date = DateTime.tryParse(str(value));
  if (date == null || date.year < 2) return '暂无';
  return date.toLocal().toString().substring(0, 16);
}

class SystemUpdateLink extends StatefulWidget {
  const SystemUpdateLink({super.key});
  @override
  State<SystemUpdateLink> createState() => _SystemUpdateLinkState();
}

class _SystemUpdateLinkState extends State<SystemUpdateLink> {
  String badge = '';
  @override
  void initState() {
    super.initState();
    _status();
  }

  Future<void> _status() async {
    final api = context.read<AppState>().apiClient;
    if (api == null) return;
    try {
      final data = await api.getJson('$_systemBase/status');
      if (!mounted) return;
      setState(
        () => badge = data['Running'] == true
            ? '更新中'
            : data['Available'] == true
            ? '有新版本'
            : str(data['Current']),
      );
    } catch (_) {
      // Older versions and restricted accounts can still open the page for details.
      if (mounted && badge.isNotEmpty) setState(() => badge = '');
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.system_update_alt, size: 20),
    title: const Text('系统更新'),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (badge.isNotEmpty)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * .35,
            ),
            child: Tag(badge, color: badge.startsWith('v') ? muted : blue),
          ),
        const Icon(Icons.chevron_right, size: 18),
      ],
    ),
    onTap: () async {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const SystemUpdateScreen()),
      );
      if (mounted) _status();
    },
  );
}

class SystemUpdateScreen extends StatefulWidget {
  const SystemUpdateScreen({super.key});
  @override
  State<SystemUpdateScreen> createState() => _SystemUpdateState();
}

class _SystemUpdateState extends State<SystemUpdateScreen> {
  late final ApiClient api;
  late final AppLifecycleListener lifecycle;
  Timer? timer;
  Data view = {}, options = {};
  bool busy = false, active = true, editing = false, waiting = false;
  String error = '';
  Data get job => object(view['Job']);
  bool get running =>
      view['Checking'] == true ||
      view['Running'] == true ||
      job['State'] == 'restarting';
  bool get locked => busy || waiting || running || error.isNotEmpty;
  @override
  void initState() {
    super.initState();
    api = context.read<AppState>().apiClient!;
    lifecycle = AppLifecycleListener(
      onPause: () {
        active = false;
        timer?.cancel();
      },
      onResume: () {
        active = true;
        refresh();
      },
    );
    refresh();
  }

  @override
  void dispose() {
    timer?.cancel();
    lifecycle.dispose();
    super.dispose();
  }

  void accept(Data snapshot, {bool saved = false}) {
    if (str(snapshot['Current']).isEmpty || snapshot['Settings'] is! Data) {
      throw const FormatException('未能获取主控版本信息。');
    }
    view = snapshot;
    if (saved) editing = false;
    if (!editing) options = {...object(snapshot['Settings'])};
    waiting = false;
    error = '';
  }

  void schedule() {
    timer?.cancel();
    if (active && mounted) {
      timer = Timer(
        Duration(
          milliseconds: waiting
              ? 2400
              : running
              ? 1500
              : 60000,
        ),
        refresh,
      );
    }
  }

  Future<void> refresh({bool check = false}) async {
    if (!mounted || busy || !active) return;
    timer?.cancel();
    setState(() => busy = true);
    try {
      final response = check
          ? await api
                .postJson('$_systemBase/check', body: {'action': 'check'})
                .timeout(const Duration(seconds: 30))
          : await api.getJson('$_systemBase/status');
      if (mounted) accept(response);
    } catch (e) {
      if (!mounted) return;
      if (e is ApiException && [401, 403, 404].contains(e.status)) {
        view = {};
        options = {};
        editing = false;
        waiting = false;
        error = e.status == 404 ? '此主控未提供系统更新接口。' : '仅主管理员可以管理系统更新。';
      } else {
        waiting = view['Running'] == true || job['State'] == 'restarting';
        error = waiting ? '正在等待主控恢复，将自动重连。请勿重复更新。' : reason(e);
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        schedule();
      }
    }
  }

  Future<void> action(
    String action, {
    String tag = '',
    String backup = '',
  }) async {
    if (locked) return;
    final settings = action == 'settings';
    final title = settings
        ? '保存更新设置'
        : action == 'install'
        ? '主控更新至 $tag'
        : '主控回滚至 $tag';
    final desc = settings
        ? '${_origins[options['source']]} · ${options['channel']} · ${options['auto'] == true ? '自动检查' : '手动检查'}'
        : '更新期间服务将短暂中断。请先备份数据库，确认迁移兼容。回滚只恢复主控程序和内置前端，不会还原数据库。';
    timer?.cancel();
    setState(() => busy = true);
    final result = await showDialog<Data>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _Approval(
        null,
        action,
        title,
        settings
            ? {
                'settings': {...options},
              }
            : {'tag': tag, if (backup != '') 'backup': backup},
        desc,
        systemApi: api,
      ),
    );
    if (!mounted) return;
    busy = false;
    if (result == null) {
      await refresh();
      return;
    }
    try {
      accept(result, saved: settings);
      _message(context, settings ? '更新设置已保存' : '请求已受理，请查看主控更新进度。');
    } catch (_) {
      await refresh();
      return;
    }
    setState(() {});
    schedule();
  }

  void edit(String key, dynamic value) => setState(() {
    editing = true;
    options[key] = value;
  });

  @override
  Widget build(BuildContext context) {
    final latest = object(view['Latest']);
    final tag = str(latest['Tag']);
    final origins = (latest['Sources'] as List? ?? [])
        .map((s) => _origins[s] ?? str(s))
        .join(' / ');
    final blocked = str(view['Blocked']);
    final total = number(view['Total']);
    final history = rows(view['History']);
    final backups = rows(view['Rollbacks']).map((j) => j['ID']).toSet();
    return Scaffold(
      appBar: AppBar(
        title: const Text('系统更新'),
        actions: [
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white54,
            ),
            onPressed: locked || view.isEmpty
                ? null
                : () => refresh(check: true),
            icon: const Icon(Icons.sync, size: 17),
            label: const Text('检查更新'),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: _pad,
            children: [
              if (view.isEmpty && busy) const LinearProgressIndicator(),
              if (error != '') ...[
                Notice(error, warning: !waiting),
                if (!waiting)
                  TextButton(
                    onPressed: busy ? null : refresh,
                    child: const Text('重新获取'),
                  ),
                _gap,
              ],
              if (view.isNotEmpty) ...[
                Panel(
                  title: '主控版本',
                  action: Tag(
                    object(view['Settings'])['channel'] == 'beta'
                        ? 'Beta 测试版'
                        : '正式版',
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        color: tint,
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('当前版本', style: secondary),
                            const SizedBox(height: 4),
                            Text(
                              str(view['Current']),
                              style: const TextStyle(
                                fontSize: 22,
                                color: blue,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${view['OS']} / ${view['Arch']}',
                              style: secondary,
                            ),
                          ],
                        ),
                      ),
                      _gap,
                      InfoLine('最新版本', tag),
                      InfoLine('发布时间', _time(latest['Published'])),
                      InfoLine(
                        '安装包',
                        number(latest['Size']) > 0 ? _size(latest['Size']) : '',
                      ),
                      InfoLine('下载源', origins),
                      if (blocked != '') Notice(blocked, warning: true),
                      if (str(view['Hint']) != '') Notice(view['Hint']),
                      if (view['Checking'] == true) const Notice('正在检查新版本…'),
                      if (job.isNotEmpty &&
                          (running || str(job['Error']) != '')) ...[
                        Text(
                          '${_states[job['State']] ?? job['State']} · ${job['To']}',
                          style: secondary,
                        ),
                        if (job['State'] == 'download' && total > 0)
                          LinearProgressIndicator(
                            value: (number(view['Received']) / total).clamp(
                              0.0,
                              1.0,
                            ),
                          ),
                        if (str(job['Error']) != '')
                          Notice(job['Error'], warning: true),
                      ],
                      _gap,
                      FilledButton(
                        onPressed:
                            locked ||
                                blocked != '' ||
                                tag == '' ||
                                origins == '' ||
                                view['Available'] != true
                            ? null
                            : () => action('install', tag: tag),
                        child: Text(
                          running
                              ? (view['Checking'] == true ? '检查中…' : '更新进行中')
                              : view['Available'] == true
                              ? '立即更新'
                              : '暂无可用更新',
                        ),
                      ),
                    ],
                  ),
                ),
                _gap,
                Panel(
                  title: '更新设置',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _choice(
                        '更新源',
                        str(options['source']),
                        _origins,
                        (v) => edit('source', v),
                      ),
                      _gap,
                      _choice('更新渠道', str(options['channel']), const {
                        'release': '正式版',
                        'beta': 'Beta 测试版',
                      }, (v) => edit('channel', v)),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('自动检查'),
                        subtitle: const Text(
                          '启动时及每 6 小时检查，不自动安装。',
                          style: caption,
                        ),
                        value: options['auto'] == true,
                        onChanged: (v) => edit('auto', v),
                      ),
                      InfoLine('上次检查', _time(view['Checked'])),
                      for (final s in rows(view['Sources']))
                        InfoLine(
                          _origins[s['Name']] ?? str(s['Name']),
                          s['OK'] == true
                              ? '连接正常 · ${s['Millis']} ms'
                              : str(s['Error']),
                        ),
                      _gap,
                      OutlinedButton(
                        onPressed: locked || !editing
                            ? null
                            : () => action('settings'),
                        child: const Text('保存设置'),
                      ),
                    ],
                  ),
                ),
                _gap,
                Panel(
                  title: '更新日志',
                  child: _Readme(
                    str(latest['Notes']).isEmpty
                        ? '暂无更新日志'
                        : str(latest['Notes']),
                  ),
                ),
                _gap,
                Panel(
                  title: '更新历史',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (history.isEmpty)
                        const Text('暂无更新记录', style: secondary),
                      for (final (i, h) in history.indexed) ...[
                        if (i > 0) const Divider(height: 24),
                        Text(
                          '${h['Rollback'] == true ? '回滚' : '更新'} · ${h['From']} → ${h['To']}',
                        ),
                        Text(
                          '${_time(h['Started'])} · 管理员 #${h['Admin']} · ${_states[h['State']] ?? h['State']}',
                          style: caption,
                        ),
                        if (str(h['Error']) != '')
                          Notice(h['Error'], warning: true),
                        if (backups.contains(h['ID']) &&
                            str(h['ID']) != '' &&
                            str(h['From']) != '')
                          OutlinedButton(
                            onPressed: locked || blocked != ''
                                ? null
                                : () => action(
                                    'rollback',
                                    tag: h['From'],
                                    backup: h['ID'],
                                  ),
                            child: Text('回滚至 ${h['From']}'),
                          ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
