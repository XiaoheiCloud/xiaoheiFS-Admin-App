import 'catalog/provider_options.dart';
import 'dart:async';
import 'vps_detail_screen.dart';
import '../widgets/console.dart';
import '../widgets/records.dart';
import '../services/list_query.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../services/api_client.dart';

class ServersScreen extends StatefulWidget {
  final String initialStatus;
  const ServersScreen({super.key, this.initialStatus = ""});

  @override
  State<ServersScreen> createState() => _ServersScreenState();
}

class _ServersScreenState extends State<ServersScreen> {
  Future<List<VpsItem>>? _future;
  List<VpsItem> _last = [];
  String _submitted = '';
  bool _loading = false;

  late String _statusFilter = widget.initialStatus;
  int generation = 0;
  final search = TextEditingController();
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  int _page = 1;
  int _pageSize = 20;
  int _total = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = context.read<AppState>().apiClient;
    if (client != null && _future == null) {
      _future = _load(client);
    }
  }

  Future<List<VpsItem>> _load(client) async {
    final current = ++generation;
    final status = _statusFilter;
    final key = _submitted;
    _loading = true;
    try {
      final result = await listQuery<VpsItem>(
        client,
        '/admin/api/v1/vps',
        VpsItem.fromJson,
        limit: _pageSize,
        offset: (_page - 1) * _pageSize,
        cancelled: () => !mounted || generation != current,
        matches: status.isEmpty && key.isEmpty
            ? null
            : (item) {
                if (status == 'expiring') {
                  final due = DateTime.tryParse(item.expireAt);
                  if (due == null ||
                      due.isAfter(
                        DateTime.now().add(const Duration(days: 7)),
                      )) {
                    return false;
                  }
                } else if (status.isNotEmpty && item.adminStatus != status) {
                  return false;
                }
                return key.isEmpty ||
                    [
                      item.id.toString(),
                      item.name,
                      item.ip,
                      item.userId.toString(),
                      item.packageName,
                      item.region,
                      item.automationInstanceId,
                    ].any((v) => v.toLowerCase().contains(key));
              },
      );
      if (generation != current || !mounted) return [];
      for (final item in result.items) {
        item.username = _names[item.userId];
      }
      unawaited(_attachUsernames(client, result.items, current));
      _last = result.items;
      _total = result.total;
      return result.items;
    } finally {
      if (mounted && generation == current) setState(() => _loading = false);
    }
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    setState(() {
      _future = _load(client);
    });
    try {
      await _future;
    } catch (_) {
      /* FutureBuilder shows the retry action. */
    }
  }

  final _names = <int, String>{};
  Future<void> _attachUsernames(
    ApiClient client,
    List<VpsItem> items,
    int current,
  ) async {
    final users = await identities(client, items.map((e) => e.userId));
    if (!mounted || generation != current || users.isEmpty) return;
    for (final item in items) {
      final name = users[item.userId]?['username']?.toString();
      if (name != null && name.isNotEmpty) {
        _names[item.userId] = name;
        item.username = name;
      }
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<VpsItem>>(
    future: _future,
    builder: (_, snapshot) => Records(
      live: true,
      title: '云服务器',
      refresh: _refresh,
      page: _page,
      total: _total,
      pageSize: _pageSize,
      busy: _loading,
      error: snapshot.hasError
          ? readFailure(snapshot.error, '实例加载失败，请检查网络或管理权限。')
          : null,
      empty: '暂无符合条件的实例',
      create: FilledButton.icon(
        onPressed: _openCreateRecord,
        icon: const Icon(Icons.add, size: 17),
        label: const Text('新建记录'),
      ),
      filters: Filters(
        controller: search,
        hint: '实例名、IP 或 ID',
        status: _statusFilter,
        choices: const {
          '': '全部',
          'expiring': '7 天内及已到期',
          'normal': '正常',
          'locked': '锁定',
          'abuse': '滥用',
          'fraud': '欺诈',
        },
        onStatus: (v) {
          _statusFilter = v;
          _page = 1;
          _refresh();
        },
        onSearch: () {
          _submitted = search.text.trim().toLowerCase();
          _page = 1;
          _refresh();
        },
        reset: () {
          search.clear();
          _submitted = '';
          _statusFilter = '';
          _page = 1;
          _refresh();
        },
      ),
      onPage: (n) {
        _page = n;
        _refresh();
      },
      children: [
        for (final item in snapshot.data ?? _last)
          _VpsTile(item: item, onAction: _handleAction, afterDetail: _refresh),
      ],
    ),
  );

  final pending = <int>{};
  Future<void> _handleAction(VpsItem item, String action) async {
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    if (!pending.add(item.id)) return;
    try {
      switch (action) {
        case 'refresh':
          await client.postJson('/admin/api/v1/vps/${item.id}/refresh');
          break;
        case 'lock':
          await client.postJson('/admin/api/v1/vps/${item.id}/lock');
          break;
        case 'unlock':
          await client.postJson('/admin/api/v1/vps/${item.id}/unlock');
          break;
        case 'emergency':
          await client.postJson('/admin/api/v1/vps/${item.id}/emergency-renew');
          break;
        case 'delete':
          await client.postJson(
            '/admin/api/v1/vps/${item.id}/delete',
            body: {'reason': item.deleteReason},
          );
          break;
        case 'resize':
          await client.postJson(
            '/admin/api/v1/vps/${item.id}/resize',
            body: item.resizePayload,
          );
          break;
        case 'status':
          await client.postJson(
            '/admin/api/v1/vps/${item.id}/status',
            body: item.statusPayload,
          );
          break;
        case 'expire':
          await client.patchJson(
            '/admin/api/v1/vps/${item.id}/expire-at',
            body: item.expirePayload,
          );
          break;
        case 'edit':
          await client.patchJson(
            '/admin/api/v1/vps/${item.id}',
            body: item.editPayload,
          );
          break;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('实例操作已提交')));
      await _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('操作失败，$e')));
      }
    } finally {
      pending.remove(item.id);
    }
  }

  Future<void> _openCreateRecord() async {
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    final created = await showDialog<bool>(
      context: context,
      builder: (context) => _CreateVpsRecordDialog(client: client),
    );
    if (created == true) {
      _refresh();
    }
  }
}

