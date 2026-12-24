import '../widgets/live_refresh.dart';
import '../widgets/console.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../services/avatar.dart';
import 'user_detail_screen.dart';
import 'users_screen.dart';

class TicketDetailScreen extends StatefulWidget {
  final int ticketId;

  const TicketDetailScreen({super.key, required this.ticketId});

  @override
  State<TicketDetailScreen> createState() => _TicketDetailScreenState();
}

class _TicketDetailScreenState extends State<TicketDetailScreen> {
  bool _started = false;
  bool _loading = true;
  bool _busy = false;
  final _messageController = TextEditingController();
  String _replyStatus = '';

  Map<String, dynamic> _ticket = {};
  List<Map<String, dynamic>> _messages = [];
  Map<String, dynamic> _user = {};
  String? _userError;
  List<Map<String, dynamic>> _resources = [];
  final Map<int, Map<String, dynamic>> _vpsDetails = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _loadAll(showSpinner: true);
    }
  }

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LiveRefresh(
    refresh: _busy || _loading
        ? null
        : () => _loadAll(showSpinner: false, background: true),
    child: _page(context),
  );

  Widget _page(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('工单详情')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final status = _ticket['status']?.toString() ?? '';
    final statusMeta = _ticketStatusMeta(status);
    final subject = _ticket['subject']?.toString().isNotEmpty == true
        ? _ticket['subject'] as String
        : '工单 #${_ticket['id'] ?? '-'}';

    return Scaffold(
      appBar: AppBar(
        title: Text(
          subject,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        toolbarHeight: 52,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, size: 22),
            onPressed: _busy ? null : () => _loadAll(showSpinner: false),
          ),
        ],
      ),
      body: Column(
        children: [
          _TicketHeader(
            statusMeta: statusMeta,
            userId: _ticket['user_id']?.toString() ?? '-',
            userName: _user['username']?.toString() ?? '-',
            userEmail: _user['email']?.toString() ?? '-',
            userPhone: _user['phone']?.toString() ?? '-',
            userQq: _user['qq']?.toString() ?? '',
            avatarUrl: userPhoto(
              context.read<AppState>().apiClient?.baseUrl ?? '',
              _user,
            ),
            errorText: _userError,
            onMenuTap: () => _openUserMenu(
              context,
              _user,
              _resources,
              _vpsDetails,
              _openPanel,
              _refreshVps,
              _lockVps,
              _unlockVps,
              _emergencyRenew,
            ),
            createdAt: _ticket['created_at']?.toString() ?? '',
            updatedAt: _ticket['updated_at']?.toString() ?? '',
          ),
          const SizedBox(height: 10),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _loadAll(showSpinner: false),
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                itemCount: _messages.length,
                itemBuilder: (context, index) {
                  final msg = _messages[index];
                  final isAdmin =
                      (msg['sender_role']?.toString() ?? '') == 'admin';
                  return _MessageBubble(
                    message: {
                      ...msg,
                      if (!isAdmin && '${msg['sender_qq'] ?? ''}'.isEmpty)
                        'sender_qq': _user['qq'],
                      if (!isAdmin) 'avatar_url': _user['avatar_url'],
                    },
                    isMe: isAdmin,
                  );
                },
              ),
            ),
          ),
          _ComposerBar(
            busy: _busy,
            controller: _messageController,
            replyStatus: _replyStatus,
            onStatusChanged: (value) =>
                setState(() => _replyStatus = value ?? ''),
            onSend: _sendMessage,
          ),
        ],
      ),
    );
  }

  int _revision = 0;
  Future<void> _loadAll({
    required bool showSpinner,
    bool background = false,
  }) async {
    final revision = ++_revision;
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    if (showSpinner) setState(() => _loading = true);
    try {
      final ticketResp = await client.getJson(
        '/admin/api/v1/tickets/${widget.ticketId}',
      );
      final ticket = ticketResp['ticket'] as Map<String, dynamic>? ?? {};
      final messages = (ticketResp['messages'] as List<dynamic>? ?? [])
          .cast<Map<String, dynamic>>();
      final resources = (ticketResp['resources'] as List<dynamic>? ?? [])
          .cast<Map<String, dynamic>>();
      if (!mounted || revision != _revision) return;
      if (background && _ticket.isNotEmpty) {
        if (!_busy) {
          setState(() {
            _ticket = ticket;
            _messages = messages;
            _resources = resources;
          });
        }
        return;
      }
      Map<String, dynamic> user = {};
      String? userError;
      final userId = _asInt(ticket['user_id']);
      if (userId > 0) {
        try {
          final userResp = await client.getJson('/admin/api/v1/users/$userId');
          user = userResp['user'] is Map<String, dynamic>
              ? userResp['user'] as Map<String, dynamic>
              : (userResp['data'] is Map<String, dynamic>
                    ? userResp['data'] as Map<String, dynamic>
                    : userResp);
        } catch (e) {
          userError = e.toString();
        }
      }
      if (!mounted || revision != _revision) return;
      if (mounted) {
        setState(() {
          _ticket = ticket;
          _messages = messages;
          _resources = resources;
          _user = user;
          _userError = userError;
          _loading = false;
        });
      }
      await _loadResourceDetails(resources);
    } catch (e) {
      if (mounted && revision == _revision && !background) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('加载失败：$e')));
      }
    }
  }

  Future<void> _sendMessage() async {
    if (_busy) return;
    final content = _messageController.text.trim();
    final status = _replyStatus;
    if (status == 'closed' &&
        (!await confirmAction(
              context,
              '回复并关闭工单',
              '发送后将关闭工单 #${widget.ticketId}，确定继续吗？',
            ) ||
            !mounted)) {
      return;
    }
    bool sent = false;
    if (content.isEmpty) return;
    setState(() => _busy = true);
    try {
      final client = context.read<AppState>().apiClient;
      if (client == null) return;
      await client.postJson(
        '/admin/api/v1/tickets/${widget.ticketId}/messages',
        body: {'content': content},
      );
      if (!mounted) return;
      sent = true;
      _messageController.clear();
      _replyStatus = '';
      if (status.isNotEmpty) {
        await client.patchJson(
          '/admin/api/v1/tickets/${widget.ticketId}',
          body: {'status': status},
        );
      }
      await _loadAll(showSpinner: false);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(sent ? '回复已发送，状态或列表更新失败，请刷新核对' : '发送失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadResourceDetails(
    List<Map<String, dynamic>> resources,
  ) async {
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    for (final res in resources) {
      final type = res['resource_type']?.toString() ?? '';
      if (type != 'vps') continue;
      final id = _asInt(res['resource_id']);
      if (id <= 0 || _vpsDetails.containsKey(id)) continue;
      try {
        final detail = await client.getJson('/admin/api/v1/vps/$id');
        if (mounted) {
          setState(() {
            _vpsDetails[id] = detail;
          });
        }
      } catch (_) {
        continue;
      }
    }
  }

  Future<void> _openPanel(int vpsId) async {
    final detail = _vpsDetails[vpsId];
    if (detail == null) return;
    var panel = detail['panel_url_cache']?.toString() ?? '';
    if (panel.isEmpty) {
      final client = context.read<AppState>().apiClient;
      if (client == null) return;
      await client.postJson('/admin/api/v1/vps/$vpsId/refresh');
      try {
        final refreshed = await client.getJson('/admin/api/v1/vps/$vpsId');
        _vpsDetails[vpsId] = refreshed;
        panel = refreshed['panel_url_cache']?.toString() ?? '';
      } catch (_) {}
    }
    if (panel.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('未获取到面板地址')));
      }
      return;
    }
    final uri = Uri.parse(panel);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _refreshVps(int vpsId) async {
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    await client.postJson('/admin/api/v1/vps/$vpsId/refresh');
  }

  Future<void> _lockVps(int vpsId) async {
    if (!await confirmAction(context, '锁定实例', '确定为实例 #$vpsId 执行锁定操作吗？') ||
        !mounted) {
      return;
    }
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    await client.postJson('/admin/api/v1/vps/$vpsId/lock');
  }

  Future<void> _unlockVps(int vpsId) async {
    if (!await confirmAction(context, '解锁实例', '确定为实例 #$vpsId 执行解锁操作吗？') ||
        !mounted) {
      return;
    }
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    await client.postJson('/admin/api/v1/vps/$vpsId/unlock');
  }

  Future<void> _emergencyRenew(int vpsId) async {
    if (!await confirmAction(context, '紧急续费实例', '确定为实例 #$vpsId 执行紧急续费操作吗？') ||
        !mounted) {
      return;
    }
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    await client.postJson('/admin/api/v1/vps/$vpsId/emergency-renew');
  }
}

