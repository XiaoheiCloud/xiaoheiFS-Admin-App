import '../widgets/records.dart';
import '../widgets/console.dart';
import '../services/list_query.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';

class ApiKeysScreen extends StatefulWidget {
  const ApiKeysScreen({super.key});

  @override
  State<ApiKeysScreen> createState() => _ApiKeysScreenState();
}

class _ApiKeysScreenState extends State<ApiKeysScreen> {
  Future<List<ApiKeyItem>>? _future;
  int generation = 0;

  int _page = 1;
  int _pageSize = 20;
  int _total = 0;
  String _status = '';
  final _keywordController = TextEditingController();

  List<PermissionGroupItem> _permissionGroups = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = context.read<AppState>().apiClient;
    if (client != null) {
      _future = _load(client);
      _loadPermissionGroups(client);
    }
  }

  @override
  void dispose() {
    _keywordController.dispose();
    super.dispose();
  }

  Future<void> _loadPermissionGroups(client) async {
    try {
      final resp = await client.getJson('/admin/api/v1/permission-groups');
      final items = (resp['items'] as List<dynamic>? ?? [])
          .map((e) => PermissionGroupItem.fromJson(e as Map<String, dynamic>))
          .toList();
      if (mounted) {
        setState(() => _permissionGroups = items);
      }
    } catch (_) {}
  }

  String _permissionGroupName(int? id) {
    if (id == null) return '-';
    for (final g in _permissionGroups) {
      if (g.id == id) return g.name.isEmpty ? '-' : g.name;
    }
    return '-';
  }

  Future<List<ApiKeyItem>> _load(client) async {
    final current = ++generation,
        key = _keywordController.text.trim().toLowerCase(),
        status = _status;
    final data = await listQuery<ApiKeyItem>(
      client,
      '/admin/api/v1/api-keys',
      ApiKeyItem.fromJson,
      limit: _pageSize,
      offset: (_page - 1) * _pageSize,
      cancelled: () => !mounted || current != generation,
      matches: key.isEmpty && status.isEmpty
          ? null
          : (item) =>
                (status.isEmpty || status == item.status) &&
                (item.name.toLowerCase().contains(key) ||
                    item.keyHash.toLowerCase().contains(key)),
    );
    if (mounted && current == generation) _total = data.total;
    return data.items;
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
      /* FutureBuilder displays the error. */
    }
  }

  void _reset() {
    _status = '';
    _keywordController.clear();
    _page = 1;
    _refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('API 密钥')),
    body: FutureBuilder<List<ApiKeyItem>>(
      future: _future,
      builder: (context, snapshot) {
        void search() {
          _page = 1;
          _refresh();
        }

        return Records(
          title: '密钥管理',
          page: _page,
          total: _total,
          pageSize: _pageSize,
          busy: snapshot.connectionState == ConnectionState.waiting,
          error: snapshot.hasError ? '密钥加载失败，请重试' : null,
          refresh: _refresh,
          onPage: (n) {
            _page = n;
            _refresh();
          },
          create: FilledButton.icon(
            onPressed: _createKey,
            icon: const Icon(Icons.add),
            label: const Text('新建密钥'),
          ),
          filters: Filters(
            controller: _keywordController,
            hint: '名称或密钥摘要',
            onSearch: search,
            status: _status,
            choices: const {'': '全部', 'active': '启用', 'disabled': '禁用'},
            onStatus: (v) {
              _status = v;
              search();
            },
            reset: _reset,
          ),
          children: [
            for (final item in snapshot.data ?? <ApiKeyItem>[])
              Panel(
                title: item.name.isEmpty ? '密钥 #${item.id}' : item.name,
                action: Tag(
                  item.status == 'active' ? '已启用' : '已禁用',
                  color: item.status == 'active' ? success : muted,
                ),
                child: Column(
                  children: [
                    InfoLine(
                      '权限组',
                      _permissionGroupName(item.permissionGroupId),
                    ),
                    InfoLine('密钥摘要', item.keyHash, copy: true),
                    InfoLine('创建时间', item.createdAt),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton(
                        onPressed: () => _toggle(item),
                        child: Text(item.status == 'active' ? '禁用' : '启用'),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    ),
  );
  Future<void> _createKey() async {
    final nameCtl = TextEditingController();
    int? permissionGroupId;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('新建 API 密钥'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtl,
              decoration: const InputDecoration(labelText: '名称'),
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<int>(
              isExpanded: true,
              value: permissionGroupId,
              items: _permissionGroups
                  .map(
                    (g) => DropdownMenuItem<int>(
                      value: g.id,
                      child: Text(g.name.isEmpty ? g.id.toString() : g.name),
                    ),
                  )
                  .toList(),
              onChanged: (v) => permissionGroupId = v,
              decoration: const InputDecoration(labelText: '权限组'),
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
    if (ok != true) return;
    if (_permissionGroups.isNotEmpty && permissionGroupId == null) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请先选择权限组')));
      }
      return;
    }
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    final resp = await client.postJson(
      '/admin/api/v1/api-keys',
      body: {
        'name': nameCtl.text.trim(),
        'permission_group_id': permissionGroupId,
        'scopes': [],
      },
    );
    final apiKey = resp['api_key'] as String?;
    if (context.mounted && apiKey != null) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('API Key'),
          content: SelectableText(apiKey),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: apiKey));
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('已复制')));
                }
              },
              child: const Text('复制'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('确定'),
            ),
          ],
        ),
      );
    }
    _refresh();
  }

  Future<void> _toggle(ApiKeyItem item) async {
    final next = item.status == 'active' ? 'disabled' : 'active';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('切换状态'),
        content: Text('确认将 ${item.name} 设为 $next ?'),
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
    if (ok != true) return;
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    await client.patchJson(
      '/admin/api/v1/api-keys/${item.id}',
      body: {'status': next},
    );
    _refresh();
  }
}

class ApiKeyItem {
  final int id;
  final String name;
  final String keyHash;
  final String status;
  final int? permissionGroupId;
  final String createdAt;

  ApiKeyItem({
    required this.id,
    required this.name,
    required this.keyHash,
    required this.status,
    required this.permissionGroupId,
    required this.createdAt,
  });

  factory ApiKeyItem.fromJson(Map<String, dynamic> json) {
    return ApiKeyItem(
      id: json['id'] as int? ?? 0,
      name: json['name'] as String? ?? '',
      keyHash: json['key_hash'] as String? ?? '',
      status: json['status'] as String? ?? '',
      permissionGroupId: json['permission_group_id'] as int?,
      createdAt: json['created_at']?.toString() ?? '',
    );
  }
}

class PermissionGroupItem {
  final int id;
  final String name;

  PermissionGroupItem({required this.id, required this.name});

  factory PermissionGroupItem.fromJson(Map<String, dynamic> json) {
    return PermissionGroupItem(
      id: json['id'] as int? ?? 0,
      name: json['name'] as String? ?? '',
    );
  }
}