class _VpsTile extends StatelessWidget {
  final VpsItem item;
  final Future<void> Function(VpsItem, String) onAction;

  final Future<void> Function() afterDetail;
  const _VpsTile({
    required this.afterDetail,
    required this.item,
    required this.onAction,
  });

  Future<void> _actions(BuildContext context) async {
    final locked = item.adminStatus == 'locked' || item.status == 'locked';
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * .75,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: Text(
                  '实例 #${item.id}  ·  ${item.name}',
                  style: titleStyle,
                ),
              ),
              const Divider(),
              LayoutBuilder(
                builder: (context, box) {
                  final width =
                      box.maxWidth >= 300 &&
                          MediaQuery.textScalerOf(context).scale(14) <= 16
                      ? box.maxWidth / 2
                      : box.maxWidth;
                  return Wrap(
                    children: [
                      for (final (icon, title) in [
                        (Icons.dns_outlined, '实例详情'),
                        (Icons.login, '登录面板'),
                        (Icons.refresh, '刷新实例'),
                        (Icons.event_outlined, '调整到期时间'),
                        (Icons.edit_outlined, '编辑记录'),
                        (Icons.tune, '变更配置'),
                        (Icons.flag_outlined, '管理状态'),
                        (Icons.more_time, '紧急续费'),
                        if (locked)
                          (Icons.lock_open, '解锁实例')
                        else
                          (Icons.lock_outline, '锁定实例'),
                        (Icons.delete_outline, '删除实例'),
                      ])
                        SizedBox(
                          width: width,
                          child: InkWell(
                            onTap: () => Navigator.pop(ctx, title),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 17,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    icon,
                                    size: 19,
                                    color: title == '删除实例' ? danger : blue,
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Text(
                                      title,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: title == '删除实例' ? danger : ink,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || choice == null) return;
    switch (choice) {
      case '实例详情':
        await _detail(context);
      case '登录面板':
        await _openPanel(context, item);
      case '刷新实例':
        await onAction(item, 'refresh');
      case '调整到期时间':
        await _openExpire(context, item);
      case '编辑记录':
        await _openEdit(context, item);
      case '变更配置':
        await _openResize(context, item);
      case '管理状态':
        await _openStatus(context, item);
      case '删除实例':
        await _openDelete(context, item);
      default:
        final action = const {
          '紧急续费': 'emergency',
          '锁定实例': 'lock',
          '解锁实例': 'unlock',
        }[choice];
        if (action != null &&
            await confirmAction(
              context,
              choice,
              '确认对实例 #${item.id}（${item.name}）执行$choice吗？',
              destructive: action == 'lock',
            )) {
          await onAction(item, action);
        }
    }
  }

  Future<void> _detail(BuildContext context) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => VPSDetailScreen(vpsId: item.id)));
    if (context.mounted) await afterDetail();
  }

  @override
  Widget build(BuildContext context) => RecordCard(
    title: item.name.isEmpty ? '实例 #${item.id}' : item.name,
    status: Tag(_statusLabel(item.status), color: _statusColor(item.status)),
    leading: const Icon(Icons.dns_outlined, color: blue),
    tap: () => _detail(context),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '实例 #${item.id}  ·  ${item.username ?? "用户"}（ID ${item.userId}）',
          style: secondary,
        ),
        if (item.adminStatus.isNotEmpty && item.adminStatus != 'normal')
          Tag(
            _adminStatusLabel(item.adminStatus),
            color: _adminStatusColor(item.adminStatus),
          ),
        if (item.ip.isNotEmpty) InfoLine('公网 IP', item.ip, copy: true),
        InfoLine(
          '地域套餐',
          [
            item.region,
            item.packageName,
          ].where((v) => v.isNotEmpty).join(' · '),
        ),
        Text(
          '${item.cpu} 核  /  ${item.memoryGb} GB  /  ${item.diskGb} GB  /  ${item.bandwidthMbps} Mbps',
          style: secondary,
        ),
        const SizedBox(height: 9),
        Text(
          '¥${item.monthlyPrice.toStringAsFixed(2)} / 月　${_formatLocal(item.expireAt)} 到期',
          style: caption,
        ),
        if (DateTime.tryParse(item.expireAt)?.isBefore(DateTime.now()) == true)
          const Tag('已到期', color: danger),
      ],
    ),
    actions: [
      TextButton(onPressed: () => _actions(context), child: const Text('更多操作')),
      OutlinedButton(
        onPressed: () => _openPanel(context, item),
        child: const Text('登录面板'),
      ),
      FilledButton(onPressed: () => _detail(context), child: const Text('详情')),
    ],
  );

  Future<void> _openStatus(BuildContext context, VpsItem item) async {
    String status = item.adminStatus.isNotEmpty ? item.adminStatus : 'normal';
    final reasonCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('设置状态'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              value: status,
              items: const [
                DropdownMenuItem(value: 'normal', child: Text('normal')),
                DropdownMenuItem(value: 'abuse', child: Text('abuse')),
                DropdownMenuItem(value: 'fraud', child: Text('fraud')),
                DropdownMenuItem(value: 'locked', child: Text('locked')),
              ],
              onChanged: (value) => status = value ?? status,
              decoration: const InputDecoration(labelText: '状态'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: reasonCtl,
              decoration: const InputDecoration(labelText: '原因'),
              maxLines: 3,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok == true) {
      item.statusPayload = {'status': status, 'reason': reasonCtl.text.trim()};
      await onAction(item, 'status');
    }
  }

  Future<void> _openResize(BuildContext context, VpsItem item) async {
    final plan = PlanOptions(
      await readOptions(context.read<AppState>().apiClient, item.goodsTypeId),
      item.providerValues,
      instance: true,
    );
    if (!context.mounted) return;
    String? problem;
    final cpu = TextEditingController(text: '0');
    final mem = TextEditingController(text: '0');
    final disk = TextEditingController(text: '0');
    final bw = TextEditingController(text: '0');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('改配'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: cpu,
                  decoration: const InputDecoration(labelText: 'CPU'),
                  keyboardType: TextInputType.number,
                ),
                TextField(
                  controller: mem,
                  decoration: const InputDecoration(labelText: '内存GB'),
                  keyboardType: TextInputType.number,
                ),
                TextField(
                  controller: disk,
                  enabled: !plan.fixed,
                  decoration: InputDecoration(
                    labelText: '磁盘GB',
                    helperText: plan.fixed
                        ? '磁盘固定为 ${item.diskGb} GB'
                        : '填 0 保持原容量',
                  ),
                  keyboardType: TextInputType.number,
                ),
                TextField(
                  controller: bw,
                  decoration: const InputDecoration(labelText: '带宽Mbps'),
                  keyboardType: TextInputType.number,
                ),
              ],
            ),
          ),
          actions: [
            if (problem != null)
              Text(problem!, style: const TextStyle(color: Colors.red)),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if ([
                  cpu,
                  mem,
                  disk,
                  bw,
                ].any((c) => (int.tryParse(c.text.trim()) ?? -1) < 0)) {
                  update(() => problem = '请填写非负整数');
                  return;
                }
                final n = int.parse(disk.text.trim());
                final issue = plan.problem(
                  n == 0 ? item.diskGb : n,
                  previous: item.diskGb,
                );
                if (issue != null) {
                  update(() => problem = issue);
                  return;
                }
                Navigator.pop(context, true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      item.resizePayload = {
        'cpu': int.tryParse(cpu.text.trim()) ?? 0,
        'memory_gb': int.tryParse(mem.text.trim()) ?? 0,
        'disk_gb': int.tryParse(disk.text.trim()) ?? 0,
        'bandwidth_mbps': int.tryParse(bw.text.trim()) ?? 0,
      };
      await onAction(item, 'resize');
    }
  }

  Future<void> _openExpire(BuildContext context, VpsItem item) async {
    DateTime? selected;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('修改到期时间'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.icon(
              onPressed: () async {
                final date = await showDatePicker(
                  context: context,
                  initialDate: DateTime.now(),
                  firstDate: DateTime(2000),
                  lastDate: DateTime(2100),
                );
                if (date == null) return;
                final time = await showTimePicker(
                  context: context,
                  initialTime: TimeOfDay.fromDateTime(DateTime.now()),
                );
                if (time == null) return;
                selected = DateTime(
                  date.year,
                  date.month,
                  date.day,
                  time.hour,
                  time.minute,
                );
              },
              icon: const Icon(Icons.calendar_today),
              label: const Text('选择日期时间'),
            ),
            const SizedBox(height: 8),
            Text('当前：${_formatLocal(item.expireAt)}'),
            Text(
              '新值：${selected == null ? '-' : _formatLocal(selected!.toIso8601String())}',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok == true) {
      if (selected == null) return;
      item.expirePayload = {'expire_at': selected!.toUtc().toIso8601String()};
      await onAction(item, 'expire');
    }
  }

  Future<void> _openEdit(BuildContext context, VpsItem item) async {
    final plan = PlanOptions(
      await readOptions(context.read<AppState>().apiClient, item.goodsTypeId),
      item.providerValues,
      instance: true,
    );
    if (!context.mounted) return;
    String? problem;
    final monthly = TextEditingController(text: item.monthlyPrice.toString());
    final pkgName = TextEditingController(text: item.packageName);
    final cpu = TextEditingController(text: item.cpu.toString());
    final mem = TextEditingController(text: item.memoryGb.toString());
    final disk = TextEditingController(text: item.diskGb.toString());
    final bw = TextEditingController(text: item.bandwidthMbps.toString());
    final port = TextEditingController(text: item.portNum.toString());
    String status = item.status.isNotEmpty ? item.status : 'running';
    String adminStatus = item.adminStatus.isNotEmpty
        ? item.adminStatus
        : 'normal';
    final systemId = TextEditingController(text: item.systemId.toString());
    final packageId = TextEditingController(text: item.packageId.toString());
    String syncMode = 'local';

    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('编辑 VPS'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: syncMode,
                  items: const [
                    DropdownMenuItem(value: 'local', child: Text('只修改本地')),
                    DropdownMenuItem(
                      value: 'automation',
                      child: Text('同步到自动化'),
                    ),
                  ],
                  onChanged: (value) =>
                      update(() => syncMode = value ?? syncMode),
                  decoration: const InputDecoration(labelText: '同步模式'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: packageId,
                  decoration: const InputDecoration(labelText: '套餐 ID'),
                  keyboardType: TextInputType.number,
                ),
                TextField(
                  controller: monthly,
                  decoration: const InputDecoration(labelText: '月费'),
                  keyboardType: TextInputType.number,
                ),
                TextField(
                  controller: pkgName,
                  decoration: const InputDecoration(labelText: '套餐名'),
                ),
                TextField(
                  controller: cpu,
                  decoration: const InputDecoration(labelText: 'CPU'),
                  keyboardType: TextInputType.number,
                ),
                TextField(
                  controller: mem,
                  decoration: const InputDecoration(labelText: '内存GB'),
                  keyboardType: TextInputType.number,
                ),
                TextField(
                  controller: disk,
                  enabled: syncMode != 'automation' || !plan.fixed,
                  decoration: const InputDecoration(labelText: '磁盘GB'),
                  keyboardType: TextInputType.number,
                ),
                TextField(
                  controller: bw,
                  decoration: const InputDecoration(labelText: '带宽Mbps'),
                  keyboardType: TextInputType.number,
                ),
                TextField(
                  controller: port,
                  decoration: const InputDecoration(labelText: '端口数'),
                  keyboardType: TextInputType.number,
                ),
                DropdownButtonFormField<String>(
                  value: status,
                  items: [
                    if (![
                      'running',
                      'stopped',
                      'provisioning',
                    ].contains(status))
                      DropdownMenuItem(value: status, child: Text(status)),
                    DropdownMenuItem(value: 'running', child: Text('运行中')),
                    DropdownMenuItem(value: 'stopped', child: Text('已关机')),
                    DropdownMenuItem(value: 'provisioning', child: Text('开通中')),
                  ],
                  onChanged: (value) => status = value ?? status,
                  decoration: const InputDecoration(labelText: '状态'),
                ),
                DropdownButtonFormField<String>(
                  value: adminStatus,
                  items: [
                    if (![
                      'normal',
                      'abuse',
                      'fraud',
                      'locked',
                    ].contains(adminStatus))
                      DropdownMenuItem(
                        value: adminStatus,
                        child: Text(adminStatus),
                      ),
                    DropdownMenuItem(value: 'normal', child: Text('normal')),
                    DropdownMenuItem(value: 'abuse', child: Text('abuse')),
                    DropdownMenuItem(value: 'fraud', child: Text('fraud')),
                    DropdownMenuItem(value: 'locked', child: Text('locked')),
                  ],
                  onChanged: (value) => adminStatus = value ?? adminStatus,
                  decoration: const InputDecoration(labelText: '管理状态'),
                ),
                TextField(
                  controller: systemId,
                  decoration: const InputDecoration(labelText: '系统镜像ID'),
                  keyboardType: TextInputType.number,
                ),
                if (syncMode == 'automation')
                  ProviderFields(plan, disk: disk, bandwidth: bw, ports: port),
              ],
            ),
          ),
          actions: [
            if (problem != null)
              Text(problem!, style: const TextStyle(color: Colors.red)),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if ([
                  cpu,
                  mem,
                  disk,
                  bw,
                  port,
                  packageId,
                  systemId,
                ].any((c) => (int.tryParse(c.text.trim()) ?? -1) < 0)) {
                  update(() => problem = '请填写非负整数');
                  return;
                }
                final n = int.parse(disk.text.trim());
                final issue = syncMode == 'automation'
                    ? plan.problem(n, previous: item.diskGb)
                    : null;
                if (issue != null) {
                  update(() => problem = issue);
                  return;
                }
                Navigator.pop(context, true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      item.editPayload = {
        'sync_mode': syncMode,
        if (syncMode == 'automation') ...plan.payload,
        'package_id': int.tryParse(packageId.text.trim()) ?? 0,
        'monthly_price': double.tryParse(monthly.text.trim()) ?? 0,
        'package_name': pkgName.text.trim(),
        'cpu': int.tryParse(cpu.text.trim()) ?? 0,
        'memory_gb': int.tryParse(mem.text.trim()) ?? 0,
        'disk_gb': int.tryParse(disk.text.trim()) ?? 0,
        'bandwidth_mbps': int.tryParse(bw.text.trim()) ?? 0,
        'port_num': int.tryParse(port.text.trim()) ?? 0,
        'status': status,
        'admin_status': adminStatus,
        'system_id': int.tryParse(systemId.text.trim()) ?? 0,
      };
      await onAction(item, 'edit');
    }
  }

  Future<void> _openDelete(BuildContext context, VpsItem item) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除实例'),
        content: TextField(
          controller: reason,
          decoration: const InputDecoration(labelText: '删除原因'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      item.deleteReason = reason.text.trim();
      await onAction(item, 'delete');
    }
  }

  Future<void> _openPanel(BuildContext context, VpsItem item) async {
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    final session = context.read<AppState>().session;
    if (item.userId <= 0) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('用户信息缺失')));
      }
      return;
    }
    try {
      Future<bool> launchPanelUrl(String raw) async {
        if (raw.trim().isEmpty) return false;
        Uri? uri = Uri.tryParse(raw);
        if (uri == null) return false;
        if (!uri.hasScheme) {
          final base = Uri.tryParse(client.baseUrl);
          if (base == null) return false;
          uri = base.resolveUri(uri);
        }
        final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
        if (!ok && context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('无法打开面板链接，请检查系统浏览器设置')));
        }
        return ok;
      }

      // Role is not included in the batch identity response. Only panel
      // navigation needs it, so resolve it here instead of for every row.
      final profile = await client.getJson(
        '/admin/api/v1/users/${item.userId}',
      );
      if (!context.mounted) return;
      final user = profile['user'] ?? profile['data'] ?? profile;
      if (user['role'] == 'admin') {
        if (item.panelUrlCache.isEmpty) {
          final detail = await client.getJson('/admin/api/v1/vps/${item.id}');
          final data = detail['vps'] is Map<String, dynamic>
              ? detail['vps'] as Map<String, dynamic>
              : (detail['data'] is Map<String, dynamic>
                    ? detail['data'] as Map<String, dynamic>
                    : detail);
          item.panelUrlCache = data['panel_url_cache']?.toString() ?? '';
        }
        if (item.panelUrlCache.isNotEmpty) {
          final ok = await launchPanelUrl(item.panelUrlCache);
          if (ok) return;
        }

        final adminToken = session?.token ?? '';
        if (adminToken.isEmpty) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('面板地址为空，且未获取到管理员登录令牌')),
            );
          }
          return;
        }
        final normalizedBase = client.baseUrl.endsWith('/')
            ? client.baseUrl.substring(0, client.baseUrl.length - 1)
            : client.baseUrl;
        final adminPanelUri = Uri.parse(
          '$normalizedBase/api/v1/vps/${item.id}/panel',
        ).replace(queryParameters: {'token': adminToken});
        await launchPanelUrl(adminPanelUri.toString());
        return;
      }

      final resp = await client.postJson(
        '/admin/api/v1/users/${item.userId}/impersonate',
      );
      final token = resp['access_token']?.toString() ?? '';
      if (token.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('未获取到用户令牌')));
        }
        return;
      }
      final normalizedBase = client.baseUrl.endsWith('/')
          ? client.baseUrl.substring(0, client.baseUrl.length - 1)
          : client.baseUrl;
      final uri = Uri.parse(
        '$normalizedBase/api/v1/vps/${item.id}/panel',
      ).replace(queryParameters: {'token': token});
      await launchPanelUrl(uri.toString());
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('打开面板失败：$e')));
      }
    }
  }
}

