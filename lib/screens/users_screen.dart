import 'dart:math' as math;
import '../widgets/console.dart';
import '../widgets/records.dart';
import '../services/list_query.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../services/api_client.dart';
import '../services/avatar.dart';
import 'user_detail_screen.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  ApiClient? _client;
  bool _loading = false;
  List<UserItem> _items = [];

  final _keywordController = TextEditingController();
  String _statusFilter = '';
  int _page = 1;
  int _pageSize = 20;
  int _total = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = context.read<AppState>().apiClient;
    if (client?.baseUrl != _client?.baseUrl ||
        client?.apiKey != _client?.apiKey ||
        client?.token != _client?.token) {
      _client = client;
      if (client != null) {
        _load(client, showSpinner: _items.isEmpty);
      }
    }
  }

  @override
  void dispose() {
    _keywordController.dispose();
    super.dispose();
  }

  int generation = 0;
  String? error;
  Future<void> _load(ApiClient client, {bool showSpinner = false}) async {
    final current = ++generation;
    final key = _keywordController.text.trim().toLowerCase();
    final status = _statusFilter;
    setState(() {
      _loading = true;
      error = null;
    });
    try {
      final result = await listQuery<UserItem>(
        client,
        '/admin/api/v1/users',
        UserItem.fromJson,
        limit: _pageSize,
        offset: (_page - 1) * _pageSize,
        cancelled: () => !mounted || generation != current,
        matches: status.isEmpty && key.isEmpty
            ? null
            : (e) =>
                  e.role != 'admin' &&
                  (status.isEmpty || e.status == status) &&
                  (key.isEmpty ||
                      [
                        e.username,
                        e.email,
                        e.phone,
                        e.qq,
                        e.id.toString(),
                      ].any((v) => v.toLowerCase().contains(key))),
      );
      if (mounted && current == generation) {
        setState(() {
          _items = result.items.where((e) => e.role != 'admin').toList();
          _total = result.total;
        });
      }
    } catch (e) {
      if (mounted && current == generation) {
        setState(() => error = readFailure(e, '用户加载失败，请检查网络和管理权限。'));
      }
    } finally {
      if (mounted && current == generation) setState(() => _loading = false);
    }
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final client = context.read<AppState>().apiClient;
    if (client != null) await _load(client);
  }

  void _resetFilters() {
    _statusFilter = '';
    _keywordController.clear();
    _page = 1;
    _refresh();
  }

  @override
  Widget build(BuildContext context) => Records(
    title: '用户管理',
    busy: _loading,
    error: error,
    page: _page,
    pageSize: _pageSize,
    total: _total,
    refresh: _refresh,
    onPage: (n) {
      _page = n;
      _refresh();
    },
    create: FilledButton.icon(
      icon: const Icon(Icons.add, size: 17),
      onPressed: _openCreate,
      label: const Text('新建用户'),
    ),
    filters: Filters(
      controller: _keywordController,
      hint: '用户名、联系方式或 ID',
      status: _statusFilter,
      choices: const {
        '': '全部',
        'active': '正常',
        'pending': '待审核',
        'blocked': '已禁用',
      },
      onStatus: (v) {
        _statusFilter = v;
        _page = 1;
        _refresh();
      },
      onSearch: () {
        _page = 1;
        _refresh();
      },
      reset: _resetFilters,
    ),
    empty: '暂无符合条件的用户',
    children: [for (final user in _items) _tile(user)],
  );
  Widget _tile(UserItem item) {
    final url = userPhoto(_client?.baseUrl ?? '', {
      'qq': item.qq,
      'email': item.email,
      'avatar_url': item.avatarUrl,
    });
    final state = item.status == 'active' ? '禁用' : '启用';
    return RecordCard(
      leading: AccountPhoto(url: url, radius: 17, name: item.username),
      title: item.username,
      status: Tag(item.statusLabel, color: item.statusColor),
      tap: () => _openDetail(item),
      content: Column(
        children: [
          InfoLine('用户 ID', '${item.id}', copy: true),
          InfoLine('电子邮箱', item.email),
          InfoLine('手机号码', item.phone),
        ],
      ),
      actions: [
        PopupMenuButton<String>(
          tooltip: '用户操作',
          onSelected: (v) async {
            try {
              switch (v) {
                case '重置密码':
                  await _openReset(item);
                case '以用户身份登录':
                  if (await confirmAction(
                        context,
                        v,
                        '将以 ${item.username} 的身份打开用户控制台。',
                      ) &&
                      mounted) {
                    await _impersonate(item);
                  }
                default:
                  if (await confirmAction(
                        context,
                        '$state账号',
                        '确认$state ${item.username}（ID ${item.id}）吗？',
                        destructive: state == '禁用',
                      ) &&
                      mounted) {
                    await _toggleStatus(item);
                  }
              }
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('操作失败，$e')));
              }
            }
          },
          itemBuilder: (_) => [
            for (final label in ['重置密码', '以用户身份登录', state])
              PopupMenuItem(
                value: label,
                child: Text(
                  label,
                  style: TextStyle(color: label == '禁用' ? danger : ink),
                ),
              ),
          ],
          icon: const Icon(Icons.more_horiz),
        ),
        TextButton(onPressed: () => _openEdit(item), child: const Text('编辑')),
        OutlinedButton(
          onPressed: () => _openDetail(item),
          child: const Text('用户详情'),
        ),
      ],
    );
  }

  Future<void> _openDetail(UserItem item) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => UserDetailScreen(userId: item.id)),
    );
    if (changed == true) _refresh();
  }

  Future<void> _openCreate() async {
    final qqController = TextEditingController();
    final username = TextEditingController();
    final email = TextEditingController();
    final password = TextEditingController(text: _randomPassword());
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('创建用户'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: qqController,
              decoration: const InputDecoration(labelText: 'QQ 号'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: username,
              decoration: const InputDecoration(labelText: '用户名'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: email,
              decoration: const InputDecoration(labelText: '邮箱'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: password,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: '密码'),
                  ),
                ),
                const SizedBox(width: 4),
                OutlinedButton(
                  onPressed: () => password.text = _randomPassword(),
                  child: const Text('随机生成'),
                ),
              ],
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
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (ok == true) {
      final client = context.read<AppState>().apiClient;
      if (client == null) return;
      final qq = qqController.text.trim();
      final resolvedUsername = username.text.trim().isNotEmpty
          ? username.text.trim()
          : (qq.isNotEmpty ? qq : '');
      final resolvedEmail = email.text.trim().isNotEmpty
          ? email.text.trim()
          : (qq.isNotEmpty ? '$qq@qq.com' : '');
      final resolvedPassword = password.text.isNotEmpty
          ? password.text
          : _randomPassword();
      if (resolvedUsername.isEmpty || resolvedPassword.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('用户名或密码不能为空')));
        }
        return;
      }
      try {
        await client.postJson(
          '/admin/api/v1/users',
          body: {
            'username': resolvedUsername,
            'email': resolvedEmail,
            'password': resolvedPassword,
            'qq': qq,
          },
        );
        if (!mounted) return;
        final apiUrl = context.read<AppState>().session?.apiUrl ?? '';
        final clip = [
          '账号：$resolvedUsername',
          '密码：$resolvedPassword',
          '登录地址：$apiUrl',
        ].join('\n');
        final copy = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('用户创建成功'),
            content: Text(
              '账号：$resolvedUsername\n如需将账号和初始密码发给用户，请选择复制。关闭后将无法再次查看密码。',
            ),
            actions: [
              OutlinedButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('关闭'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('复制账号和密码'),
              ),
            ],
          ),
        );
        if (copy == true) {
          await Clipboard.setData(ClipboardData(text: clip));
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('已复制账号信息')));
          }
        }
        if (!mounted) return;
        _page = 1;
        _refresh();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('创建失败：$e')));
        }
      }
    }
  }

  Future<void> _openEdit(UserItem item) async {
    final username = TextEditingController(text: item.username);
    final email = TextEditingController(text: item.email);
    final qq = TextEditingController(text: item.qq);
    final avatar = TextEditingController(text: item.avatarUrl);
    String status = item.status.isEmpty ? 'active' : item.status;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('编辑用户'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              TextField(
                controller: username,
                decoration: const InputDecoration(labelText: '用户名'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: email,
                decoration: const InputDecoration(labelText: '邮箱'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: qq,
                decoration: const InputDecoration(labelText: 'QQ'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: avatar,
                decoration: const InputDecoration(labelText: '头像 URL'),
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                value: status,
                items: const [
                  DropdownMenuItem(value: 'active', child: Text('active')),
                  DropdownMenuItem(value: 'blocked', child: Text('blocked')),
                ],
                onChanged: (value) => status = value ?? status,
                decoration: const InputDecoration(labelText: '状态'),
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
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (ok == true) {
      final client = context.read<AppState>().apiClient;
      if (client == null) return;
      await client.patchJson(
        '/admin/api/v1/users/${item.id}',
        body: {
          'username': username.text.trim(),
          'email': email.text.trim(),
          'qq': qq.text.trim(),
          'avatar': avatar.text.trim(),
          'status': status,
        },
      );
      _refresh();
    }
  }

  Future<void> _openReset(UserItem item) async {
    final password = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('重置密码 · ${item.username}'),
        content: TextField(
          controller: password,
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
    if (ok == true && mounted) {
      if (password.text.trim().isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('新密码不能为空')));
        return;
      }
      final client = context.read<AppState>().apiClient;
      if (client == null) return;
      await client.postJson(
        '/admin/api/v1/users/${item.id}/reset-password',
        body: {'password': password.text},
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已重置密码')));
    }
  }

  Future<void> _toggleStatus(UserItem item) async {
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    final status = item.status == 'active' ? 'blocked' : 'active';
    await client.patchJson(
      '/admin/api/v1/users/${item.id}/status',
      body: {'status': status},
    );
    _refresh();
  }

  Future<void> _impersonate(UserItem item) async {
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    final resp = await client.postJson(
      '/admin/api/v1/users/${item.id}/impersonate',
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
}

Uri _buildImpersonateConsoleUri(String rawBaseUrl, String token) {
  final normalized = rawBaseUrl.endsWith('/')
      ? rawBaseUrl.substring(0, rawBaseUrl.length - 1)
      : rawBaseUrl;
  return Uri.parse(
    '$normalized/console#impersonate_token=${Uri.encodeComponent(token)}',
  );
}

class UserItem {
  final int id;
  final String username;
  final String email;
  final String phone;
  final String role;
  final String status;
  final String qq;
  final String avatarUrl;

  UserItem({
    required this.id,
    required this.username,
    required this.email,
    required this.phone,
    required this.role,
    required this.status,
    required this.qq,
    required this.avatarUrl,
  });

  factory UserItem.fromJson(Map<String, dynamic> json) {
    return UserItem(
      id: _asInt(json['id']),
      username: json['username'] as String? ?? '未知用户',
      email: json['email'] as String? ?? '',
      phone: json['phone'] as String? ?? '',
      role: json['role'] as String? ?? '',
      status: json['status'] as String? ?? '',
      qq: json['qq']?.toString() ?? '',
      avatarUrl: json['avatar_url'] as String? ?? '',
    );
  }

  String get contact {
    if (phone.isNotEmpty) return phone;
    if (email.isNotEmpty) return email;
    return '未填写';
  }

  String get roleLabel {
    if (role == 'admin') return '管理员';
    return '用户';
  }

  String get statusLabel {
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

  Color get statusColor {
    switch (status) {
      case 'active':
        return const Color(0xFF00875A);
      case 'pending':
        return const Color(0xFFB95400);
      case 'blocked':
        return const Color(0xFFC13430);
      default:
        return Colors.black54;
    }
  }
}

String _randomPassword() {
  const chars = 'ABCDEFGHJKMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789';
  final random = math.Random.secure();
  return List.generate(16, (_) => chars[random.nextInt(chars.length)]).join();
}

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}
