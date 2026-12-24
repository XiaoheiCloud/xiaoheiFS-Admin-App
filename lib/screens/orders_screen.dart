import 'dart:async';
import '../services/avatar.dart';
import '../widgets/console.dart';
import '../widgets/records.dart';
import '../services/list_query.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../services/api_client.dart';
import 'order_detail_screen.dart';

class OrdersScreen extends StatefulWidget {
  final String initialStatus;
  const OrdersScreen({super.key, this.initialStatus = ""});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  @override
  Widget build(BuildContext context) {
    final client = context.read<AppState>().apiClient;
    if (client == null) {
      return const Center(child: Text('请先登录管理员账号'));
    }
    return ChangeNotifierProvider(
      create: (_) =>
          OrdersState(OrdersRepository(client))
            ..setStatus(widget.initialStatus),
      child: const _OrdersView(),
    );
  }
}

class _OrdersView extends StatefulWidget {
  const _OrdersView();

  @override
  State<_OrdersView> createState() => _OrdersViewState();
}

class _OrdersViewState extends State<_OrdersView> {
  final _userIdCtl = TextEditingController();

  final _keywordCtl = TextEditingController();

  @override
  void dispose() {
    _userIdCtl.dispose();

    _keywordCtl.dispose();
    super.dispose();
  }

  Future<void> _act(OrdersState state, OrderListItem item, String label) async {
    if (state.actionBusy.contains(item.id)) return;
    final no = item.orderNo.isEmpty ? '#${item.id}' : item.orderNo;
    String reason = '';
    final ok = label == '驳回'
        ? await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('驳回订单'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(no),
                    const SizedBox(height: 14),
                    TextField(
                      onChanged: (v) => reason = v.trim(),
                      maxLength: 1000,
                      minLines: 3,
                      maxLines: 5,
                      decoration: const InputDecoration(hintText: '填写驳回原因（选填）'),
                    ),
                  ],
                ),
              ),
              actions: [
                OutlinedButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('确认驳回'),
                ),
              ],
            ),
          )
        : await confirmAction(
            context,
            '$label订单',
            '订单 $no\n金额 ${item.totalAmount.toStringAsFixed(2)} ${item.currency}\n${label == "删除" ? "删除后无法恢复。" : "确认执行此操作吗？"}',
            confirm: '确认$label',
            destructive: label == '删除',
          );
    if (ok != true || !mounted) return;
    try {
      await switch (label) {
        '通过' => state.approve(item),
        '驳回' => state.reject(item, reason.isEmpty ? 'manual' : reason),
        '重试开通' => state.retry(item),
        '删除' => state.delete(item),
        _ => throw StateError('未知操作'),
      };
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('订单 $no 已提交$label操作')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('操作失败，$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<OrdersState>();
    return Records(
      live: true,
      title: '订单管理',
      page: state.page,
      total: state.total,
      pageSize: state.pageSize,
      busy: state.loading,
      refresh: state.refresh,
      onPage: state.setPage,
      error: state.error,
      filters: Filters(
        controller: _keywordCtl,
        userId: _userIdCtl,
        hint: '订单号或 ID',
        status: state.filters.status,
        choices: const {
          '': '全部',
          'pending_review': '待审核',
          'pending_payment': '待支付',
          'provisioning': '开通中',
          'approved': '已通过',
          'active': '已完成',
          'failed': '失败',
          'rejected': '已驳回',
          'canceled': '已取消',
        },
        onStatus: state.setStatus,
        onSearch: () => state.setFilters(
          userId: _userIdCtl.text.trim(),
          keyword: _keywordCtl.text.trim(),
        ),
        reset: () {
          _userIdCtl.clear();
          _keywordCtl.clear();
          state.resetFilters();
        },
      ),
      empty: '暂无符合条件的订单',
      children: [for (final item in state.items) _tile(state, item)],
    );
  }

  Widget _tile(OrdersState state, OrderListItem item) {
    final meta = _statusMeta(item.status, Theme.of(context).colorScheme);
    final busy = state.actionBusy.contains(item.id);
    Future<void> open() async {
      final changed = await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => OrderDetailScreen(orderId: item.id)),
      );
      if (mounted && changed == true) state.refresh();
    }

    return RecordCard(
      title: item.orderNo.isEmpty ? '订单 #${item.id}' : item.orderNo,
      status: Tag(meta.label, color: meta.color),
      leading: AccountPhoto(
        url: state.repo.photos[item.userId] ?? "",
        name: state.usernames[item.userId] ?? "",
      ),
      tap: open,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${state.usernames[item.userId] ?? "用户"}  ·  ID ${item.userId}',
            style: secondary,
          ),
          const SizedBox(height: 8),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: [
              Text(
                '${item.currency == "CNY" ? "¥" : "${item.currency} "}${item.totalAmount.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(_formatLocal(item.createdAt), style: caption),
            ],
          ),
        ],
      ),
      actions: [
        if (_canDeleteOrder(item.status))
          PopupMenuButton<String>(
            tooltip: '更多操作',
            enabled: !busy,
            onSelected: (value) => _act(state, item, value),
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: '删除',
                child: Text('删除订单', style: TextStyle(color: danger)),
              ),
            ],
            icon: const Icon(Icons.more_horiz),
          ),
        TextButton(onPressed: open, child: const Text('详情')),
        if (item.canReview) ...[
          OutlinedButton(
            onPressed: busy ? null : () => _act(state, item, '驳回'),
            child: const Text('驳回'),
          ),
          FilledButton(
            onPressed: busy ? null : () => _act(state, item, '通过'),
            child: const Text('通过'),
          ),
        ],
        if (['approved', 'provisioning', 'failed'].contains(item.status))
          OutlinedButton(
            onPressed: busy ? null : () => _act(state, item, '重试开通'),
            child: const Text('重试开通'),
          ),
      ],
    );
  }
}