class VpsItem {
  final int? goodsTypeId;
  final OptionsMap providerValues;
  final int id;
  final int userId;
  String? username;
  final int packageId;
  final String name, ip;
  final String region;
  final String packageName;
  final double monthlyPrice;
  final String status;
  final String adminStatus;
  final String expireAt;
  final int cpu;
  final int memoryGb;
  final int diskGb;
  final int bandwidthMbps;
  final int portNum;
  final int systemId;
  final String automationInstanceId;
  final int automationState;
  String panelUrlCache;

  Map<String, dynamic>? resizePayload;
  Map<String, dynamic>? statusPayload;
  Map<String, dynamic>? expirePayload;
  Map<String, dynamic>? editPayload;
  String deleteReason = '';

  VpsItem({
    this.goodsTypeId,
    this.providerValues = const {},
    this.name = "",
    this.ip = "",
    required this.id,
    required this.userId,
    required this.region,
    required this.packageName,
    required this.monthlyPrice,
    required this.status,
    required this.adminStatus,
    required this.expireAt,
    required this.cpu,
    required this.memoryGb,
    required this.diskGb,
    required this.bandwidthMbps,
    required this.portNum,
    required this.systemId,
    required this.automationInstanceId,
    required this.automationState,
    required this.packageId,
    this.username,
    this.panelUrlCache = '',
  });

