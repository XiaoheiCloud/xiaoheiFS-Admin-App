import 'dart:async';
import '../services/avatar.dart';
import '../services/list_query.dart';
import '../widgets/records.dart';
import '../widgets/console.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../services/api_client.dart';

class WalletOrdersScreen extends StatefulWidget {
  const WalletOrdersScreen({super.key});

  @override
  State<WalletOrdersScreen> createState() => _WalletOrdersScreenState();
}

class _WalletOrdersScreenState extends State<WalletOrdersScreen> {
  Future<List<WalletOrderItem>>? _future;
  bool _loading = false;
  List<WalletOrderItem> _last = [];
  final people = <int, Map>{};
  int generation = 0;
  final saving = <int>{};

  final _userIdController = TextEditingController();
  String _status = '';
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

  @override
  void dispose() {
    _userIdController.dispose();
    super.dispose();
  }

  Future<List<WalletOrderItem>> _load(client) async {
    final current = ++generation;
    _loading = true;
    try {
      final userId = _userIdController.text.trim();
      final status = _status;
      if (userId.isNotEmpty && (int.tryParse(userId) ?? 0) <= 0) {
        throw const FormatException('请输入有效的用户 ID');
      }
      // ListUserOrders ignores status. Filter that user's complete result.
      final result = await listQuery<WalletOrderItem>(
        client,
        '/admin/api/v1/wallet/orders',
        WalletOrderItem.fromJson,
        limit: _pageSize,
        offset: (_page - 1) * _pageSize,
        query: {
          if (userId.isNotEmpty) 'user_id': userId,
          if (userId.isEmpty && status.isNotEmpty) 'status': status,
        },
        matches: userId.isNotEmpty && status.isNotEmpty
            ? (item) => item.status == status
            : null,
        cancelled: () => !mounted || current != generation,
      );
      if (current != generation || !mounted) return [];
      unawaited(
        identities(client, result.items.map((e) => e.userId)).then((rows) {
          if (mounted && generation == current && rows.isNotEmpty) {
            setState(() => people.addAll(rows));
          }
        }),
      );
      _last = result.items;
      _total = result.total;
      return result.items;
    } finally {
      if (mounted && current == generation) setState(() => _loading = false);
    }
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final client = context.read<AppState>().apiClient;
    if (client != null) {
      setState(() {
        _future = _load(client);
      });
    }
    try {
      await _future;
    } catch (_) {
      /* The list shows failures. */
    }
  }

