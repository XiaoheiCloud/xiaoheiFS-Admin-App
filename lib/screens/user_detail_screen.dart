import 'order_detail_screen.dart';
import '../widgets/console.dart';
import 'package:flutter/material.dart';

import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../services/api_client.dart';
import '../services/avatar.dart';

class UserDetailScreen extends StatefulWidget {
  final int userId;

  const UserDetailScreen({super.key, required this.userId});

  @override
  State<UserDetailScreen> createState() => _UserDetailScreenState();
}

class _UserDetailScreenState extends State<UserDetailScreen> {
  ApiClient? _client;
  bool _loading = true;
  bool _busy = false;
  bool _changed = false;

  Map<String, dynamic> _user = {};
  Map<String, dynamic> _wallet = {};
  List<Map<String, dynamic>> _orders = [];
  List<Map<String, dynamic>> _walletTx = [];
  Map<String, dynamic>? _realname;

  String _realnameStatus = '';
  final _realnameReason = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_client != null) return;
    _client = context.read<AppState>().apiClient;
    if (_client != null) {
      _loadAll();
    }
  }

  @override
  void dispose() {
    _realnameReason.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      final client = _client;
      if (client == null) return;
      final userResp = await client.getJson(
        '/admin/api/v1/users/${widget.userId}',
      );
      final user = Map<String, dynamic>.of(_unwrapUser(userResp));
      final tierId = user['user_tier_group_id'] ?? user['user_tier_id'];
      Future<void> resolveTier() async {
        if (tierId == null || user['user_tier_name'] != null) return;
        user['user_tier_name'] = '用户组 #$tierId';
        try {
          final groups = await client.getJson('/admin/api/v1/user-tiers');
          for (final group
              in (groups['items'] as List? ?? []).whereType<Map>()) {
            if ((group['id'] ?? group['ID']).toString() != tierId.toString()) {
              continue;
            }
            final name = (group['name'] ?? group['Name'] ?? '').toString();
            if (name.isNotEmpty) user['user_tier_name'] = name;
            break;
          }
        } catch (_) {
          /* The role may lack user-tier read access. Keep the ID. */
        }
      }

      final uid = widget.userId.toString();
      final (walletResp, ordersResp, txResp, realnameResp, _) = await (
        client.getJson('/admin/api/v1/wallets/$uid'),
        client.getJson(
          '/admin/api/v1/orders',
          query: {'user_id': uid, 'limit': '20', 'offset': '0'},
        ),
        client.getJson(
          '/admin/api/v1/wallets/$uid/transactions',
          query: {'limit': '20', 'offset': '0'},
        ),
        client.getJson(
          '/admin/api/v1/realname/records',
          query: {'user_id': uid, 'limit': '1', 'offset': '0'},
        ),
        resolveTier(),
      ).wait;
      final realnameItems = (realnameResp['items'] as List<dynamic>? ?? [])
          .cast<Map<String, dynamic>>();

      if (!mounted) return;
      setState(() {
        _user = user;
        _wallet = (walletResp['wallet'] as Map<String, dynamic>?) ?? walletResp;
        _orders = (ordersResp['items'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>();
        _walletTx = (txResp['items'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>();
        _realname = realnameItems.isNotEmpty ? realnameItems.first : null;
        _realnameStatus = _realname?['status']?.toString() ?? '';
        _realnameReason.text = _realname?['reason']?.toString() ?? '';
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('加载失败：$e')));
      }
    }
  }

  Widget _buildRefreshTabList(List<Widget> children) {
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
        children: children,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _user.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('用户详情')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return WillPopScope(
      onWillPop: () async {
        Navigator.pop(context, _changed);
        return false;
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('用户详情'),
          actions: [
            IconButton(icon: const Icon(Icons.refresh), onPressed: _loadAll),
          ],
        ),
        body: DefaultTabController(
          length: 4,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                child: Container(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(
                      color: Theme.of(
                        context,
                      ).colorScheme.outlineVariant.withOpacity(0.5),
                    ),
                  ),
                  child: TabBar(
                    labelColor: Theme.of(context).colorScheme.primary,
                    unselectedLabelColor: Theme.of(
                      context,
                    ).colorScheme.onSurfaceVariant,
                    indicatorColor: Theme.of(context).colorScheme.primary,
                    indicatorSize: TabBarIndicatorSize.tab,
                    labelStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                    unselectedLabelStyle: const TextStyle(fontSize: 11),
                    labelPadding: const EdgeInsets.symmetric(vertical: 6),
                    tabs: const [
                      Tab(text: '概览'),
                      Tab(text: '实名'),
                      Tab(text: '订单'),
                      Tab(text: '钱包'),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _buildRefreshTabList([
                      _UserHeader(
                        user: _user,
                        avatarUrl: _avatarUrl(
                          _user,
                          context.read<AppState>().apiClient?.baseUrl ?? '',
                        ),
                      ),
                      const SizedBox(height: 6),
                      _QuickStatsRow(
                        balance: _wallet['balance'],
                        frozen: _wallet['frozen'],
                        ordersCount: _orders.length,
                        txCount: _walletTx.length,
                      ),
                      const SizedBox(height: 6),
                      _UserInfoPanel(user: _user),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surface,
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(
                            color: Theme.of(
                              context,
                            ).colorScheme.outlineVariant.withOpacity(0.5),
                          ),
                        ),
                        child: _ActionBar(
                          active: _user['status'] == 'active',
                          busy: _busy,
                          onToggle: _toggleStatus,
                          onReset: _resetPassword,
                          onImpersonate: _impersonate,
                        ),
                      ),
                    ]),
                    _buildRefreshTabList([
                      const _SectionHeader(
                        title: '实名认证',
                        icon: Icons.verified_user,
                      ),
                      _RealnameCard(
                        status: _realnameStatus,
                        reasonController: _realnameReason,
                        busy: _busy,
                        hasRecord: _realname != null,
                        onStatusChanged: (value) =>
                            setState(() => _realnameStatus = value),
                        onSubmit: _updateRealname,
                      ),
                    ]),
                    _buildRefreshTabList([
                      _SectionHeader(
                        title: '订单记录',
                        icon: Icons.receipt_long,
                        count: _orders.length,
                      ),
                      if (_orders.isEmpty)
                        const _EmptyLine(text: '暂无订单')
                      else
                        for (final order in _orders)
                          InkWell(
                            onTap: () async {
                              final id = int.tryParse('${order['id']}');
                              if (id == null) return;
                              final changed = await Navigator.of(context)
                                  .push<bool>(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          OrderDetailScreen(orderId: id),
                                    ),
                                  );
                              if (changed == true && mounted) await _loadAll();
                            },
                            child: Row(
                              children: [
                                Expanded(child: _OrderTile(order: order)),
                                const Icon(Icons.chevron_right, color: muted),
                              ],
                            ),
                          ),
                    ]),
                    _buildRefreshTabList([
                      const _SectionHeader(
                        title: '钱包余额',
                        icon: Icons.account_balance_wallet,
                      ),
                      _WalletSummaryCard(
                        balance: _wallet['balance'],
                        frozen: _wallet['frozen'],
                      ),
                      const SizedBox(height: 6),
                      _SectionHeader(
                        title: '钱包记录',
                        icon: Icons.history,
                        count: _walletTx.length,
                      ),
                      if (_walletTx.isEmpty)
                        const _EmptyLine(text: '暂无钱包记录')
                      else
                        ..._walletTx.map((tx) => _WalletTxTile(tx: tx)),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleStatus() async {
    if (_busy) return;
    if (!await confirmAction(
          context,
          '${_user['status'] == 'active' ? '禁用' : '启用'}账号',
          '用户 #${widget.userId} · ${_user['username']}，确认${_user['status'] == 'active' ? '禁用' : '启用'}账号吗？',
        ) ||
        !mounted) {
      return;
    }
    setState(() => _busy = true);
    try {
      final client = _client;
      if (client == null) return;
      final status = _user['status'] == 'active' ? 'blocked' : 'active';
      await client.patchJson(
        '/admin/api/v1/users/${widget.userId}/status',
        body: {'status': status},
      );
      _changed = true;
      await _loadAll();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetPassword() async {
    if (_busy) return;
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重置密码'),
        content: TextField(
          controller: controller,
          obscureText: true,
          decoration: const InputDecoration(labelText: '新密码'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (ok == true) {
      if (controller.text.trim().isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请输入新密码')));
        return;
      }
      setState(() => _busy = true);
      try {
        final client = _client;
        if (client == null) return;
        await client.postJson(
          '/admin/api/v1/users/${widget.userId}/reset-password',
          body: {'password': controller.text},
        );
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已重置密码')));
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _impersonate() async {
    if (_busy) return;
    if (!await confirmAction(
          context,
          '以该用户身份打开控制台',
          '用户 #${widget.userId} · ${_user['username']}，确认以该用户身份打开控制台吗？',
        ) ||
        !mounted) {
      return;
    }
    final client = _client;
    if (client == null) return;
    final resp = await client.postJson(
      '/admin/api/v1/users/${widget.userId}/impersonate',
    );
    final token = resp['access_token'] as String?;
    if (token == null || token.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未获取到用户令牌')));
      return;
    }
    if (!mounted) return;
    final baseUrl = context.read<AppState>().apiClient?.baseUrl ?? '';
    final url = _buildImpersonateConsoleUri(baseUrl, token);
    final opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法打开浏览器，请检查系统设置')));
    }
  }

  Future<void> _updateRealname() async {
    if (_busy || _realname == null) return;
    if (!await confirmAction(
          context,
          '${_realnameStatus == 'verified' ? '通过' : '修改'}实名认证',
          '用户 #${widget.userId} · ${_user['username']}，确认${_realnameStatus == 'verified' ? '通过' : '修改'}实名认证吗？',
        ) ||
        !mounted) {
      return;
    }
    setState(() => _busy = true);
    try {
      final client = _client;
      if (client == null) return;
      await client.patchJson(
        '/admin/api/v1/users/${widget.userId}/realname-status',
        body: {
          'status': _realnameStatus,
          'reason': _realnameReason.text.trim(),
        },
      );
      _changed = true;
      await _loadAll();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _ActionBar extends StatelessWidget {
  final bool busy;
  final bool active;
  final VoidCallback onToggle;
  final VoidCallback onReset;
  final VoidCallback onImpersonate;

  const _ActionBar({
    required this.active,
    required this.busy,
    required this.onToggle,
    required this.onReset,
    required this.onImpersonate,
  });

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 6,
    children: [
      FilledButton(
        onPressed: busy ? null : onImpersonate,
        child: const Text('进入控制台'),
      ),
      OutlinedButton(
        onPressed: busy ? null : onReset,
        child: const Text('重置密码'),
      ),
      TextButton(
        onPressed: busy ? null : onToggle,
        style: TextButton.styleFrom(foregroundColor: active ? danger : blue),
        child: Text(active ? '禁用账号' : '启用账号'),
      ),
    ],
  );
}

class _UserHeader extends StatelessWidget {
  final Map<String, dynamic> user;
  final String avatarUrl;

  const _UserHeader({required this.user, required this.avatarUrl});

  @override
  Widget build(BuildContext context) {
    final status = (user['status'] ?? '').toString();
    return Panel(
      child: Row(
        children: [
          AccountPhoto(url: avatarUrl, radius: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${user['username'] ?? '-'}', style: titleStyle),
                Text('用户 ID  ${user['id'] ?? '-'}', style: caption),
              ],
            ),
          ),
          Tag(
            _statusLabel(status),
            color: _statusColor(status, Theme.of(context).colorScheme),
          ),
        ],
      ),
    );
  }
}

class _QuickStatsRow extends StatelessWidget {
  final dynamic balance;
  final dynamic frozen;
  final int ordersCount;
  final int txCount;

  const _QuickStatsRow({
    required this.balance,
    required this.frozen,
    required this.ordersCount,
    required this.txCount,
  });

  @override
  Widget build(BuildContext context) {
    Widget item(String label, String value) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: caption),
          const SizedBox(height: 4),
          Text(value, style: titleStyle),
        ],
      ),
    );
    return Panel(
      child: Column(
        children: [
          Row(
            children: [
              item('账户余额（元）', _money(balance)),
              item('冻结金额（元）', _money(frozen)),
            ],
          ),
          const Divider(height: 24),
          Row(
            children: [item('近期订单', '$ordersCount'), item('近期流水', '$txCount')],
          ),
        ],
      ),
    );
  }
}

class _UserInfoPanel extends StatelessWidget {
  final Map<String, dynamic> user;
  const _UserInfoPanel({required this.user});
  @override
  Widget build(BuildContext context) => Panel(
    title: '用户资料',
    child: Column(
      children: [
        InfoLine('邮箱', '${user['email'] ?? '-'}', copy: true),
        InfoLine('手机', '${user['phone'] ?? '-'}'),
        InfoLine('QQ', '${user['qq'] ?? '-'}'),
        InfoLine(
          '用户组',
          '${user['user_tier_name'] ?? user['user_tier_id'] ?? '-'}',
        ),
        if (user['user_tier_expire_at'] != null)
          InfoLine('到期时间', _formatLocal('${user['user_tier_expire_at']}')),
        InfoLine(
          '角色',
          user['role'] == 'user' ? '普通用户' : '${user['role'] ?? '-'}',
        ),
        InfoLine('注册时间', _formatLocal('${user['created_at'] ?? ''}')),
      ],
    ),
  );
}

class _WalletSummaryCard extends StatelessWidget {
  final dynamic balance;
  final dynamic frozen;

  const _WalletSummaryCard({required this.balance, required this.frozen});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: colorScheme.outlineVariant.withOpacity(0.5)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _MoneyTile(
              label: '可用余额',
              value: _money(balance),
              color: const Color(0xFF00875A),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _MoneyTile(
              label: '冻结余额',
              value: _money(frozen),
              color: const Color(0xFFB95400),
            ),
          ),
        ],
      ),
    );
  }
}

class _MoneyTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MoneyTile({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '￥$value',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: color.withOpacity(0.8),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final IconData icon;
  final int? count;

  const _SectionHeader({required this.title, required this.icon, this.count});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withOpacity(0.5),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Icon(icon, size: 14, color: colorScheme.primary),
          ),
          const SizedBox(width: 4),
          Text(
            title,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer.withOpacity(0.6),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                count.toString(),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RealnameCard extends StatelessWidget {
  final String status;
  final TextEditingController reasonController;
  final bool busy;
  final bool hasRecord;
  final ValueChanged<String> onStatusChanged;
  final VoidCallback onSubmit;

  const _RealnameCard({
    required this.status,
    required this.reasonController,
    required this.busy,
    required this.hasRecord,
    required this.onStatusChanged,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: colorScheme.outlineVariant.withOpacity(0.5)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: status.isEmpty ? null : status,
                  items: const [
                    DropdownMenuItem(value: 'pending', child: Text('待审核')),
                    DropdownMenuItem(value: 'verified', child: Text('已通过')),
                    DropdownMenuItem(value: 'failed', child: Text('未通过')),
                  ],
                  onChanged: hasRecord
                      ? (value) => onStatusChanged(value ?? '')
                      : null,
                  decoration: const InputDecoration(labelText: '实名状态'),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: TextField(
                  controller: reasonController,
                  decoration: const InputDecoration(labelText: '审核备注（可选）'),
                  enabled: hasRecord,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: hasRecord && !busy ? onSubmit : null,
              child: const Text('更新实名状态'),
            ),
          ),
          if (!hasRecord)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('暂无实名认证记录，无法修改状态'),
            ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final String title;
  final List<String> lines;

  const _InfoCard({required this.title, required this.lines});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 6),
            ...lines.map(
              (line) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(line),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyLine extends StatelessWidget {
  final String text;

  const _EmptyLine({required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(text, style: Theme.of(context).textTheme.bodySmall),
    );
  }
}

class _OrderTile extends StatelessWidget {
  final Map<String, dynamic> order;

  const _OrderTile({required this.order});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final amount = order['total_amount'];
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: colorScheme.outlineVariant.withOpacity(0.5)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: colorScheme.primary.withOpacity(0.1),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Icon(
              Icons.receipt_long,
              color: colorScheme.primary,
              size: 16,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '订单号 ${order['order_no'] ?? order['id'] ?? '-'}',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '状态：${order['status'] ?? '-'}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _formatLocal(order['created_at']?.toString() ?? ''),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '￥${_money(amount)}',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _WalletTxTile extends StatelessWidget {
  final Map<String, dynamic> tx;

  const _WalletTxTile({required this.tx});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: colorScheme.outlineVariant.withOpacity(0.5)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: colorScheme.secondary.withOpacity(0.1),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Icon(
              Icons.account_balance_wallet,
              color: colorScheme.secondary,
              size: 16,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tx['type']?.toString() ?? '-',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  tx['note']?.toString() ?? '-',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _formatLocal(tx['created_at']?.toString() ?? ''),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '￥${_money(tx['amount'])}',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

Color _statusColor(String status, ColorScheme scheme) {
  switch (status) {
    case 'active':
      return const Color(0xFF00875A);
    case 'pending':
      return const Color(0xFFB95400);
    case 'blocked':
      return const Color(0xFFC13430);
    default:
      return scheme.outline;
  }
}

String _statusLabel(String status) {
  switch (status) {
    case 'active':
      return '正常';
    case 'pending':
      return '待审核';
    case 'blocked':
      return '已禁用';
    default:
      return status.isEmpty ? '未知' : status;
  }
}

String _formatLocal(String raw) {
  if (raw.isEmpty) return '';
  final dt = DateTime.tryParse(raw);
  if (dt == null) return raw;
  final local = dt.toLocal();
  return '${local.year}-${_pad2(local.month)}-${_pad2(local.day)} ${_pad2(local.hour)}:${_pad2(local.minute)}:${_pad2(local.second)}';
}

String _pad2(int v) => v.toString().padLeft(2, '0');

String _money(dynamic value) {
  if (value is num) return value.toStringAsFixed(2);
  return value?.toString() ?? '0.00';
}

String _avatarUrl(Map<String, dynamic> user, String baseUrl) {
  return userPhoto(baseUrl, user);
}

Map<String, dynamic> _unwrapUser(Map<String, dynamic> raw) {
  if (raw['user'] is Map<String, dynamic>) {
    return raw['user'] as Map<String, dynamic>;
  }
  if (raw['data'] is Map<String, dynamic>) {
    return raw['data'] as Map<String, dynamic>;
  }
  return raw;
}

Uri _buildImpersonateConsoleUri(String rawBaseUrl, String token) {
  final normalized = rawBaseUrl.endsWith('/')
      ? rawBaseUrl.substring(0, rawBaseUrl.length - 1)
      : rawBaseUrl;
  return Uri.parse(
    '$normalized/console#impersonate_token=${Uri.encodeComponent(token)}',
  );
}