void _openUserMenu(
  BuildContext context,
  Map<String, dynamic> user,
  List<Map<String, dynamic>> resources,
  Map<int, Map<String, dynamic>> vpsDetails,
  Future<void> Function(int) onOpenPanel,
  Future<void> Function(int) onRefresh,
  Future<void> Function(int) onLock,
  Future<void> Function(int) onUnlock,
  Future<void> Function(int) onEmergency,
) {
  final userId = _asInt(user['id']);
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (context, scrollController) {
          final vpsResources = resources
              .where((r) => (r['resource_type']?.toString() ?? '') == 'vps')
              .toList();
          final expanded = <int, bool>{};
          return StatefulBuilder(
            builder: (context, setLocal) {
              return ListView(
                controller: scrollController,
                padding: const EdgeInsets.all(16),
                children: [
                  Text('用户操作', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  ListTile(
                    leading: const Icon(Icons.person),
                    title: const Text('查看用户详情'),
                    onTap: userId <= 0
                        ? null
                        : () {
                            Navigator.pop(context);
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) =>
                                    UserDetailScreen(userId: userId),
                              ),
                            );
                          },
                  ),
                  ListTile(
                    leading: const Icon(Icons.manage_accounts),
                    title: const Text('打开用户管理'),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const UsersScreen()),
                      );
                    },
                  ),
                  if (vpsResources.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '关联实例',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          '点“更多”展开操作',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: Colors.black54),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ...vpsResources.map((res) {
                      final id = _asInt(res['resource_id']);
                      final detail = vpsDetails[id] ?? {};
                      final isOpen = expanded[id] ?? false;
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '实例 #$id · ${res['resource_name'] ?? '-'}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  TextButton.icon(
                                    onPressed: () =>
                                        setLocal(() => expanded[id] = !isOpen),
                                    icon: Icon(
                                      isOpen
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                    ),
                                    label: const Text('更多'),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '地区 ${detail['region'] ?? '-'} · 套餐 ${detail['package_name'] ?? '-'}',
                              ),
                              Text(
                                '状态 ${detail['status'] ?? '-'} · 到期 ${_formatLocal(detail['expire_at']?.toString() ?? '')}',
                              ),
                              if (isOpen) ...[
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    OutlinedButton(
                                      onPressed: () => onOpenPanel(id),
                                      child: const Text('登录面板'),
                                    ),
                                    OutlinedButton(
                                      onPressed: () => onRefresh(id),
                                      child: const Text('刷新实例'),
                                    ),
                                    OutlinedButton(
                                      onPressed: () => onEmergency(id),
                                      child: const Text('紧急续费'),
                                    ),
                                    TextButton(
                                      onPressed: () => onLock(id),
                                      child: const Text('锁定'),
                                    ),
                                    TextButton(
                                      onPressed: () => onUnlock(id),
                                      child: const Text('解锁'),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ],
              );
            },
          );
        },
      ),
    ),
  );
}