class OrdersRepository {
  OrdersRepository(this.client);

  final ApiClient client;
  final photos = <int, String>{};

  Future<OrderListResponse> fetchOrders({
    required int limit,
    required int offset,
    String status = '',
    String userId = '',
    String orderNo = '',
    String keyword = '',
    bool Function()? cancelled,
  }) async {
    final query = <String, String>{
      'limit': limit.toString(),
      'offset': offset.toString(),
      if (status.isNotEmpty) 'status': status,
      if (userId.isNotEmpty) 'user_id': userId,
      if (orderNo.isNotEmpty) 'order_no': orderNo,
    };
    final key = keyword.trim().toLowerCase();
    final result = await listQuery<OrderListItem>(
      client,
      '/admin/api/v1/orders',
      OrderListItem.fromJson,
      limit: limit,
      offset: offset,
      query: query,
      cancelled: cancelled,
      matches: key.isEmpty
          ? null
          : (row) =>
                row.id.toString().contains(key) ||
                row.orderNo.toLowerCase().contains(key),
    );
    return OrderListResponse(items: result.items, total: result.total);
  }

  Future<void> approve(int orderId) async {
    await client.postJson('/admin/api/v1/orders/$orderId/approve');
  }

  Future<void> reject(int orderId, String reason) async {
    await client.postJson(
      '/admin/api/v1/orders/$orderId/reject',
      body: {'reason': reason},
    );
  }

  Future<void> retry(int orderId) async {
    await client.postJson('/admin/api/v1/orders/$orderId/retry');
  }

  Future<void> delete(int orderId) async {
    await client.deleteJson('/admin/api/v1/orders/$orderId');
  }
}

class OrdersState extends ChangeNotifier {
  OrdersState(this.repo);

  final OrdersRepository repo;

  List<OrderListItem> items = [];
  int total = 0;
  int page = 1;
  int pageSize = 20;
  bool loading = false;
  String? error;

  final Map<int, String> usernames = {};
  final Set<int> actionBusy = {};
  OrderFilters filters = OrderFilters.empty();

  bool disposed = false;
  @override
  void dispose() {
    disposed = true;
    generation++;
    super.dispose();
  }

