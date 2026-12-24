import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../services/probe_api.dart';
import 'probe_detail_screen.dart';

class ProbesScreen extends StatefulWidget {
  const ProbesScreen({super.key});

  @override
  State<ProbesScreen> createState() => _ProbesScreenState();
}

class _ProbesScreenState extends State<ProbesScreen> {
  ApiClientHolder? _holder;
  ProbeApi? _api;
  bool _loading = false;
  bool _creating = false;
  bool _listInFlight = false;
  String _refreshError = '';
  DateTime? _lastRefreshAt;
  Timer? _refreshTimer;

  final TextEditingController _keywordCtl = TextEditingController();
  String _status = '';
  int _page = 1;
  int _pageSize = 20;
  int _total = 0;
  List<ProbeNode> _rows = [];
  final Map<int, double?> _slaMap = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    final next = ApiClientHolder(client.baseUrl, client.token, client.apiKey);
    if (_holder != next) {
      _holder = next;
      _api = ProbeApi(client);
      _fetchList();
      _startAutoRefresh();
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _keywordCtl.dispose();
    super.dispose();
  }

  void _startAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (ModalRoute.of(context)?.isCurrent == true &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          !_listInFlight) {
        _fetchList();
      }
    });
  }

  String _keyword = '';
  bool queued = false;
  Future<void> _fetchList() async {
    if (_api == null) return;
    if (_listInFlight) {
      queued = true;
      return;
    }
    _listInFlight = true;
    setState(() => _loading = true);
    try {
      final ts = DateTime.now().millisecondsSinceEpoch;
      final resp = await _api!.listProbes(
        keyword: _keyword,
        status: _status,
        limit: _pageSize,
        offset: (_page - 1) * _pageSize,
        timestamp: ts,
      );
      if (queued) return;
      if (!mounted) return;
      setState(() {
        _rows = resp.items;
        _total = resp.total;
        _lastRefreshAt = DateTime.now();
        _refreshError = '';
      });
      unawaited(_refreshSla(resp.items, ts));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _refreshError = e.toString();
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('刷新失败: $e')));
    } finally {
      _listInFlight = false;
      if (mounted && queued) {
        queued = false;
        _fetchList();
      }
      if (mounted && !_listInFlight) setState(() => _loading = false);
    }
  }

  // SLA is a secondary 7-day statistic; do not delay or flood the 10s
  // refresh of the live probe status with a request per node.
  final _slaUpdated = <int, DateTime>{};
  final _slaPending = <int>{};
  Future<void> _refreshSla(List<ProbeNode> rows, int ts) async {
    final api = _api;
    if (api == null) return;
    final ids = rows
        .map((r) => r.id)
        .where(
          (id) =>
              !_slaPending.contains(id) &&
              (_slaUpdated[id] == null ||
                  DateTime.now().difference(_slaUpdated[id]!).inMinutes >= 1),
        )
        .toSet()
        .toList();
    for (int i = 0; i < ids.length; i += 3) {
      if (!mounted ||
          api != _api ||
          !identical(_rows, rows) ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      await Future.wait(
        ids.skip(i).take(3).map((id) async {
          if (!_slaPending.add(id)) return;
          try {
            final sla = await api.getProbeSla(id, days: 7, timestamp: ts);
            if (!mounted || api != _api) return;
            _slaUpdated[id] = DateTime.now();
            setState(() => _slaMap[id] = sla?.uptimePercent);
          } catch (_) {
            /* Retain last available SLA. */
          } finally {
            _slaPending.remove(id);
          }
        }),
      );
    }
  }

  Future<void> _openCreateDialog() async {
    final nameCtl = TextEditingController();
    final agentCtl = TextEditingController();
    final tagsCtl = TextEditingController();
    String osType = 'linux';

    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AlertDialog(
              title: const Text('新增探针'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtl,
                      decoration: const InputDecoration(labelText: '探针名称'),
                    ),
                    TextField(
                      controller: agentCtl,
                      decoration: const InputDecoration(labelText: 'Agent ID'),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: osType,
                      decoration: const InputDecoration(labelText: 'OS 类型'),
                      items: const [
                        DropdownMenuItem(value: 'linux', child: Text('Linux')),
                        DropdownMenuItem(
                          value: 'windows',
                          child: Text('Windows'),
                        ),
                      ],
                      onChanged: (value) =>
                          setModalState(() => osType = value ?? 'linux'),
                    ),
                    TextField(
                      controller: tagsCtl,
                      decoration: const InputDecoration(
                        labelText: '标签(逗号分隔)',
                        hintText: 'region:hkg,role:edge',
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('创建'),
                ),
              ],
            );
          },
        );
      },
    );

    if (ok == true) {
      if (_api == null) return;
      final agentId = agentCtl.text.trim();
      if (agentId.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请输入 Agent ID')));
        return;
      }
      setState(() => _creating = true);
      try {
        final tags = tagsCtl.text
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        final result = await _api!.createProbe(
          name: nameCtl.text.trim(),
          agentId: agentId,
          osType: osType,
          tags: tags,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('创建成功')));
        _fetchList();
        final token = result.enrollToken ?? '';
        if (token.isNotEmpty) {
          _showTokenDialog(token, title: '一次性注册码');
        }
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('创建失败: $e')));
      } finally {
        if (mounted) setState(() => _creating = false);
      }
    }

    nameCtl.dispose();
    agentCtl.dispose();
    tagsCtl.dispose();
  }

  Future<void> _resetEnroll(ProbeNode row) async {
    if (_api == null) return;
    try {
      final token = await _api!.resetEnrollToken(row.id);
      if (!mounted) return;
      if (token == null || token.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('未获取到注册码')));
        return;
      }
      _showTokenDialog(token, title: '一次性注册码');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已重置注册码')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('重置失败: $e')));
    }
  }

  void _showTokenDialog(String token, {required String title}) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('仅展示一次，请尽快配置到探针端。'),
            const SizedBox(height: 12),
            SelectableText(token),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  void _openDetail(ProbeNode row) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProbeDetailScreen(probeId: row.id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 900;
        return Scaffold(
          appBar: AppBar(
            title: const Text('探针监控'),
            actions: [
              IconButton(
                tooltip: '刷新',
                onPressed: _loading ? null : _fetchList,
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: '新增探针',
                onPressed: _creating ? null : _openCreateDialog,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          body: Column(
            children: [
              _buildHeaderInfo(),
              _buildFilters(),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _fetchList,
                  child: _rows.isEmpty && !_loading
                      ? ListView(
                          children: const [
                            SizedBox(height: 120),
                            Center(child: Text('暂无探针')),
                          ],
                        )
                      : isWide
                      ? _buildDesktopTable()
                      : _buildMobileCards(),
                ),
              ),
              _buildPagination(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeaderInfo() {
    final refreshText = _lastRefreshAt == null
        ? '-'
        : _formatTime(_lastRefreshAt!.toIso8601String());
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3),
        gradient: const LinearGradient(
          colors: [Color(0xFF0052D9), Color(0xFF1677FF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(3),
            ),
            child: const Icon(Icons.radar, color: Colors.white, size: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _refreshError.isEmpty
                  ? '上次刷新  $refreshText'
                  : '上次刷新：$refreshText，刷新失败：$_refreshError',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilters() {
    void query() {
      FocusScope.of(context).unfocus();
      _page = 1;
      _keyword = _keywordCtl.text.trim();
      _fetchList();
    }

    const padding = EdgeInsets.symmetric(horizontal: 8, vertical: 10);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _keywordCtl,
              onSubmitted: (_) => query(),
              style: const TextStyle(fontSize: 13),
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                hintText: '名称 / Agent ID',
                isDense: true,
                contentPadding: padding,
              ),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 84,
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _status,
              style: const TextStyle(
                fontFamily: 'Roboto',
                color: Colors.black87,
                fontSize: 13,
              ),
              decoration: const InputDecoration(
                isDense: true,
                contentPadding: padding,
              ),
              items: [
                for (final entry in const {
                  '': '全部',
                  'online': '在线',
                  'offline': '离线',
                }.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (v) {
                _status = v ?? '';
                query();
              },
            ),
          ),
          const SizedBox(width: 6),
          FilledButton(
            onPressed: query,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(52, 40),
            ),
            child: const Text('查询'),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopTable() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: const [
              DataColumn(label: Text('ID')),
              DataColumn(label: Text('名称')),
              DataColumn(label: Text('Agent ID')),
              DataColumn(label: Text('状态')),
              DataColumn(label: Text('OS')),
              DataColumn(label: Text('CPU')),
              DataColumn(label: Text('内存')),
              DataColumn(label: Text('标签')),
              DataColumn(label: Text('最后心跳')),
              DataColumn(label: Text('7天SLA')),
              DataColumn(label: Text('操作')),
            ],
            rows: _rows.map((row) {
              return DataRow(
                cells: [
                  DataCell(Text('${row.id}')),
                  DataCell(Text(row.name.isEmpty ? '-' : row.name)),
                  DataCell(Text(row.agentId.isEmpty ? '-' : row.agentId)),
                  DataCell(_StatusChip(status: row.status)),
                  DataCell(Text(row.osType.isEmpty ? '-' : row.osType)),
                  DataCell(_UsageBar(value: _usage(row, 'cpu'))),
                  DataCell(_UsageBar(value: _usage(row, 'mem'))),
                  DataCell(Text(row.tags.isEmpty ? '-' : row.tags.join(', '))),
                  DataCell(Text(_formatTime(row.lastHeartbeatAt))),
                  DataCell(Text(_formatSla(row.id))),
                  DataCell(
                    Row(
                      children: [
                        TextButton(
                          onPressed: () => _openDetail(row),
                          child: const Text('详情'),
                        ),
                        TextButton(
                          onPressed: () => _resetEnroll(row),
                          child: const Text('重置注册码'),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildMobileCards() {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      itemCount: _rows.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final row = _rows[index];
        return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(3),
            onTap: () => _openDetail(row),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(
                  color: Theme.of(
                    context,
                  ).colorScheme.outlineVariant.withOpacity(0.5),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Theme.of(context).shadowColor.withOpacity(0.06),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          row.name.isEmpty ? row.agentId : row.name,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      _StatusChip(status: row.status),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text('Agent: ${row.agentId.isEmpty ? '-' : row.agentId}'),
                  Text(
                    'OS: ${row.osType.isEmpty ? '-' : row.osType} · SLA: ${_formatSla(row.id)}',
                  ),
                  Text('心跳: ${_formatTime(row.lastHeartbeatAt)}'),
                  if (row.tags.isNotEmpty) Text('标签: ${row.tags.join(', ')}'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _ProbeQuickPill(
                        label: row.osType.isEmpty ? 'OS:-' : row.osType,
                        color: const Color(0xFF0052D9),
                      ),
                      _ProbeQuickPill(
                        label: 'SLA ${_formatSla(row.id)}',
                        color: const Color(0xFF00875A),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _UsageLine(label: 'CPU', value: _usage(row, 'cpu')),
                  _UsageLine(label: '内存', value: _usage(row, 'mem')),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SizedBox(
                        height: 40,
                        child: FilledButton(
                          onPressed: () => _openDetail(row),
                          child: const Text('查看详情'),
                        ),
                      ),
                      SizedBox(
                        height: 40,
                        child: OutlinedButton(
                          onPressed: () => _resetEnroll(row),
                          child: const Text('重置注册码'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPagination() {
    final totalPages = (_total / _pageSize).ceil();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '第 $_page / ${totalPages == 0 ? 1 : totalPages} 页 · 共 $_total 条',
            ),
          ),
          DropdownButton<int>(
            value: _pageSize,
            items: const [10, 20, 50]
                .map((e) => DropdownMenuItem(value: e, child: Text('$e/页')))
                .toList(),
            onChanged: (value) {
              if (value == null) return;
              setState(() {
                _pageSize = value;
                _page = 1;
              });
              _fetchList();
            },
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: _page > 1 && !_loading
                ? () {
                    setState(() => _page -= 1);
                    _fetchList();
                  }
                : null,
            child: const Text('上一页'),
          ),
          const SizedBox(width: 6),
          OutlinedButton(
            onPressed: _page * _pageSize < _total && !_loading
                ? () {
                    setState(() => _page += 1);
                    _fetchList();
                  }
                : null,
            child: const Text('下一页'),
          ),
        ],
      ),
    );
  }

  String _formatSla(int id) {
    final sla = _slaMap[id];
    if (sla == null) return '-';
    return '${sla.toStringAsFixed(2)}%';
  }

  double? _usage(ProbeNode row, String kind) {
    dynamic value;
    if (kind == 'cpu') {
      value =
          row.snapshot.cpu['usage_percent'] ??
          row.snapshot.raw['cpu_usage_percent'];
    } else {
      value =
          row.snapshot.memory['usage_percent'] ??
          row.snapshot.raw['mem_usage_percent'];
    }
    final parsed = _asDouble(value);
    if (parsed == null) return null;
    if (parsed < 0) return 0;
    if (parsed > 100) return 100;
    return parsed;
  }

  String _formatTime(String raw) {
    if (raw.isEmpty) return '-';
    final dt = DateTime.tryParse(raw);
    if (dt == null) return raw;
    final local = dt.toLocal();
    return '${local.year}-${_pad2(local.month)}-${_pad2(local.day)} ${_pad2(local.hour)}:${_pad2(local.minute)}:${_pad2(local.second)}';
  }

  String _pad2(int value) => value.toString().padLeft(2, '0');

  double? _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final online = status.toLowerCase() == 'online';
    final color = online ? const Color(0xFF2E7D32) : const Color(0xFF546E7A);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: color.withOpacity(0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            online ? Icons.check_circle : Icons.wifi_off,
            size: 13,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            online ? '在线' : '离线',
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProbeQuickPill extends StatelessWidget {
  final String label;
  final Color color;

  const _ProbeQuickPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _UsageBar extends StatelessWidget {
  const _UsageBar({required this.value});

  final double? value;

  @override
  Widget build(BuildContext context) {
    if (value == null) return const Text('-');
    final v = value!;
    final color = v < 60
        ? const Color(0xFF2E7D32)
        : v < 85
        ? const Color(0xFFB95400)
        : const Color(0xFFC13430);
    return SizedBox(
      width: 120,
      child: Row(
        children: [
          Expanded(
            child: LinearProgressIndicator(
              value: v / 100,
              color: color,
              backgroundColor: color.withOpacity(0.15),
              minHeight: 8,
            ),
          ),
          const SizedBox(width: 6),
          Text('${v.toStringAsFixed(1)}%'),
        ],
      ),
    );
  }
}

class _UsageLine extends StatelessWidget {
  const _UsageLine({required this.label, required this.value});

  final String label;
  final double? value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 44, child: Text(label)),
        Expanded(child: _UsageBar(value: value)),
      ],
    );
  }
}

class ApiClientHolder {
  final String baseUrl;
  final String? token;
  final String? apiKey;

  const ApiClientHolder(this.baseUrl, this.token, this.apiKey);

  @override
  bool operator ==(Object other) {
    return other is ApiClientHolder &&
        other.baseUrl == baseUrl &&
        other.token == token &&
        other.apiKey == apiKey;
  }

  @override
  int get hashCode => Object.hash(baseUrl, token, apiKey);
}
