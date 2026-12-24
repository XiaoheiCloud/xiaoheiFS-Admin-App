import 'dart:async';
import '../services/avatar.dart';
import '../widgets/console.dart';
import '../widgets/records.dart';
import '../services/list_query.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../services/api_client.dart';
import 'ticket_detail_screen.dart';

class TicketsScreen extends StatefulWidget {
  const TicketsScreen({super.key});

  @override
  State<TicketsScreen> createState() => _TicketsScreenState();
}

class _TicketsScreenState extends State<TicketsScreen> {
  bool _loading = false, _started = false;
  final photos = <int, String>{};
  int generation = 0;
  String? error;
  List<TicketItem> _items = [];

  String _status = '';
  final _userIdController = TextEditingController();
  final _qController = TextEditingController();

  String _submittedUser = '', _submittedText = '';
  int _page = 1;
  int _pageSize = 20;
  int _total = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _refresh(showSpinner: true);
    }
  }

  @override
  void dispose() {
    _userIdController.dispose();
    _qController.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool showSpinner = false}) async {
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    final current = ++generation;
    setState(() {
      _loading = true;
      error = null;
    });
    try {
      final query = <String, String>{
        'limit': _pageSize.toString(),
        'offset': ((_page - 1) * _pageSize).toString(),
      };
      if (_status.isNotEmpty) query['status'] = _status;
      final userId = _submittedUser;
      if (userId.isNotEmpty) query['user_id'] = userId;
      final q = _submittedText;
      if (q.isNotEmpty) query['q'] = q;
      final resp = await client.getJson('/admin/api/v1/tickets', query: query);
      final items = (resp['items'] as List<dynamic>? ?? [])
          .map((e) => TicketItem.fromJson(e as Map<String, dynamic>))
          .toList();
      if (!mounted || current != generation) return;
      for (final item in items) {
        item.username ??= _names[item.userId];
      }
      unawaited(_attachUsernames(client, items, current));
      _total = (resp['total'] as int?) ?? items.length;
      if (mounted) {
        setState(() {
          _items = items;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted && current == generation) {
        setState(() {
          _loading = false;
          error = readFailure(e, '工单加载失败，请检查网络或筛选条件。');
        });
      }
    }
  }

  final _names = <int, String>{};
  Future<void> _attachUsernames(
    client,
    List<TicketItem> items,
    int current,
  ) async {
    final users = await identities(client, items.map((e) => e.userId));
    if (!mounted || current != generation || users.isEmpty) return;
    for (final item in items) {
      final user = users[item.userId];
      if (user == null) continue;
      photos[item.userId] = userPhoto(client.baseUrl, user);
      item.username = user['username']?.toString() ?? item.username;
      if (item.username != null) _names[item.userId] = item.username!;
    }
    setState(() {});
  }

  void _resetFilters() {
    _status = '';
    _userIdController.clear();
    _qController.clear();
    _submittedText = _submittedUser = '';
    _page = 1;
    _refresh();
  }

  @override
  Widget build(BuildContext context) => Records(
    live: true,
    title: '工单管理',
    page: _page,
    pageSize: _pageSize,
    total: _total,
    busy: _loading,
    error: error,
    refresh: _refresh,
    onPage: (page) {
      _page = page;
      _refresh();
    },
    empty: '暂无符合条件的工单',
    filters: Filters(
      controller: _qController,
      userId: _userIdController,
      hint: '工单号、标题或内容',
      status: _status,
      choices: const {
        '': '全部',
        'open': '待处理',
        'waiting_admin': '待回复',
        'waiting_user': '等用户',
        'closed': '已关闭',
      },
      onStatus: (status) {
        _page = 1;
        _status = status;
        _refresh();
      },
      reset: _resetFilters,
      onSearch: () {
        _submittedUser = _userIdController.text.trim();
        _submittedText = _qController.text.trim();
        _page = 1;
        _refresh();
      },
    ),
    children: [for (final item in _items) _tile(item)],
  );
  Widget _tile(TicketItem item) {
    final meta = _ticketStatusMeta(item.status);
    return RecordCard(
      title: item.subject.isEmpty ? '工单 #${item.id}' : item.subject,
      status: Tag(meta.label, color: meta.color),
      leading: AccountPhoto(
        url: photos[item.userId] ?? '',
        name: item.username ?? '',
      ),
      tap: () => _openDetail(item),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '工单 #${item.id}  ·  ${item.username ?? "用户"}（ID ${item.userId}）',
            style: secondary,
          ),
          const SizedBox(height: 7),
          Text(
            '最近更新　${_formatLocal(item.updatedAt.isEmpty ? item.createdAt : item.updatedAt)}',
            style: caption,
          ),
        ],
      ),
      actions: [
        if (['open', 'waiting_admin'].contains(item.status))
          FilledButton(
            onPressed: () => _openDetail(item),
            child: const Text('处理工单'),
          )
        else
          TextButton(
            onPressed: () => _openDetail(item),
            child: const Text('查看详情 ›'),
          ),
      ],
    );
  }

  Future<void> _openDetail(TicketItem item) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => TicketDetailScreen(ticketId: item.id)),
    );
    if (mounted) _refresh();
  }
}

class TicketItem {
  final int id;
  final int userId;
  final String subject;
  final String status;
  final String createdAt;
  final String updatedAt;
  String? username;

  TicketItem({
    required this.id,
    required this.userId,
    required this.subject,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.username,
  });

  factory TicketItem.fromJson(Map<String, dynamic> json) {
    return TicketItem(
      id: _asInt(json['id']),
      userId: _asInt(json['user_id']),
      subject: json['subject'] as String? ?? '',
      status: json['status'] as String? ?? '',
      createdAt: json['created_at']?.toString() ?? '',
      updatedAt: json['updated_at']?.toString() ?? '',
    );
  }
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
      return const _StatusMeta('待回复', Icons.support_agent, Color(0xFF0052D9));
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

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}