  int generation = 0;
  Future<void> load() async {
    if (disposed) return;
    final current = ++generation;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final resp = await repo.fetchOrders(
        limit: pageSize,
        offset: (page - 1) * pageSize,
        status: filters.status,
        userId: filters.userId,
        orderNo: filters.orderNo,
        keyword: filters.keyword,
        cancelled: () => current != generation,
      );
      if (current != generation) return;
      items = resp.items;
      total = resp.total;
      unawaited(_loadUsernames(items, current));
    } catch (e) {
      if (current == generation) error = readFailure(e, '订单加载失败，请检查网络和管理权限。');
    } finally {
      if (current == generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> refresh() => load();

  void setPage(int newPage) {
    page = newPage;
    load();
  }

  void setStatus(String value) {
    filters = filters.copyWith(status: value);
    page = 1;
    load();
  }

  void setFilters({String? userId, String? orderNo, String? keyword}) {
    filters = filters.copyWith(
      userId: userId ?? filters.userId,
      orderNo: orderNo ?? filters.orderNo,
      keyword: keyword ?? filters.keyword,
    );
    page = 1;
    load();
  }

  void resetFilters() {
    filters = OrderFilters.empty();
    page = 1;
    load();
  }

  Future<void> approve(OrderListItem item) async {
    if (!item.canReview || actionBusy.contains(item.id)) return;
    actionBusy.add(item.id);
    notifyListeners();
    try {
      await repo.approve(item.id);
      await load();
    } finally {
      actionBusy.remove(item.id);
      if (!disposed) notifyListeners();
    }
  }

  Future<void> reject(OrderListItem item, String reason) async {
    if (!item.canReview || actionBusy.contains(item.id)) return;
    actionBusy.add(item.id);
    notifyListeners();
    try {
      await repo.reject(item.id, reason);
      await load();
    } finally {
      actionBusy.remove(item.id);
      if (!disposed) notifyListeners();
    }
  }

  Future<void> retry(OrderListItem item) async {
    if (actionBusy.contains(item.id)) return;
    actionBusy.add(item.id);
    notifyListeners();
    try {
      await repo.retry(item.id);
      await load();
    } finally {
      actionBusy.remove(item.id);
      if (!disposed) notifyListeners();
    }
  }

  Future<void> delete(OrderListItem item) async {
    if (!_canDeleteOrder(item.status) || actionBusy.contains(item.id)) return;
    actionBusy.add(item.id);
    notifyListeners();
    try {
      await repo.delete(item.id);
      await load();
    } finally {
      actionBusy.remove(item.id);
      if (!disposed) notifyListeners();
    }
  }

  Future<void> _loadUsernames(List<OrderListItem> items, int current) async {
    final rows = await identities(repo.client, items.map((e) => e.userId));
    if (disposed || current != generation || rows.isEmpty) return;
    for (final entry in rows.entries) {
      final name = entry.value['username']?.toString();
      if (name != null && name.isNotEmpty) usernames[entry.key] = name;
      repo.photos[entry.key] = userPhoto(repo.client.baseUrl, entry.value);
    }
    notifyListeners();
  }
}

class OrderFilters {
  final String status;
  final String userId;
  final String orderNo;
  final String keyword;

  const OrderFilters({
    required this.status,
    required this.userId,
    required this.orderNo,
    required this.keyword,
  });

  static OrderFilters empty() =>
      const OrderFilters(status: '', userId: '', orderNo: '', keyword: '');

  OrderFilters copyWith({
    String? status,
    String? userId,
    String? orderNo,
    String? keyword,
  }) {
    return OrderFilters(
      status: status ?? this.status,
      userId: userId ?? this.userId,
      orderNo: orderNo ?? this.orderNo,
      keyword: keyword ?? this.keyword,
    );
  }
}

class OrderListResponse {
  final List<OrderListItem> items;
  final int total;

  const OrderListResponse({required this.items, required this.total});
}

class OrderListItem {
  final int id;
  final int userId;
  final String orderNo;
  final String status;
  final double totalAmount;
  final String currency;
  final String createdAt;
  final bool canReview;

  const OrderListItem({
    required this.id,
    required this.userId,
    required this.orderNo,
    required this.status,
    required this.totalAmount,
    required this.currency,
    required this.createdAt,
    required this.canReview,
  });

  factory OrderListItem.fromJson(Map<String, dynamic> json) {
    return OrderListItem(
      id: _asInt(json['id'] ?? json['ID']),
      userId: _asInt(json['user_id'] ?? json['UserID']),
      orderNo: (json['order_no'] ?? json['OrderNo'] ?? '').toString(),
      status: (json['status'] ?? json['Status'] ?? '').toString(),
      totalAmount: _asDouble(json['total_amount'] ?? json['TotalAmount']),
      currency: (json['currency'] ?? json['Currency'] ?? 'CNY').toString(),
      createdAt: (json['created_at'] ?? json['CreatedAt'] ?? '').toString(),
      canReview:
          (json['can_review'] ??
              json['CanReview'] ??
              ((json['status'] ?? json['Status']) == 'pending_review')) ==
          true,
    );
  }
}

class _StatusMeta {
  final String label;
  final Color color;

  const _StatusMeta(this.label, this.color);
}

_StatusMeta _statusMeta(String status, ColorScheme scheme) {
  switch (status) {
    case 'pending_payment':
      return _StatusMeta('待支付', const Color(0xFFB95400));
    case 'pending_review':
      return _StatusMeta('待审核', const Color(0xFFB95400));
    case 'approved':
      return _StatusMeta('已通过', const Color(0xFF00875A));
    case 'provisioning':
      return _StatusMeta('开通中', const Color(0xFF0052D9));
    case 'active':
      return _StatusMeta('已完成', const Color(0xFF00875A));
    case 'failed':
      return _StatusMeta('失败', const Color(0xFFC13430));
    case 'rejected':
      return _StatusMeta('已驳回', const Color(0xFFC13430));
    case 'canceled':
      return _StatusMeta('已取消', const Color(0xFF757575));
    default:
      return _StatusMeta(status.isEmpty ? '未知' : status, scheme.outline);
  }
}

bool _canDeleteOrder(String status) {
  switch (status) {
    case 'pending_review':
    case 'rejected':
    case 'failed':
    case 'canceled':
      return true;
    default:
      return false;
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

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

double _asDouble(dynamic value) {
  if (value is double) return value;
  if (value is int) return value.toDouble();
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0;
  return 0;
}