  factory VpsItem.fromJson(Map<String, dynamic> json) {
    final rawAutomation = json['automation_state'] as int? ?? 0;
    final resolvedStatus = _statusFromAutomation(
      rawAutomation,
      json['status']?.toString() ?? '',
    );
    return VpsItem(
      goodsTypeId: json['goods_type_id'] as int?,
      providerValues: optionsMap(optionsMap(json['spec'])['provider_values']),
      name: _asString(json['name']),
      ip: _asString(json['ip'] ?? json['public_ip'] ?? json['ipv4']),
      id: json['id'] as int? ?? 0,
      userId: json['user_id'] as int? ?? 0,
      region: json['region'] as String? ?? '',
      packageName: json['package_name'] as String? ?? '',
      monthlyPrice: (json['monthly_price'] as num?)?.toDouble() ?? 0.0,
      status: resolvedStatus,
      adminStatus: json['admin_status'] as String? ?? '',
      expireAt: json['expire_at']?.toString() ?? '',
      cpu: json['cpu'] as int? ?? 0,
      memoryGb: json['memory_gb'] as int? ?? 0,
      diskGb: json['disk_gb'] as int? ?? 0,
      bandwidthMbps: json['bandwidth_mbps'] as int? ?? 0,
      portNum: json['port_num'] as int? ?? 0,
      systemId: json['system_id'] as int? ?? 0,
      automationInstanceId: json['automation_instance_id'] as String? ?? '',
      automationState: rawAutomation,
      packageId: json['package_id'] as int? ?? 0,
      panelUrlCache: json['panel_url_cache']?.toString() ?? '',
    );
  }
}