class _TicketHeader extends StatelessWidget {
  final _StatusMeta statusMeta;
  final String userId;
  final String userName;
  final String userEmail;
  final String userPhone;
  final String userQq;
  final String avatarUrl;
  final String? errorText;
  final VoidCallback onMenuTap;
  final String createdAt;
  final String updatedAt;

  const _TicketHeader({
    required this.statusMeta,
    required this.userId,
    required this.userName,
    required this.userEmail,
    required this.userPhone,
    required this.userQq,
    required this.avatarUrl,
    required this.onMenuTap,
    required this.createdAt,
    required this.updatedAt,
    this.errorText,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    child: Column(
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          onTap: onMenuTap,
          leading: AccountPhoto(url: avatarUrl, radius: 18),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  userName.isEmpty ? '用户 #$userId' : userName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                ),
              ),
              Tag(statusMeta.label, color: statusMeta.color),
            ],
          ),
          subtitle: Text(
            'ID $userId   ·   ${_formatLocal(updatedAt.isEmpty ? createdAt : updatedAt)}',
            style: caption,
          ),
          trailing: const Icon(Icons.more_horiz, color: blue),
        ),
        if ([
          userEmail,
          userPhone,
          userQq,
        ].any((v) => v.isNotEmpty && v != '-' && v != '—'))
          ExpansionTile(
            title: const Text('客户联系方式', style: caption),
            dense: true,
            minTileHeight: 36,
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            children: [
              InfoLine('邮箱', userEmail, copy: true),
              InfoLine('手机', userPhone, copy: true),
              InfoLine('QQ', userQq, copy: true),
            ],
          ),
        if (errorText?.isNotEmpty == true) Notice(errorText!, warning: true),
        const Divider(height: 1),
      ],
    ),
  );
}

