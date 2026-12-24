import '../widgets/console.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';

class SettingsKvScreen extends StatefulWidget {
  final String title;
  final List<String> keyPrefixes;
  final List<String> exactKeys;

  const SettingsKvScreen({
    super.key,
    this.title = '系统设置',
    this.keyPrefixes = const [],
    this.exactKeys = const [],
  });

  @override
  State<SettingsKvScreen> createState() => _SettingsKvScreenState();
}

class _SettingsKvScreenState extends State<SettingsKvScreen> {
  Future<List<SettingItem>>? _future;
  final _keywordController = TextEditingController();
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = context.read<AppState>().apiClient;
    if (client != null) {
      _future ??= _load(client);
    }
  }

  @override
  void dispose() {
    _keywordController.dispose();
    super.dispose();
  }

  Future<List<SettingItem>> _load(client) async {
    final resp = await client.getJson('/admin/api/v1/settings');
    final items = (resp['items'] as List<dynamic>? ?? [])
        .map((e) => SettingItem.fromJson(e as Map<String, dynamic>))
        .toList();
    final prefixes = widget.keyPrefixes
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toList();
    final exactKeys = widget.exactKeys
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final scoped = (prefixes.isEmpty && exactKeys.isEmpty)
        ? items
        : items.where((item) {
            final k = item.key.toLowerCase();
            if (exactKeys.contains(k)) return true;
            for (final p in prefixes) {
              if (k.startsWith(p)) return true;
            }
            return false;
          }).toList();
    return scoped;
  }

  void _refresh() {
    final client = context.read<AppState>().apiClient;
    if (client != null) {
      setState(() {
        _future = _load(client);
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
      actions: [
        IconButton(
          onPressed: _busy ? null : _refresh,
          tooltip: '刷新',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<List<SettingItem>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: OutlinedButton(
              onPressed: _refresh,
              child: const Text('加载失败，点击重试'),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final keyword = _keywordController.text.trim().toLowerCase();
        final items = snapshot.data!
            .where((e) => e.key.toLowerCase().contains(keyword))
            .toList();
        final private = RegExp(
          'secret|token|pass(word|wd)?|key|credential|authorization',
          caseSensitive: false,
        );
        return ListView.builder(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(12),
          itemCount: items.isEmpty ? 2 : items.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: _keywordController,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: '搜索配置键名',
                  ),
                ),
              );
            }
            if (items.isEmpty) return const Notice('暂无匹配的配置项');
            final item = items[index - 1];
            return Material(
              color: Colors.white,
              child: Column(
                children: [
                  ListTile(
                    title: Text(item.key),
                    subtitle: Text(
                      item.value.isEmpty
                          ? '未设置'
                          : private.hasMatch(item.key)
                          ? '••••••••'
                          : item.value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: secondary,
                    ),
                    trailing: const Icon(
                      Icons.edit_outlined,
                      color: blue,
                      size: 20,
                    ),
                    onTap: _busy ? null : () => _edit(item),
                  ),
                  const Divider(indent: 16),
                ],
              ),
            );
          },
        );
      },
    ),
  );
  Future<void> _edit(SettingItem item) async {
    final controller = TextEditingController(text: item.value);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('编辑 ${item.key}'),
        content: TextField(controller: controller, maxLines: 6),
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
    if (ok != true || !mounted) return;
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    setState(() => _busy = true);
    try {
      await client.patchJson(
        '/admin/api/v1/settings',
        body: {'key': item.key, 'value': controller.text},
      );
      if (mounted) _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('配置保存失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class SettingItem {
  final String key;
  final String value;
  final String updatedAt;

  SettingItem({
    required this.key,
    required this.value,
    required this.updatedAt,
  });

  factory SettingItem.fromJson(Map<String, dynamic> json) {
    return SettingItem(
      key: json['key'] as String? ?? '',
      value: json['value'] as String? ?? '',
      updatedAt: json['updated_at']?.toString() ?? '',
    );
  }
}

String _formatLocal(String raw) {
  if (raw.isEmpty) return '';
  final dt = DateTime.tryParse(raw);
  if (dt == null) return raw;
  final local = dt.toLocal();
  return '${local.year}-${_pad2(local.month)}-${_pad2(local.day)} ${_pad2(local.hour)}:${_pad2(local.minute)}';
}

String _pad2(int v) => v.toString().padLeft(2, '0');