String _statusFromAutomation(int state, String fallback) {
  switch (state) {
    case 1:
    case 13:
      return 'provisioning';
    case 2:
      return 'running';
    case 3:
      return 'stopped';
    case 4:
      return 'reinstalling';
    case 5:
      return 'reinstall_failed';
    case 10:
      return 'locked';
    case 11:
      return 'failed';
    case 12:
      return 'deleting';
    default:
      return fallback;
  }
}

class _CreateVpsRecordDialog extends StatefulWidget {
  final ApiClient client;

  const _CreateVpsRecordDialog({required this.client});

  @override
  State<_CreateVpsRecordDialog> createState() => _CreateVpsRecordDialogState();
}

class _CreateVpsRecordDialogState extends State<_CreateVpsRecordDialog> {
  final _nameCtl = TextEditingController();
  final _monthlyPriceCtl = TextEditingController(text: '0');

  bool _submitting = false;
  bool _provision = false;
  bool _loadingUsers = false;
  bool _loadingGoodsTypes = false;
  bool _loadingRegions = false;
  bool _loadingLines = false;
  bool _loadingPackages = false;

  List<_SimpleOption> _users = [];
  List<_SimpleOption> _goodsTypes = [];
  List<_SimpleRegion> _regions = [];
  List<_SimpleLine> _lines = [];
  List<_SimplePackage> _packages = [];