  void _reset() {
    _status = '';
    _userIdController.clear();
    _page = 1;
    _refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('钱包订单')),
    body: FutureBuilder<List<WalletOrderItem>>(
      future: _future,
      builder: (_, snap) => Records(
        live: true,
        title: '收支审核',
        page: _page,
        pageSize: _pageSize,
        total: _total,
        busy: _loading,
        error: snap.error is FormatException
            ? '请输入有效的用户 ID'
            : snap.hasError
            ? readFailure(snap.error, '钱包订单加载失败')
            : null,
        refresh: _refresh,
        onPage: (n) {
          _page = n;
          _refresh();
        },
        filters: Filters(
          controller: _userIdController,
          hint: '输入用户 ID',
          onSearch: () {
            _page = 1;
            _refresh();
          },
          reset: _reset,
          status: _status,
          choices: const {
            '': '全部',
            'pending_review': '待审核',
            'approved': '已通过',
            'rejected': '已拒绝',
            'pending_payment': '待支付',
          },
          onStatus: (v) {
            _status = v;
            _page = 1;
            _refresh();
          },
        ),
        children: [for (final item in snap.data ?? _last) _tile(item)],
      ),
    ),
  );
  Widget _tile(WalletOrderItem item) {
    final amount = '¥${item.amount.toStringAsFixed(2)}';
    final type = _typeText(item.type);
    final user = people[item.userId] ?? {};
    final name = '${user['username'] ?? "用户 #${item.userId}"}';
    final photo = AccountPhoto(
      url: userPhoto(context.read<AppState>().apiClient?.baseUrl ?? '', user),
      name: name,
    );
    return RecordCard(
      leading: photo,
      title: '$type  #${item.id}',
      status: Tag(_statusText(item.status), color: _statusColor(item.status)),
      tap: () => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('$type订单 #${item.id}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                photo,
                InfoLine('用户名', name),
                InfoLine('用户 ID', '${item.userId}'),
                InfoLine('金额', amount),
                InfoLine('状态', _statusText(item.status)),
                InfoLine('申请时间', _formatLocal(item.createdAt)),
                InfoLine('备注', item.note),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            amount,
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 5),
          Text('$name  ·  ${_formatLocal(item.createdAt)}', style: secondary),
          if (item.note.isNotEmpty) InfoLine('备注', item.note),
        ],
      ),
      actions: [
        if (item.status == 'pending_review') ...[
          OutlinedButton(
            onPressed: saving.contains(item.id)
                ? null
                : () => _review(item, false),
            child: const Text('拒绝'),
          ),
          FilledButton(
            onPressed: saving.contains(item.id)
                ? null
                : () => _review(item, true),
            child: const Text('通过'),
          ),
        ],
      ],
    );
  }

  Future<void> _review(WalletOrderItem row, bool approve) async {
    if (saving.contains(row.id)) return;
    String reason = '';
    final label = approve ? '通过' : '拒绝';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$label${_typeText(row.type)}申请'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              InfoLine('钱包订单', '#${row.id}'),
              InfoLine(
                '用户名',
                '${people[row.userId]?['username'] ?? row.userId}',
              ),
              InfoLine('用户 ID', '${row.userId}'),
              InfoLine('金额', '¥${row.amount.toStringAsFixed(2)}'),
              if (row.note.isNotEmpty) InfoLine('备注', row.note),
              if (!approve)
                TextField(
                  maxLength: 1000,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(hintText: '拒绝原因'),
                  onChanged: (v) => reason = v.trim(),
                ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('确认$label'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true || !saving.add(row.id)) return;
    setState(() {});
    try {
      final client = context.read<AppState>().apiClient;
      if (client == null) return;
      await client.postJson(
        '/admin/api/v1/wallet/orders/${row.id}/${approve ? "approve" : "reject"}',
        body: approve ? null : {'reason': reason},
      );
      await _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('审核失败，$e')));
      }
    } finally {
      if (mounted) setState(() => saving.remove(row.id));
    }
  }
}

class WalletOrderItem {
  final int id;
  final int userId;
  final String type;
  final String status;
  final double amount;
  final String note;
  final String createdAt;

  WalletOrderItem({
    required this.id,
    required this.userId,
    required this.type,
    required this.status,
    required this.amount,
    required this.note,
    required this.createdAt,
  });

  factory WalletOrderItem.fromJson(Map<String, dynamic> json) {
    return WalletOrderItem(
      id: json['id'] as int? ?? 0,
      userId: json['user_id'] as int? ?? 0,
      type: json['type'] as String? ?? '',
      status: json['status'] as String? ?? '',
      amount: (json['amount'] as num?)?.toDouble() ?? 0,
      note: json['note'] as String? ?? '',
      createdAt: json['created_at']?.toString() ?? '',
    );
  }
}

String _typeText(String type) {
  switch (type) {
    case 'recharge':
      return '充值';
    case 'withdraw':
      return '提现';
    case 'refund':
      return '退款';
    default:
      return type;
  }
}

String _statusText(String status) {
  switch (status) {
    case 'pending_payment':
      return '待支付';
    case 'canceled':
      return '已取消';
    case 'pending_review':
      return '待审核';
    case 'approved':
      return '已通过';
    case 'rejected':
      return '已拒绝';
    default:
      return status;
  }
}

Color _statusColor(String status) {
  switch (status) {
    case 'pending_review':
      return const Color(0xFFB95400);
    case 'approved':
      return const Color(0xFF00875A);
    case 'rejected':
      return const Color(0xFFC13430);
    default:
      return Colors.black54;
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
