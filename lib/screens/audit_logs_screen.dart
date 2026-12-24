import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../app_state.dart';
import '../widgets/records.dart';
import '../widgets/console.dart';
import '../services/list_query.dart';

String localTime(dynamic value) {
  final raw = '${value ?? ''}';
  final n = int.tryParse(raw);
  final date = n == null
      ? DateTime.tryParse(raw)?.toLocal()
      : DateTime.fromMillisecondsSinceEpoch(
          n < 100000000000
              ? n * 1000
              : n > 100000000000000
              ? n ~/ 1000
              : n,
        );
  if (date == null) return '—';
  String pad(int i) => i.toString().padLeft(2, '0');
  return '${date.year}-${pad(date.month)}-${pad(date.day)} ${pad(date.hour)}:${pad(date.minute)}:${pad(date.second)}';
}

class AuditLogsScreen extends StatefulWidget {
  const AuditLogsScreen({super.key});
  @override
  State<AuditLogsScreen> createState() => _Logs();
}

class _Logs extends State<AuditLogsScreen> {
  final search = TextEditingController();
  int page = 1, total = 0, tick = 0;
  bool loading = false;
  String? error;
  List<Map> rows = [];
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final api = context.read<AppState>().apiClient;
    if (api == null) return;
    final check = ++tick;
    final key = search.text.trim().toLowerCase();
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final data = await listQuery<Map>(
        api,
        '/admin/api/v1/audit-logs',
        (m) => m,
        limit: 20,
        offset: (page - 1) * 20,
        cancelled: () => !mounted || check != tick,
        matches: key.isEmpty
            ? null
            : (r) => [
                'action',
                'target_type',
                'target_id',
                'admin_id',
              ].any((k) => '${r[k]}'.toLowerCase().contains(key)),
      );
      if (!mounted || check != tick) return;
      rows = data.items;
      total = data.total;
    } catch (_) {
      if (check == tick) error = '加载失败，请检查日志查看权限';
    } finally {
      if (mounted && check == tick) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('操作日志')),
    body: Records(
      title: '审计记录',
      page: page,
      pageSize: 20,
      total: total,
      busy: loading,
      error: error,
      refresh: load,
      onPage: (p) {
        page = p;
        load();
      },
      filters: TextField(
        controller: search,
        onSubmitted: (_) {
          page = 1;
          load();
        },
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '操作、对象或管理员 ID',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: IconButton(
            onPressed: () {
              page = 1;
              search.clear();
              load();
            },
            icon: const Icon(Icons.close),
          ),
        ),
      ),
      children: [
        for (final r in rows)
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SelectableText('${r['action']}', style: titleStyle),
                const SizedBox(height: 9),
                Text(
                  '操作对象　${r['target_type'] ?? '—'}  #${r['target_id'] ?? '—'}',
                  style: secondary,
                ),
                const Divider(height: 22),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text('管理员 #${r['admin_id']}', style: caption),
                    Text(localTime(r['created_at']), style: caption),
                  ],
                ),
                if (r['detail'] is Map && (r['detail'] as Map).isNotEmpty)
                  ExpansionTile(
                    key: PageStorageKey((
                      'audit',
                      r['id'],
                      r['created_at'],
                      r['action'],
                    )),
                    tilePadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('操作详情', style: secondary),
                    children: [
                      for (final e in (r['detail'] as Map).entries)
                        InfoLine(
                          '${e.key}',
                          RegExp(
                                    'pass|secret|key|token|auth',
                                    caseSensitive: false,
                                  ).hasMatch('${e.key}') ||
                                  e.value is Map ||
                                  e.value is List
                              ? '已隐藏'
                              : '${e.value}',
                        ),
                    ],
                  ),
              ],
            ),
          ),
      ],
    ),
  );
}
