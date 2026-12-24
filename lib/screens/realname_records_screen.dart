import '../widgets/records.dart';
import '../services/list_query.dart';
import '../widgets/console.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../services/api_client.dart';

class RealnameRecordsScreen extends StatefulWidget {
  const RealnameRecordsScreen({super.key});

  @override
  State<RealnameRecordsScreen> createState() => _RealnameRecordsScreenState();
}

class _RealnameRecordsScreenState extends State<RealnameRecordsScreen> {
  ApiClient? _client;
  bool _loading = false;
  bool _submitting = false;
  String _statusFilter = '';
  final TextEditingController _userIdCtl = TextEditingController();

  int _page = 1;
  final int _pageSize = 20;
  int _total = 0;
  List<_RealnameRecord> _items = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = context.read<AppState>().apiClient;
    if (client?.baseUrl != _client?.baseUrl ||
        client?.token != _client?.token ||
        client?.apiKey != _client?.apiKey) {
      _client = client;
      if (client != null) {
        _load();
      }
    }
  }

  @override
  void dispose() {
    _userIdCtl.dispose();
    super.dispose();
  }

  int generation = 0;
  String? error;
  Future<void> _load() async {
    final client = _client;
    if (client == null) return;
    final current = ++generation,
        status = _statusFilter,
        uid = _userIdCtl.text.trim();
    setState(() {
      _loading = true;
      error = null;
    });
    try {
      final data = await listQuery<_RealnameRecord>(
        client,
        '/admin/api/v1/realname/records',
        _RealnameRecord.fromJson,
        limit: _pageSize,
        offset: (_page - 1) * _pageSize,
        query: {if (uid.isNotEmpty) 'user_id': uid},
        matches: status.isEmpty ? null : (row) => row.status == status,
        cancelled: () => !mounted || generation != current,
      );
      if (mounted && generation == current) {
        setState(() {
          _items = data.items;
          _total = data.total;
        });
      }
    } catch (e) {
      if (mounted && generation == current) {
        setState(() => error = readFailure(e, '加载失败，请重试'));
      }
    } finally {
      if (mounted && generation == current) setState(() => _loading = false);
    }
  }

  Future<void> _updateStatus(
    _RealnameRecord item,
    String status, {
    String reason = '',
  }) async {
    final client = _client;
    if (client == null || _submitting) return;
    if (status == 'verified' &&
        (!await confirmAction(
              context,
              '通过实名认证',
              '确认已核对用户 #${item.userId} 的实名资料？',
            ) ||
            !mounted)) {
      return;
    }
    setState(() => _submitting = true);
    try {
      await client.patchJson(
        '/admin/api/v1/users/${item.userId}/realname-status',
        body: {'status': status, 'reason': reason},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(status == 'verified' ? '已通过认证' : '已拒绝认证')),
      );
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('操作失败：${e.message}')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('操作失败：$e')));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _reject(_RealnameRecord item) async {
    final reasonCtl = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '驳回原因',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: reasonCtl,
                maxLines: 3,
                decoration: const InputDecoration(hintText: '请输入驳回原因（可选）'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('确认驳回'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
    if (ok == true) {
      await _updateStatus(item, 'rejected', reason: reasonCtl.text.trim());
    }
    reasonCtl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void search() {
      _page = 1;
      _load();
    }

    return Scaffold(
      appBar: AppBar(title: const Text('实名认证')),
      body: Records(
        title: '认证记录',
        page: _page,
        total: _total,
        pageSize: _pageSize,
        busy: _loading,
        refresh: _load,
        error: error,
        onPage: (p) {
          _page = p;
          _load();
        },
        filters: Filters(
          controller: _userIdCtl,
          hint: '搜索用户 ID',
          onSearch: search,
          status: _statusFilter,
          choices: const {
            '': '全部',
            'pending': '待审核',
            'verified': '已通过',
            'rejected': '已拒绝',
          },
          onStatus: (v) {
            _statusFilter = v;
            search();
          },
          reset: () {
            _userIdCtl.clear();
            _statusFilter = '';
            search();
          },
        ),
        children: [
          for (final item in _items)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Panel(
                title: item.realName.isEmpty
                    ? '用户 #${item.userId}'
                    : item.realName,
                action: Tag(
                  switch (item.status) {
                    'pending' => '待审核',
                    'verified' => '已通过',
                    'rejected' => '已拒绝',
                    _ => item.status,
                  },
                  color: item.status == 'verified'
                      ? success
                      : item.status == 'rejected'
                      ? danger
                      : amber,
                ),
                child: Column(
                  children: [
                    InfoLine('用户 ID', '${item.userId}'),
                    ExpansionTile(
                      key: PageStorageKey(('realname', item.id, item.userId)),
                      tilePadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('查看证件号码', style: secondary),
                      children: [
                        SelectionArea(
                          child: Text(
                            item.idNumber.isEmpty ? '未提供' : item.idNumber,
                          ),
                        ),
                      ],
                    ),
                    InfoLine('认证来源', item.provider),
                    InfoLine('申请时间', _fmt(item.createdAt)),
                    if (item.verifiedAt.isNotEmpty)
                      InfoLine('通过时间', _fmt(item.verifiedAt)),
                    if (item.reason.isNotEmpty) InfoLine('原因', item.reason),
                    if (item.status != 'verified')
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: _submitting
                                  ? null
                                  : () => _reject(item),
                              child: const Text('驳回'),
                            ),
                            FilledButton(
                              onPressed: _submitting
                                  ? null
                                  : () => _updateStatus(item, 'verified'),
                              child: const Text('通过认证'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _fmt(String raw) {
    if (raw.isEmpty) return '-';
    final dt = DateTime.tryParse(raw);
    if (dt == null) return raw;
    final local = dt.toLocal();
    String p(int v) => v.toString().padLeft(2, '0');
    return '${local.year}-${p(local.month)}-${p(local.day)} ${p(local.hour)}:${p(local.minute)}';
  }
}

class _RealnameRecord {
  final int id;
  final int userId;
  final String realName;
  final String idNumber;
  final String status;
  final String provider;
  final String reason;
  final String createdAt;
  final String verifiedAt;

  const _RealnameRecord({
    required this.id,
    required this.userId,
    required this.realName,
    required this.idNumber,
    required this.status,
    required this.provider,
    required this.reason,
    required this.createdAt,
    required this.verifiedAt,
  });

  factory _RealnameRecord.fromJson(Map<String, dynamic> json) {
    return _RealnameRecord(
      id: _toInt(json['id']),
      userId: _toInt(json['user_id']),
      realName: (json['real_name'] ?? '').toString(),
      idNumber: (json['id_number'] ?? '').toString(),
      status: (json['status'] ?? '').toString(),
      provider: (json['provider'] ?? '').toString(),
      reason: (json['reason'] ?? '').toString(),
      createdAt: (json['created_at'] ?? '').toString(),
      verifiedAt: (json['verified_at'] ?? '').toString(),
    );
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }
}