  int? _userId;
  int? _goodsTypeId;
  int? _regionId;
  int? _lineId;
  int? _packageId;
  DateTime? _expireAt;

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _monthlyPriceCtl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    await Future.wait([_loadUsers(), _loadGoodsTypes()]);
  }

  Future<void> _loadUsers() async {
    setState(() => _loadingUsers = true);
    try {
      final res = await widget.client.getJson(
        '/admin/api/v1/users',
        query: {'limit': '200', 'offset': '0'},
      );
      final items = _readItems(res);
      final users = <_SimpleOption>[];
      for (final row in items) {
        final id = _asInt(row['id'] ?? row['ID']);
        if (id <= 0) continue;
        final username = _asString(row['username'] ?? row['Username']);
        final email = _asString(row['email'] ?? row['Email']);
        final suffix = email.isEmpty ? '' : ' - $email';
        final label =
            '${username.isEmpty ? '用户#$id' : username} (ID:$id)$suffix';
        users.add(_SimpleOption(id: id, label: label));
      }
      if (!mounted) return;
      setState(() => _users = users);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('加载用户失败：$e')));
    } finally {
      if (mounted) setState(() => _loadingUsers = false);
    }
  }

  Future<void> _loadGoodsTypes() async {
    setState(() => _loadingGoodsTypes = true);
    try {
      final res = await widget.client.getJson('/admin/api/v1/goods-types');
      final items = _readItems(res);
      final data = <_SimpleOption>[];
      for (final row in items) {
        final id = _asInt(row['id'] ?? row['ID']);
        if (id <= 0) continue;
        final name = _asString(row['name'] ?? row['Name']);
        final code = _asString(row['code'] ?? row['Code']);
        data.add(
          _SimpleOption(
            id: id,
            label: name.isEmpty ? (code.isEmpty ? '$id' : code) : name,
          ),
        );
      }
      if (!mounted) return;
      setState(() => _goodsTypes = data);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('加载商品类型失败：$e')));
    } finally {
      if (mounted) setState(() => _loadingGoodsTypes = false);
    }
  }

  Future<void> _loadRegions(int goodsTypeId) async {
    setState(() => _loadingRegions = true);
    try {
      final res = await widget.client.getJson(
        '/admin/api/v1/regions',
        query: {'goods_type_id': goodsTypeId.toString()},
      );
      final items = _readItems(res);
      final data = <_SimpleRegion>[];
      for (final row in items) {
        final id = _asInt(row['id'] ?? row['ID']);
        if (id <= 0) continue;
        final name = _asString(row['name'] ?? row['Name']);
        data.add(_SimpleRegion(id: id, name: name.isEmpty ? '$id' : name));
      }
      if (!mounted || goodsTypeId != _goodsTypeId) return;
      setState(() => _regions = data);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('加载地区失败：$e')));
    } finally {
      if (mounted) setState(() => _loadingRegions = false);
    }
  }

  Future<void> _loadLines(int goodsTypeId, {int? regionId}) async {
    setState(() => _loadingLines = true);
    try {
      final res = await widget.client.getJson(
        '/admin/api/v1/plan-groups',
        query: {'goods_type_id': goodsTypeId.toString()},
      );
      final items = _readItems(res);
      final data = <_SimpleLine>[];
      for (final row in items) {
        final id = _asInt(row['id'] ?? row['ID']);
        if (id <= 0) continue;
        final rid = _asInt(row['region_id'] ?? row['RegionID']);
        if (regionId != null && regionId > 0 && rid != regionId) continue;
        final name = _asString(row['name'] ?? row['Name']);
        data.add(
          _SimpleLine(id: id, regionId: rid, name: name.isEmpty ? '$id' : name),
        );
      }
      if (!mounted || goodsTypeId != _goodsTypeId || _regionId != regionId) {
        return;
      }
      setState(() => _lines = data);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('加载线路失败：$e')));
    } finally {
      if (mounted) setState(() => _loadingLines = false);
    }
  }

  Future<void> _loadPackages(int goodsTypeId, int lineId) async {
    setState(() => _loadingPackages = true);
    try {
      final res = await widget.client.getJson(
        '/admin/api/v1/packages',
        query: {
          'goods_type_id': goodsTypeId.toString(),
          'plan_group_id': lineId.toString(),
        },
      );
      final items = _readItems(res);
      final data = <_SimplePackage>[];
      for (final row in items) {
        final id = _asInt(row['id'] ?? row['ID']);
        if (id <= 0) continue;
        final name = _asString(row['name'] ?? row['Name']);
        final price = _asDouble(
          row['monthly_price'] ?? row['MonthlyPrice'] ?? row['Monthly'],
        );
        final cores = _asDouble(row['cores'] ?? row['Cores']);
        final memoryGb = _asDouble(row['memory_gb'] ?? row['MemoryGB']);
        data.add(
          _SimplePackage(
            id: id,
            name: name.isEmpty ? '$id' : name,
            monthlyPrice: price,
            cores: cores,
            memoryGb: memoryGb,
          ),
        );
      }
      if (!mounted || goodsTypeId != _goodsTypeId || lineId != _lineId) return;
      setState(() => _packages = data);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('加载套餐失败：$e')));
    } finally {
      if (mounted) setState(() => _loadingPackages = false);
    }
  }

  Future<void> _selectExpireAt() async {
    final now = DateTime.now();
    final initial = _expireAt ?? now;
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null || !mounted) return;
    setState(() {
      _expireAt = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  Future<int?> _confirmProvision(Map<String, dynamic> request) async {
    final res = await widget.client.getJson(
      '/admin/api/v1/system-images',
      query: {'plan_group_id': '${request['line_id']}'},
    );
    if (!mounted) return null;
    final images = {
      for (final row in _readItems(res))
        if (row['enabled'] != false &&
            _asInt(row['id']) > 0 &&
            _asString(row['name']).isNotEmpty)
          _asInt(row['id']): _asString(row['name']),
    };
    final pkg = _packages
        .where((p) => p.id == request['package_id'])
        .firstOrNull;
    int? image;
    return showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('确认开通实例'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '此操作会在上游创建真实实例，可能产生费用。',
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: amber),
                ),
                const SizedBox(height: 12),
                InfoLine('用户 ID', "${request['user_id']}"),
                InfoLine('机器名', request['name']),
                InfoLine('套餐', pkg?.displayName ?? ''),
                InfoLine('月费', "¥ ${request['monthly_price']}"),
                InfoLine(
                  '到期时间',
                  _expireAt == null
                      ? '默认一个月'
                      : _formatLocal(_expireAt!.toIso8601String()),
                ),
                const SizedBox(height: 10),
                if (images.isEmpty)
                  const Text('该线路没有可用镜像，请先同步镜像。')
                else
                  DropdownButtonFormField<int>(
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '系统镜像'),
                    items: [
                      for (final e in images.entries)
                        DropdownMenuItem(
                          value: e.key,
                          child: Text(e.value, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) => update(() => image = v),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: image == null
                  ? null
                  : () => Navigator.pop(context, image),
              child: const Text('确认开通'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (_userId == null ||
        _goodsTypeId == null ||
        _regionId == null ||
        _lineId == null ||
        _packageId == null ||
        _nameCtl.text.trim().isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请完整填写必填项')));
      return;
    }
    final monthly = double.tryParse(_monthlyPriceCtl.text.trim());
    if (monthly == null ||
        !monthly.isFinite ||
        monthly < 0 ||
        (_provision && _expireAt?.isBefore(DateTime.now()) == true)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请检查月费和到期时间')));
      return;
    }
    setState(() => _submitting = true);
    try {
      final payload = <String, dynamic>{
        'user_id': _userId,
        'name': _nameCtl.text.trim(),
        'goods_type_id': _goodsTypeId,
        'region_id': _regionId,
        'line_id': _lineId,
        'package_id': _packageId,
        'monthly_price': _asDouble(_monthlyPriceCtl.text.trim()),
        'provision': _provision,
        if (_expireAt != null)
          'expire_at': _expireAt!.toUtc().toIso8601String(),
      };
      if (_provision) {
        final image = await _confirmProvision(payload);
        if (image == null || !mounted) return;
        payload['system_id'] = image;
        // The selected row is a plan group. The controller resolves the
        // upstream line, OS and provider snapshot from the package/image.
        payload.remove('line_id');
      }
      await widget.client
          .postJson('/admin/api/v1/vps', body: payload)
          .timeout(const Duration(seconds: 90));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_provision ? '开通请求已提交' : '记录添加成功')),
      );
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('添加记录失败：${e.message}')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_provision ? '开通结果未确认，请核对实例列表后再操作。' : '添加记录失败：$e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_provision ? '开通实例' : '新建记录'),
      content: SizedBox(
        width: 560,
        child: AbsorbPointer(
          absorbing: _submitting,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('同时开通上游实例'),
                  subtitle: Text(
                    _provision ? '下一步选择系统镜像并确认开通' : '只添加记录，按机器名关联已有实例',
                  ),
                  value: _provision,
                  onChanged: (v) => setState(() => _provision = v),
                ),
                DropdownButtonFormField<int>(
                  value: _userId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '用户*'),
                  items: _users
                      .map(
                        (e) => DropdownMenuItem<int>(
                          value: e.id,
                          child: Text(e.label, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: _loadingUsers
                      ? null
                      : (v) => setState(() => _userId = v),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _nameCtl,
                  decoration: InputDecoration(
                    labelText: '机器名*',
                    hintText: _provision ? '输入新机器名' : '必须与自动化系统机器名一致',
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  value: _goodsTypeId,
                  isExpanded: true,
                  key: ValueKey(('_goodsTypeId', _goodsTypeId)),
                  decoration: const InputDecoration(labelText: '商品类型*'),
                  items: _goodsTypes
                      .map(
                        (e) => DropdownMenuItem<int>(
                          value: e.id,
                          child: Text(e.label),
                        ),
                      )
                      .toList(),
                  onChanged: _loadingGoodsTypes
                      ? null
                      : (v) async {
                          if (v == null) return;
                          setState(() {
                            _goodsTypeId = v;
                            _regionId = null;
                            _lineId = null;
                            _packageId = null;
                            _regions = [];
                            _lines = [];
                            _packages = [];
                            _monthlyPriceCtl.text = '0';
                          });
                          await _loadRegions(v);
                          await _loadLines(v);
                        },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  value: _regionId,
                  isExpanded: true,
                  key: ValueKey(('_regionId', _regionId)),
                  decoration: const InputDecoration(labelText: '地区*'),
                  items: _regions
                      .map(
                        (e) => DropdownMenuItem<int>(
                          value: e.id,
                          child: Text(e.name),
                        ),
                      )
                      .toList(),
                  onChanged: (_loadingRegions || _goodsTypeId == null)
                      ? null
                      : (v) async {
                          setState(() {
                            _regionId = v;
                            _lineId = null;
                            _packageId = null;
                            _lines = [];
                            _packages = [];
                            _monthlyPriceCtl.text = '0';
                          });
                          if (_goodsTypeId != null) {
                            await _loadLines(_goodsTypeId!, regionId: v);
                          }
                        },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  value: _lineId,
                  isExpanded: true,
                  key: ValueKey(('_lineId', _lineId)),
                  decoration: const InputDecoration(labelText: '线路*'),
                  items: _lines
                      .map(
                        (e) => DropdownMenuItem<int>(
                          value: e.id,
                          child: Text(e.name),
                        ),
                      )
                      .toList(),
                  onChanged:
                      (_loadingLines ||
                          _goodsTypeId == null ||
                          _regionId == null)
                      ? null
                      : (v) async {
                          setState(() {
                            _lineId = v;
                            _packageId = null;
                            _packages = [];
                            _monthlyPriceCtl.text = '0';
                          });
                          if (_goodsTypeId != null && v != null) {
                            await _loadPackages(_goodsTypeId!, v);
                          }
                        },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  value: _packageId,
                  isExpanded: true,
                  key: ValueKey(('_packageId', _packageId)),
                  decoration: const InputDecoration(labelText: '套餐*'),
                  items: _packages
                      .map(
                        (e) => DropdownMenuItem<int>(
                          value: e.id,
                          child: Text(e.displayName),
                        ),
                      )
                      .toList(),
                  onChanged: (_loadingPackages || _lineId == null)
                      ? null
                      : (v) {
                          setState(() => _packageId = v);
                          _SimplePackage? pkg;
                          for (final it in _packages) {
                            if (it.id == v) {
                              pkg = it;
                              break;
                            }
                          }
                          if (pkg != null) {
                            _monthlyPriceCtl.text = pkg.monthlyPrice.toString();
                          }
                        },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _monthlyPriceCtl,
                  decoration: const InputDecoration(labelText: '价格(月费)'),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _expireAt == null
                            ? '到期时间：未设置'
                            : '到期时间：${_formatLocal(_expireAt!.toIso8601String())}',
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _selectExpireAt,
                      icon: const Icon(Icons.calendar_today),
                      label: const Text('选择'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: Text(
            _submitting
                ? '提交中...'
                : _provision
                ? '下一步'
                : '创建',
          ),
        ),
      ],
    );
  }
}

class _SimpleOption {
  final int id;
  final String label;

  const _SimpleOption({required this.id, required this.label});
}

class _SimpleRegion {
  final int id;
  final String name;

  const _SimpleRegion({required this.id, required this.name});
}

class _SimpleLine {
  final int id;
  final int regionId;
  final String name;

  const _SimpleLine({
    required this.id,
    required this.regionId,
    required this.name,
  });
}

class _SimplePackage {
  final int id;
  final String name;
  final double monthlyPrice;
  final double cores;
  final double memoryGb;

  const _SimplePackage({
    required this.id,
    required this.name,
    required this.monthlyPrice,
    required this.cores,
    required this.memoryGb,
  });

  String get displayName {
    final cpu = cores == cores.roundToDouble()
        ? cores.toInt().toString()
        : cores.toString();
    final mem = memoryGb == memoryGb.roundToDouble()
        ? memoryGb.toInt().toString()
        : memoryGb.toString();
    return '$name（$cpu核${mem}G）';
  }
}

List<Map<String, dynamic>> _readItems(Map<String, dynamic> res) {
  final data = res['data'];
  if (data is List) {
    return data.whereType<Map<String, dynamic>>().toList();
  }
  if (data is Map<String, dynamic> && data['items'] is List) {
    return (data['items'] as List).whereType<Map<String, dynamic>>().toList();
  }
  if (res['items'] is List) {
    return (res['items'] as List).whereType<Map<String, dynamic>>().toList();
  }
  return const [];
}

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is double) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

double _asDouble(dynamic value) {
  if (value == null) return 0.0;
  if (value is num) return value.toDouble();
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    return parsed ?? 0.0;
  }
  return 0.0;
}

String _asString(dynamic value) => value?.toString() ?? '';

String _statusLabel(String status) {
  switch (status) {
    case 'running':
      return '运行中';
    case 'stopped':
      return '已停止';
    case 'provisioning':
      return '开通中';
    case 'reinstalling':
      return '重装中';
    case 'reinstall_failed':
      return '重装失败';
    case 'locked':
      return '已锁定';
    case 'failed':
      return '失败';
    case 'deleting':
      return '删除中';
    default:
      return status.isEmpty ? '未知' : status;
  }
}

Color _statusColor(String status) {
  switch (status) {
    case 'running':
      return const Color(0xFF00875A);
    case 'stopped':
      return const Color(0xFF546E7A);
    case 'provisioning':
    case 'reinstalling':
    case 'deleting':
      return const Color(0xFF0052D9);
    case 'reinstall_failed':
    case 'failed':
      return const Color(0xFFC13430);
    case 'locked':
      return const Color(0xFFB95400);
    default:
      return Colors.black54;
  }
}

String _adminStatusLabel(String status) {
  switch (status) {
    case 'normal':
      return '正常';
    case 'abuse':
      return '滥用';
    case 'fraud':
      return '欺诈';
    case 'locked':
      return '锁定';
    default:
      return status.isEmpty ? '未知' : status;
  }
}

Color _adminStatusColor(String status) {
  switch (status) {
    case 'normal':
      return const Color(0xFF00875A);
    case 'abuse':
      return const Color(0xFFB95400);
    case 'fraud':
      return const Color(0xFFC13430);
    case 'locked':
      return const Color(0xFF546E7A);
    default:
      return Colors.black54;
  }
}

String _formatLocal(String raw) {
  if (raw.isEmpty) return '-';
  final dt = DateTime.tryParse(raw);
  if (dt == null) return raw;
  final local = dt.toLocal();
  return '${local.year}-${_pad2(local.month)}-${_pad2(local.day)} ${_pad2(local.hour)}:${_pad2(local.minute)}:${_pad2(local.second)}';
}

String _pad2(int v) => v.toString().padLeft(2, '0');