class _MessageBubble extends StatelessWidget {
  final Map<String, dynamic> message;
  final bool isMe;

  const _MessageBubble({required this.message, required this.isMe});

  @override
  Widget build(BuildContext context) {
    final qq = message['sender_qq']?.toString() ?? '';
    final avatar = resolveAvatarUrl(
      baseUrl: context.read<AppState>().apiClient?.baseUrl ?? '',
      qq: qq,
      avatarUrl: (message['sender_avatar_url'] ?? message['avatar_url'])
          ?.toString(),
    );
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bg = isMe ? blue : colorScheme.surface;
    final fg = isMe ? Colors.white : colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: isMe
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        children: [
          if (!isMe) AccountPhoto(url: avatar, radius: 16),
          if (!isMe) const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: isMe
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 340),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.only(
                        topLeft: const Radius.circular(12),
                        topRight: const Radius.circular(12),
                        bottomLeft: Radius.circular(isMe ? 12 : 4),
                        bottomRight: Radius.circular(isMe ? 4 : 12),
                      ),
                      border: Border.all(
                        color: colorScheme.outlineVariant.withOpacity(0.5),
                      ),
                    ),
                    child: Text(
                      message['content']?.toString() ?? '',
                      style: TextStyle(color: fg, height: 1.45, fontSize: 14),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${isMe ? '管理员' : '用户'} · ${_formatLocal(message['created_at']?.toString() ?? '')}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          if (isMe) const SizedBox(width: 8),
          if (isMe) AccountPhoto(url: avatar, radius: 16),
        ],
      ),
    );
  }
}

class _ComposerBar extends StatelessWidget {
  final bool busy;
  final TextEditingController controller;
  final String replyStatus;
  final ValueChanged<String?> onStatusChanged;
  final VoidCallback onSend;

  const _ComposerBar({
    required this.busy,
    required this.controller,
    required this.replyStatus,
    required this.onStatusChanged,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              enabled: !busy,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(hintText: '输入回复内容…'),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: replyStatus,
                      style: const TextStyle(
                        fontFamily: 'Roboto',
                        color: ink,
                        fontSize: 13,
                      ),
                      items: [
                        for (final e in const {
                          '': '回复后保持状态',
                          'open': '设为待处理',
                          'waiting_user': '等待用户回复',
                          'waiting_admin': '等待管理员回复',
                          'closed': '回复并关闭工单',
                        }.entries)
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: busy ? null : onStatusChanged,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: controller,
                  builder: (_, value, _) => FilledButton.icon(
                    onPressed: busy || value.text.trim().isEmpty
                        ? null
                        : onSend,
                    icon: const Icon(Icons.send_outlined, size: 17),
                    label: Text(busy ? '发送中' : '发送'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _StatusMeta {
  final String label;
  final IconData icon;
  final Color color;

  const _StatusMeta(this.label, this.icon, this.color);
}

_StatusMeta _ticketStatusMeta(String status) {
  switch (status) {
    case 'open':
      return const _StatusMeta('待处理', Icons.report, Color(0xFF0052D9));
    case 'waiting_user':
      return const _StatusMeta(
        '等待用户',
        Icons.hourglass_bottom,
        Color(0xFFB95400),
      );
    case 'waiting_admin':
      return const _StatusMeta('处理中', Icons.support_agent, Color(0xFF0052D9));
    case 'closed':
      return const _StatusMeta('已关闭', Icons.check_circle, Color(0xFF00875A));
    default:
      return _StatusMeta(
        status.isEmpty ? '未知' : status,
        Icons.info,
        const Color(0xFF546E7A),
      );
  }
}

String _formatLocal(String raw) {
  if (raw.isEmpty) return '-';
  final dt = DateTime.tryParse(raw);
  if (dt == null) return raw;
  final local = dt.toLocal();
  return '${local.year}-${_pad2(local.month)}-${_pad2(local.day)} ${_pad2(local.hour)}:${_pad2(local.minute)}';
}

String _pad2(int v) => v.toString().padLeft(2, '0');

String _qqAvatar(String baseUrl, String qq) {
  if (qq.isEmpty) return '';
  return resolveAvatarUrl(baseUrl: baseUrl, qq: qq);
}

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}
