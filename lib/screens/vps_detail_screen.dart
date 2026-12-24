import '../widgets/live_refresh.dart';
import '../widgets/console.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../services/api_client.dart';

class VPSDetailScreen extends StatefulWidget {
  final int vpsId;

  const VPSDetailScreen({super.key, required this.vpsId});

  @override
  State<VPSDetailScreen> createState() => _VPSDetailScreenState();
}

class _VPSDetailScreenState extends State<VPSDetailScreen> {
  Future<Map<String, dynamic>>? _future;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = context.read<AppState>().apiClient;
    if (client != null && _future == null) {
      _future = client.getJson('/admin/api/v1/vps/${widget.vpsId}');
    }
  }

  Future<void> reload() async {
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    setState(() {
      _future = client.getJson('/admin/api/v1/vps/${widget.vpsId}');
    });
    try {
      await _future;
    } catch (_) {
      /* Retry is available on the error view. */
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('实例详情'),
      actions: [
        IconButton(
          tooltip: '刷新详情',
          onPressed: reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: LiveRefresh(
      refresh: _busy ? null : reload,
      child: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snapshot) {
          if (!snapshot.hasData &&
              snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError || snapshot.data == null) {
            return Center(
              child: TextButton(
                onPressed: reload,
                child: const Text('加载失败，点击重试'),
              ),
            );
          }
          final response = snapshot.data!;
          final data = response['instance'] ?? response['vps'] ?? response;
          String field(String name, [String fallback = '—']) =>
              data[name]?.toString().isNotEmpty == true
              ? data[name].toString()
              : fallback;
          final locked =
              field('admin_status') == 'locked' || field('status') == 'locked';
          final status = field('status');
          final name = field('name', '实例 #${widget.vpsId}');
          final expire = DateTime.tryParse(
            field('expire_at'),
          )?.toLocal().toString().split('.').first;
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(12),
              children: [
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.dns_outlined, color: blue),
                          const SizedBox(width: 9),
                          Expanded(child: Text(name, style: titleStyle)),
                          Tag(
                            locked
                                ? '已锁定'
                                : const {
                                        'running': '运行中',
                                        'stopped': '已关机',
                                        'provisioning': '开通中',
                                        'failed': '失败',
                                        'active': '已开通',
                                        'suspended': '已暂停',
                                      }[status] ??
                                      status,
                            color: locked
                                ? danger
                                : status == 'running'
                                ? success
                                : blue,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      InfoLine('实例 ID', '${widget.vpsId}', copy: true),
                      InfoLine('用户 ID', field('user_id')),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              onPressed: _busy
                                  ? null
                                  : () => _postAction('refresh'),
                              child: const Text('同步状态'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _busy
                                  ? null
                                  : () async {
                                      final label = locked ? '解锁实例' : '锁定实例';
                                      if (await confirmAction(
                                            context,
                                            label,
                                            '确认对 $name（#${widget.vpsId}）执行$label吗？',
                                            destructive: !locked,
                                          ) &&
                                          mounted) {
                                        await _postAction(
                                          locked ? 'unlock' : 'lock',
                                        );
                                      }
                                    },
                              child: Text(locked ? '解锁实例' : '锁定实例'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Panel(
                  title: '实例配置',
                  child: Column(
                    children: [
                      InfoLine('地域', field('region')),
                      InfoLine('套餐', field('package_name')),
                      InfoLine('处理器', '${field("cpu")} 核'),
                      InfoLine('内存', '${field("memory_gb")} GB'),
                      InfoLine('磁盘', '${field("disk_gb")} GB'),
                      InfoLine('公网带宽', '${field("bandwidth_mbps")} Mbps'),
                      InfoLine(
                        '公网 IP',
                        field('ip', field('public_ip')),
                        copy: data['ip'] != null || data['public_ip'] != null,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Panel(
                  title: '计费与管理',
                  child: Column(
                    children: [
                      InfoLine('月费', '¥ ${field("monthly_price")}'),
                      InfoLine('到期时间', expire ?? field('expire_at')),
                      InfoLine(
                        '管理状态',
                        const {
                              'normal': '正常',
                              'locked': '已锁定',
                              'fraud': '欺诈',
                              'abuse': '滥用',
                            }[field('admin_status')] ??
                            field('admin_status'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
  Future<void> _postAction(String action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final client = context.read<AppState>().apiClient;
      if (client == null) return;
      await client.postJson('/admin/api/v1/vps/${widget.vpsId}/$action');
      if (mounted) await reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('操作失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
