import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../widgets/console.dart';
import '../services/probe_api.dart';
import '../services/sse_client.dart';

class ProbeDetailScreen extends StatefulWidget {
  const ProbeDetailScreen({super.key, required this.probeId});

  final int probeId;

  @override
  State<ProbeDetailScreen> createState() => _ProbeDetailScreenState();
}

class _ProbeDetailScreenState extends State<ProbeDetailScreen> {
  ProbeApi? _api;
  bool _loading = false;
  String _error = '';
  ProbeNode? _probe;
  ProbeSla? _sla;
  DateTime? _lastRefreshAt;
  Timer? _refreshTimer;
  bool _refreshInFlight = false;
  bool? _online;
  bool _slaFailed = false, _slaBusy = false;
  DateTime? _lastSlaCheck;

  final TextEditingController _keywordCtl = TextEditingController();
  final ScrollController _logScrollCtl = ScrollController();
  String _logSource = 'file:logs';
  int _logLines = 300;
  bool _logFollow = true;
  bool _autoScroll = true;
  bool _logLoading = false;
  bool _logRunning = false;
  final List<String> _logRows = [];
  SseConnection? _logConn;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = context.read<AppState>().apiClient;
    if (_api == null && client != null) {
      _api = ProbeApi(client);
      _refreshAll();
      _refreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (mounted &&
            ModalRoute.isCurrentOf(context) == true &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed) {
          _refreshAll();
        }
      });
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _logConn?.close();
    _portCtl.dispose();
    _keywordCtl.dispose();
    _logScrollCtl.dispose();
    super.dispose();
  }

  Future<void> _refreshAll({bool forceSnapshot = false}) async {
    if (_api == null || _refreshInFlight) return;
    _refreshInFlight = true;
    final stamp = DateTime.now();
    if (forceSnapshot || _probe == null) setState(() => _loading = true);
    if (forceSnapshot ||
        _lastSlaCheck == null ||
        stamp.difference(_lastSlaCheck!).inMinutes >= 1) {
      unawaited(_refreshSla(stamp));
    }
    try {
      final result = await _api!.getProbeDetail(
        widget.probeId,
        refreshSnapshot: forceSnapshot,
        timestamp: stamp.millisecondsSinceEpoch,
      );
      if (!mounted) return;
      if (result.probe == null) throw const FormatException();
      setState(() {
        _probe = result.probe;
        _online = result.online;
        _lastRefreshAt = DateTime.now();
        _error = '';
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _probe == null ? '暂时无法获取探针信息' : '刷新失败，当前显示上次快照',
        );
      }
    } finally {
      _refreshInFlight = false;
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _refreshSla(DateTime stamp) async {
    if (_slaBusy) return;
    _slaBusy = true;
    _lastSlaCheck = stamp;
    try {
      final result = await _api!.getProbeSla(
        widget.probeId,
        days: 7,
        timestamp: stamp.millisecondsSinceEpoch,
      );
      if (mounted) {
        setState(() {
          _slaFailed = result == null;
          if (result != null) _sla = result;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _slaFailed = true);
    } finally {
      _slaBusy = false;
    }
  }

  Future<void> _startLog() async {
    if (_api == null || _probe == null) return;
    _stopLog();
    setState(() {
      _logLoading = true;
      _logRows.clear();
    });

    try {
      final session = await _api!.createLogSession(
        widget.probeId,
        source: _logSource,
        keyword: _keywordCtl.text.trim(),
        lines: _logLines,
        follow: _logFollow,
      );
      if (!mounted) return;
      if (session.streamPath.isEmpty) {
        throw Exception('未返回日志流地址');
      }

      final appState = context.read<AppState>();
      final auth = appState.session?.token?.isNotEmpty == true
          ? appState.session!.token!
          : (appState.session?.apiKey ?? '');
      final headers = <String, String>{
        if (auth.isNotEmpty) 'Authorization': 'Bearer $auth',
      };
      final url = _toAbsoluteUrl(
        appState.session?.apiUrl ?? '',
        session.streamPath,
      );

      if (Uri.parse(url).origin != Uri.parse(appState.session!.apiUrl).origin) {
        throw const FormatException('日志地址与主控不匹配');
      }
      _logConn = SseClient.connect(
        url,
        headers: headers,
        onMessage: _onLogMessage,
        onError: (error) {
          if (!mounted) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('日志连接中断，请重试')));
          setState(() {
            _logRunning = false;
            _logLoading = false;
          });
        },
        onDone: () {
          if (!mounted) return;
          setState(() {
            _logRunning = false;
            _logLoading = false;
          });
        },
      );

      if (!mounted) return;
      setState(() {
        _logRunning = true;
        _logLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _logRunning = false;
        _logLoading = false;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('启动日志失败: $e')));
    }
  }

  void _onLogMessage(SseEvent event) {
    if (!mounted) return;
    final raw = event.data;
    if (raw.isEmpty) return;

    try {
      final parsed = jsonDecode(raw);
      if (parsed is Map<String, dynamic>) {
        final type = (parsed['type'] ?? '').toString();
        if (type == 'log_chunk' && parsed['data'] != null) {
          _appendLog(parsed['data'].toString());
          return;
        }
        if (type == 'log_end') {
          setState(() => _logRunning = false);
          return;
        }
      }
    } catch (_) {}

    _appendLog(raw);
  }

  void _appendLog(String text) {
    final normalized = _normalizeDotNetDate(text);
    final lines = normalized.replaceAll('\r\n', '\n').split('\n');
    setState(() {
      _logRows.addAll(lines);
      if (_logRows.length > 4000) {
        _logRows.removeRange(0, _logRows.length - 4000);
      }
    });
    if (_autoScroll) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_logScrollCtl.hasClients) return;
        _logScrollCtl.jumpTo(_logScrollCtl.position.maxScrollExtent);
      });
    }
  }

  void _stopLog() {
    _logConn?.close();
    _logConn = null;
    if (mounted) {
      setState(() {
        _logRunning = false;
        _logLoading = false;
      });
    }
  }

  String _toAbsoluteUrl(String baseUrl, String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final p = path.startsWith('/') ? path : '/$path';
    return '$base$p';
  }

  static const _gap = SizedBox(height: 12);
  String _portSearch = '';
  bool _listeningOnly = false;
  final _portCtl = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final p = _probe;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          p != null && p.name.isNotEmpty ? p.name : '探针详情',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: '刷新快照',
            onPressed: _loading ? null : () => _refreshAll(forceSnapshot: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: p == null
            ? Center(
                child: _loading
                    ? const CircularProgressIndicator()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _error.isEmpty ? '暂无探针信息' : _error,
                            style: secondary,
                          ),
                          TextButton(
                            onPressed: _refreshAll,
                            child: const Text('重新加载'),
                          ),
                        ],
                      ),
              )
            : DefaultTabController(
                length: 4,
                child: Column(
                  children: [
                    const Material(
                      color: Colors.white,
                      child: TabBar(
                        labelPadding: EdgeInsets.symmetric(horizontal: 4),
                        indicatorSize: TabBarIndicatorSize.tab,
                        dividerColor: rule,
                        indicatorColor: blue,
                        labelColor: blue,
                        unselectedLabelColor: muted,
                        tabs: [
                          Tab(text: '概览'),
                          Tab(text: '系统'),
                          Tab(text: '端口'),
                          Tab(text: '日志'),
                        ],
                      ),
                    ),
                    if (_error.isNotEmpty) Notice(_error, warning: true),
                    Expanded(
                      child: TabBarView(
                        children: [
                          _scroll('summary', _summary(p)),
                          _scroll('system', _systemPage(p)),
                          _portsPage(p.snapshot.ports),
                          _logsPage(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _scroll(String name, List<Widget> children) => RefreshIndicator(
    onRefresh: () => _refreshAll(forceSnapshot: true),
    child: ListView(
      key: PageStorageKey('probe-$name'),
      padding: const EdgeInsets.all(12),
      physics: const AlwaysScrollableScrollPhysics(),
      children: children,
    ),
  );

  Widget _stat(String label, String value) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: secondary),
        const SizedBox(height: 5),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 21,
              color: ink,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );

  List<Widget> _summary(ProbeNode p) {
    final s = p.snapshot;
    final sys = s.system;
    final online = _online ?? (p.status == 'online');
    final last = _lastRefreshAt;
    final sla = _sla;
    return [
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.dns_outlined,
                  color: online ? blue : muted,
                  size: 21,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _str(sys['hostname'] ?? p.agentId),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle,
                  ),
                ),
                const SizedBox(width: 8),
                Tag(online ? '在线' : '离线', color: online ? success : muted),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '探针 #${p.id}  ·  ${_str(sys['platform'] ?? p.osType)}',
              style: secondary,
            ),
            const Divider(height: 26),
            Row(
              children: [
                _stat(
                  '系统运行时长',
                  _formatUptime(sys['uptime'] ?? sys['uptime_seconds']),
                ),
                const SizedBox(width: 12),
                _stat(
                  '近 7 天在线率',
                  sla == null
                      ? '—'
                      : '${sla.uptimePercent.toStringAsFixed(2)}%',
                ),
              ],
            ),
            if (_slaFailed) ...[
              const SizedBox(height: 6),
              Text(sla == null ? '暂时无法获取在线率' : '在线率为上次成功获取的数据', style: caption),
            ],
          ],
        ),
      ),
      _gap,
      Panel(
        title: '资源使用',
        action: last == null
            ? null
            : Text(
                '更新于 ${_pad2(last.hour)}:${_pad2(last.minute)}:${_pad2(last.second)}',
                style: caption,
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _usage(
              'CPU',
              s.cpu['usage_percent'] ?? s.raw['cpu_usage_percent'],
              detail: s.cpu['cores'] == null ? '' : '${s.cpu['cores']} 核',
            ),
            _gap,
            _usage(
              '内存',
              s.memory['usage_percent'] ?? s.raw['mem_usage_percent'],
              data: s.memory,
            ),
            for (final d in s.disks) ...[
              _gap,
              _usage(
                '磁盘 ${_str(d['mount'])}',
                d['usage_percent'],
                data: d,
                detail: _str(d['fs']),
              ),
            ],
            if (s.disks.isEmpty) ...[
              _gap,
              const Text('暂无磁盘数据', style: secondary),
            ],
          ],
        ),
      ),
      _gap,
      Panel(
        title: '状态记录',
        child: Column(
          children: [
            InfoLine('最后心跳', _formatDateTime(p.lastHeartbeatAt)),
            InfoLine('最后快照', _formatDateTime(p.lastSnapshotAt)),
            if (sla != null)
              InfoLine('7 天在线', _formatUptime(sla.onlineSeconds)),
          ],
        ),
      ),
    ];
  }

  Widget _usage(
    String name,
    dynamic value, {
    Map<String, dynamic>? data,
    String detail = '',
  }) {
    final used = data?['used'], total = data?['total'];
    final fraction =
        double.tryParse('$value') ??
        (used != null && _num(total) > 0
            ? _num(used) * 100 / _num(total)
            : null);
    final valid = fraction != null && fraction.isFinite && fraction >= 0;
    final color = !valid
        ? muted
        : fraction >= 90
        ? danger
        : fraction >= 75
        ? amber
        : blue;
    final note = [
      if (detail.isNotEmpty && detail != '-') detail,
      if (total != null)
        '${used == null ? '—' : _formatBytes(used)} / ${_formatBytes(total)}',
    ].join('  ·  ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                name,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              valid ? '${fraction.toStringAsFixed(1)}%' : '暂无数据',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: color,
                fontSize: 14,
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        LinearProgressIndicator(
          minHeight: 6,
          backgroundColor: rule,
          color: color,
          value: valid ? (fraction / 100).clamp(0.0, 1.0) : 0,
        ),
        if (note.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(note, style: caption),
        ],
      ],
    );
  }

  List<Widget> _systemPage(ProbeNode p) {
    final s = p.snapshot, sys = s.system;
    return [
      Panel(
        title: '系统信息',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InfoLine('主机名', _str(sys['hostname'])),
            InfoLine('系统平台', _str(sys['platform'])),
            InfoLine('内核版本', _str(sys['kernel'] ?? sys['kernel_version'])),
            InfoLine('系统类型', p.osType),
            const Divider(height: 18),
            InfoLine('处理器', _str(s.cpu['model'])),
            InfoLine('核心数', _str(s.cpu['cores'])),
            InfoLine(
              '内存总量',
              s.memory['total'] == null ? '—' : _formatBytes(s.memory['total']),
            ),
          ],
        ),
      ),
      _gap,
      Panel(
        title: '探针信息',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InfoLine('探针 ID', '${p.id}', copy: true),
            InfoLine('Agent ID', p.agentId, copy: p.agentId.isNotEmpty),
            InfoLine('创建时间', _formatDateTime(p.createdAt)),
            if (p.tags.isNotEmpty) ...[
              _gap,
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final tag in p.tags) Tag(tag)],
              ),
            ],
          ],
        ),
      ),
    ];
  }

  Widget _portsPage(List<Map<String, dynamic>> ports) {
    final filtered = ports
        .where(
          (r) =>
              (!_listeningOnly || r['listen'] == true) &&
              '${r['port']} ${r['proto']} ${r['process_name']}'
                  .toLowerCase()
                  .contains(_portSearch.trim().toLowerCase()),
        )
        .toList();
    return RefreshIndicator(
      onRefresh: () => _refreshAll(forceSnapshot: true),
      child: ListView.builder(
        key: const PageStorageKey('probe-ports'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(12),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: 1 + math.max(1, filtered.length),
        itemBuilder: (_, index) {
          if (index == 0) {
            return Panel(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Column(
                children: [
                  TextField(
                    controller: _portCtl,
                    onChanged: (v) => setState(() => _portSearch = v),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '端口、协议或进程',
                      prefixIcon: const Icon(Icons.search, size: 19),
                      suffixIcon: _portSearch.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清空搜索',
                              icon: const Icon(Icons.close, size: 17),
                              onPressed: () {
                                _portCtl.clear();
                                setState(() => _portSearch = '');
                              },
                            ),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text('共 ${filtered.length} 条', style: secondary),
                      ),
                      const Text('仅看监听', style: secondary),
                      Switch(
                        value: _listeningOnly,
                        onChanged: (v) => setState(() => _listeningOnly = v),
                      ),
                    ],
                  ),
                ],
              ),
            );
          }
          if (filtered.isEmpty) {
            return Panel(
              child: Center(
                child: Text(
                  ports.isEmpty ? '暂无端口数据' : '没有匹配的端口',
                  style: secondary,
                ),
              ),
            );
          }
          final r = filtered[index - 1];
          final listening = r['listen'] == true;
          return Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 65,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_str(r['port']), style: titleStyle),
                            Text(
                              _str(r['proto']).toUpperCase(),
                              style: caption,
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Text(
                          _str(r['process_name']),
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Tag(
                        listening ? '监听中' : '未监听',
                        color: listening ? success : muted,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  static const _sources = <String, String>{
    'file:logs': '文件日志（logs）',
    'journal:system': 'Linux Journal (system)',
    'journal:pveproxy': 'Linux Journal (pveproxy)',
    'eventlog:System:important': 'Windows 系统关键日志',
    'eventlog:System:full': 'Windows 系统全部日志',
    'eventlog:System:power': 'Windows 开关机与崩溃',
    'eventlog:Application:important': 'Windows 应用关键日志',
    'eventlog:Hyper-V-Worker:important': 'Windows Hyper-V 关键日志',
  };

  Future<void> _configureLog() async {
    var source = _logSource,
        lines = _logLines,
        follow = _logFollow,
        auto = _autoScroll,
        keyword = _keywordCtl.text;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            16,
            18,
            16,
            16 + MediaQuery.viewInsetsOf(ctx).bottom,
          ),
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('日志设置', style: titleStyle),
                const SizedBox(height: 22),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: source,
                  decoration: const InputDecoration(labelText: '日志来源'),
                  items: [
                    for (final e in _sources.entries)
                      DropdownMenuItem(
                        value: e.key,
                        child: Text(e.value, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => update(() => source = v ?? source),
                ),
                _gap,
                DropdownButtonFormField<int>(
                  initialValue: lines,
                  decoration: const InputDecoration(labelText: '读取行数'),
                  items: [
                    for (final n in [50, 100, 300, 500, 1000, 2000])
                      DropdownMenuItem(value: n, child: Text('$n 行')),
                  ],
                  onChanged: (v) => update(() => lines = v ?? lines),
                ),
                _gap,
                TextFormField(
                  initialValue: keyword,
                  decoration: const InputDecoration(
                    labelText: '关键字过滤',
                    prefixIcon: Icon(Icons.search, size: 18),
                  ),
                  onChanged: (v) => keyword = v,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: follow,
                  title: const Text('持续跟随'),
                  onChanged: (v) => update(() => follow = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: auto,
                  title: const Text('自动滚动'),
                  onChanged: (v) => update(() => auto = v),
                ),
                _gap,
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('取消'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(_logRunning ? '应用并重连' : '应用'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (saved != true || !mounted) return;
    setState(() {
      _logSource = source;
      _logLines = lines;
      _logFollow = follow;
      _autoScroll = auto;
      _keywordCtl.text = keyword.trim();
    });
    if (_logRunning) await _startLog();
  }

  Widget _logsPage() => Column(
    children: [
      Panel(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _sources[_logSource]!,
                    style: titleStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton.icon(
                  onPressed: _logLoading ? null : _configureLog,
                  icon: const Icon(Icons.tune, size: 17),
                  label: const Text('日志设置'),
                ),
              ],
            ),
            Text(
              [
                '最近 $_logLines 行',
                _logFollow ? '持续跟随' : '单次读取',
                if (_keywordCtl.text.isNotEmpty) '筛选 ${_keywordCtl.text}',
              ].join(' · '),
              style: secondary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            _gap,
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: _logLoading
                        ? null
                        : _logRunning
                        ? _stopLog
                        : _startLog,
                    child: Text(
                      _logLoading
                          ? '连接中…'
                          : _logRunning
                          ? '停止读取'
                          : '开始读取',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: _logRows.isEmpty
                      ? null
                      : () => setState(_logRows.clear),
                  child: const Text('清空'),
                ),
              ],
            ),
          ],
        ),
      ),
      Expanded(
        child: ColoredBox(
          color: const Color(0xff161c27),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 8,
                      color: _logRunning
                          ? const Color(0xff35d991)
                          : Colors.white38,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _logRunning ? '读取中' : '未连接',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${_logRows.length} 行',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _logRows.isEmpty
                    ? const Center(
                        child: Text(
                          '暂无日志输出',
                          style: TextStyle(color: Colors.white54),
                        ),
                      )
                    : ListView.builder(
                        controller: _logScrollCtl,
                        itemCount: _logRows.length,
                        padding: const EdgeInsets.only(bottom: 16),
                        itemBuilder: (ctx, i) {
                          final line = _logRows[i];
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 2,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 38,
                                  child: Text(
                                    '${i + 1}',
                                    style: const TextStyle(
                                      color: Colors.white38,
                                      fontSize: 12,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    line,
                                    style: TextStyle(
                                      color: _logColor(line),
                                      height: 1.45,
                                      fontSize: 12,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Color _logColor(String line) {
    final s = line.toLowerCase();
    if (s.contains('[error]') ||
        s.contains('[critical]') ||
        s.contains('[fail]')) {
      return const Color(0xFFF87171);
    }
    if (s.contains('[warning]') || s.contains('[warn]')) {
      return const Color(0xFFFBBF24);
    }
    if (s.contains('[info]')) {
      return const Color(0xFF60A5FA);
    }
    if (s.contains('[debug]')) {
      return const Color(0xFF9CA3AF);
    }
    return const Color(0xFFE2E8F0);
  }

  String _normalizeDotNetDate(String input) {
    final re = RegExp(r'/Date\((\d+)(?:[+-]\d+)?\)/');
    return input.replaceAllMapped(re, (m) {
      final ms = int.tryParse(m.group(1) ?? '');
      if (ms == null || ms.abs() > 8640000000000000) return m.group(0) ?? '';
      return _formatDateTime(
        DateTime.fromMillisecondsSinceEpoch(ms).toIso8601String(),
      );
    });
  }

  String _formatDateTime(String raw) {
    if (raw.isEmpty) return '-';
    final dt = DateTime.tryParse(raw);
    if (dt == null) return raw;
    final l = dt.toLocal();
    return '${l.year}-${_pad2(l.month)}-${_pad2(l.day)} ${_pad2(l.hour)}:${_pad2(l.minute)}:${_pad2(l.second)}';
  }

  String _formatUptime(dynamic value) {
    final sec = _num(value).toInt();
    if (sec <= 0) return '-';
    final day = sec ~/ 86400;
    final hour = (sec % 86400) ~/ 3600;
    final min = (sec % 3600) ~/ 60;
    if (sec < 60) return '$sec秒';
    if (day > 0) return '$day天 $hour小时';
    return '$hour小时 $min分';
  }

  String _formatBytes(dynamic value) {
    final n = _num(value);
    if (n <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var size = n;
    var idx = 0;
    while (size >= 1024 && idx < units.length - 1) {
      size /= 1024;
      idx += 1;
    }
    return '${size.toStringAsFixed(idx == 0 ? 0 : 2)} ${units[idx]}';
  }

  double _num(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0;
    return 0;
  }

  String _str(dynamic value) {
    final text = value?.toString() ?? '';
    return text.isEmpty ? '-' : text;
  }

  String _pad2(int v) => v.toString().padLeft(2, '0');
}
