import 'market/market.dart';
import 'cms/content.dart';
import '../widgets/live_refresh.dart';
import '../widgets/console.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../services/api_client.dart';
import 'wallet_orders_screen.dart';
import 'audit_logs_screen.dart';
import 'scheduled_tasks_screen.dart';
import 'payment_providers_screen.dart';
import 'settings_kv_screen.dart';
import 'catalog/catalog_hub_screen.dart';
import 'permissions_screen.dart';
import 'root_tab_switch_notification.dart';
import 'settings_screen.dart';
import 'probes_screen.dart';
import 'realname_records_screen.dart';
import 'revenue_analytics_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  DashboardData? _last;
  Future<DashboardData>? _future;
  ApiClient? _client;
  Future<String>? _site;
  Future<int?>? _usersTotal;
  bool _visible = true;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = context.read<AppState>().apiClient;
    if (client?.baseUrl != _client?.baseUrl ||
        client?.apiKey != _client?.apiKey ||
        client?.token != _client?.token) {
      _client = client;
      if (client != null) {
        _site = _loadSiteName(client);
        _future = _load(client);
      }
    }
  }

  Future<DashboardData> _load(ApiClient client) async {
    _usersTotal = _safeTotal(client, '/admin/api/v1/users');
    final overview = await client.postJson('/admin/api/v1/dashboard/overview');
    return DashboardData(
      totalOrders: _asInt(overview['total_orders']),
      pendingReview: _asInt(overview['pending_review']),
      revenueCents: _asInt(overview['revenue']),
      vpsCount: _asInt(overview['vps_count']),
      expiringSoon: _asInt(overview['expiring_soon']),
    );
  }

  Future<int?> _safeTotal(ApiClient client, String path) async {
    try {
      final resp = await client.getJson(path, query: {'limit': '1'});
      return _asInt(resp['total']);
    } catch (_) {
      return null;
    }
  }

  int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  String _formatAmount(int cents) {
    final amount = cents / 100.0;
    return '¥${amount.toStringAsFixed(2)}';
  }

  Future<String> _loadSiteName(ApiClient client) async {
    try {
      final resp = await client.getJson('/admin/api/v1/settings');
      final items = (resp['items'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      String? pickByKey(String key) {
        for (final item in items) {
          if ((item['key']?.toString() ?? '').toLowerCase() == key) {
            return item['value']?.toString();
          }
        }
        return null;
      }

      final candidates = [
        pickByKey('site_name'),
        pickByKey('site_title'),
        pickByKey('web_name'),
        pickByKey('web_title'),
        pickByKey('website_name'),
        pickByKey('title'),
        pickByKey('name'),
      ];
      for (final c in candidates) {
        if (c != null && c.trim().isNotEmpty) return c.trim();
      }
    } catch (_) {}
    return '';
  }

  void open(Widget page) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  void tab(int i, {String? status}) =>
      RootTabSwitchNotification(i, status: status).dispatch(context);
  Future<void> refresh({bool site = true}) async {
    final client = context.read<AppState>().apiClient;
    if (client == null) return;
    setState(() {
      _future = _load(client);
      if (site) _site = _loadSiteName(client);
    });
    try {
      await _future;
    } catch (_) {
      /* FutureBuilder shows the retry action. */
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<AppState>().session;
    final site = Uri.tryParse(session?.apiUrl ?? '')?.authority ?? '';
    return LiveRefresh(
      refresh: () => refresh(site: false),
      child: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
          children: [
            Stack(
              children: [
                Positioned.fill(
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.topRight,
                      maxHeight: double.infinity,
                      child: Image.asset(
                        'assets/console/computing.webp',
                        height: 220,
                        fit: BoxFit.cover,
                        alignment: Alignment.topRight,
                      ),
                    ),
                  ),
                ),
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Color(0xffeaf5ff),
                          Color(0xedeaf5ff),
                          Color(0x00eaf5ff),
                        ],
                        stops: [0, .4, .85],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 18, 0, 18),
                  child: FractionallySizedBox(
                    widthFactor: .73,
                    alignment: Alignment.centerLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '你好，${session?.username ?? "管理员"}',
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            color: ink,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 7),
                        FutureBuilder<String>(
                          future: _site,
                          builder: (_, snap) => Text(
                            [
                              if ((snap.data ?? '').isNotEmpty) snap.data!,
                              site,
                            ].join('  ·  '),
                            style: secondary,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            FutureBuilder<DashboardData>(
              future: _future,
              builder: (_, s) {
                if (s.hasData) _last = s.data;
                if (s.hasError && _last == null) {
                  return Panel(
                    child: Column(
                      children: [
                        Notice(
                          readFailure(s.error, '无法加载经营概览，请检查站点地址和管理权限。'),
                          warning: true,
                        ),
                        TextButton(
                          onPressed: refresh,
                          child: const Text('重新加载'),
                        ),
                      ],
                    ),
                  );
                }
                final d = s.data ?? _last;
                return Column(
                  children: [
                    if (s.hasError)
                      Notice(
                        '${readFailure(s.error, '刷新失败。')}显示上次获取的数据。',
                        warning: true,
                      ),
                    Container(
                      decoration: const BoxDecoration(
                        borderRadius: corners,
                        gradient: LinearGradient(
                          colors: [
                            Color(0xff004fcf),
                            Color(0xff006af0),
                            Color(0xff2196ff),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: CustomPaint(painter: _Waves()),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    const Text(
                                      '累计收入（元）',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 14,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: _visible ? '隐藏收入' : '显示收入',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () =>
                                          setState(() => _visible = !_visible),
                                      icon: Icon(
                                        _visible
                                            ? Icons.visibility_outlined
                                            : Icons.visibility_off_outlined,
                                        size: 18,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const Spacer(),
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: Colors.white,
                                      ),
                                      onPressed: () =>
                                          open(const RevenueAnalyticsScreen()),
                                      child: const Text('财务统计 ›'),
                                    ),
                                  ],
                                ),
                                Text(
                                  _visible
                                      ? d == null
                                            ? '—'
                                            : _formatAmount(
                                                d.revenueCents,
                                              ).substring(1)
                                      : '••••••',
                                  style: const TextStyle(
                                    fontSize: 31,
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 14),
                                const Divider(color: Colors.white30),
                                const SizedBox(height: 13),
                                Row(
                                  children: [
                                    metric(
                                      '全部订单',
                                      d?.totalOrders,
                                      () => tab(1, status: ''),
                                    ),
                                    FutureBuilder<int?>(
                                      future: _usersTotal,
                                      builder: (_, snapshot) => metric(
                                        '用户总数',
                                        snapshot.data,
                                        () => tab(2),
                                      ),
                                    ),
                                    metric(
                                      '云服务器',
                                      d?.vpsCount,
                                      () => tab(3, status: ''),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Panel(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          task(
                            Icons.fact_check_outlined,
                            '待审核订单',
                            d?.pendingReview,
                            () => tab(1, status: 'pending_review'),
                          ),
                          const Divider(indent: 48),
                          task(
                            Icons.schedule,
                            '7 天内到期及已到期',
                            d?.expiringSoon,
                            () => tab(3, status: "expiring"),
                          ),
                        ],
                      ),
                    ),
                    if (s.connectionState == ConnectionState.waiting)
                      const LinearProgressIndicator(minHeight: 2),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            Panel(
              title: '常用管理',
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
              child: LayoutBuilder(
                builder: (_, box) {
                  final shortcuts = [
                    ('订单审核', 'orders', () => tab(1, status: 'pending_review')),
                    ('钱包订单', 'billing', () => open(const WalletOrdersScreen())),
                    ('实例管理', 'vps', () => tab(3, status: '')),
                    ('工单管理', 'tickets', () => tab(4)),
                    (
                      '实名认证',
                      'identity',
                      () => open(const RealnameRecordsScreen()),
                    ),
                    ('探针管理', 'probe', () => open(const ProbesScreen())),
                    ('定时任务', 'clock', () => open(const ScheduledTasksScreen())),
                    ('操作日志', 'logs', () => open(const AuditLogsScreen())),
                  ];
                  return Wrap(
                    runSpacing: 15,
                    children: [
                      for (final (i, item) in shortcuts.indexed)
                        SizedBox(
                          width: box.maxWidth / (box.maxWidth > 680 ? 8 : 4),
                          child: InkWell(
                            onTap: item.$3,
                            child: Column(
                              children: [
                                Image.asset(
                                  'assets/console/${item.$2}.${i < 4 ? 'webp' : 'png'}',
                                  width: 38,
                                  height: 38,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  item.$1,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            Panel(
              title: '系统管理',
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  const MarketLink(),
                  const SystemUpdateLink(),
                  for (final link in const [
                    ('内容运营', Icons.campaign_outlined, ContentHub()),
                    ('商品与计费', Icons.category_outlined, CatalogHubScreen()),
                    ('支付渠道', Icons.payments_outlined, PaymentProvidersScreen()),
                    (
                      '权限列表',
                      Icons.admin_panel_settings_outlined,
                      PermissionsScreen(),
                    ),
                    ('配置键值', Icons.tune, SettingsKvScreen()),
                    ('全部设置', Icons.settings_outlined, SettingsScreen()),
                  ])
                    ListTile(
                      leading: Icon(link.$2, size: 20),
                      title: Text(link.$1),
                      trailing: const Icon(Icons.chevron_right, size: 18),
                      onTap: () => open(link.$3),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget metric(String name, int? count, VoidCallback tap) => Expanded(
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: tap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: const TextStyle(fontSize: 13, color: Colors.white)),
          const SizedBox(height: 4),
          Text(
            count?.toString() ?? '—',
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    ),
  );
  Widget task(IconData icon, String name, int? count, VoidCallback tap) =>
      ListTile(
        minTileHeight: 49,
        leading: Icon(icon, color: blue, size: 20),
        title: Text(name),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              count?.toString() ?? '—',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: (count ?? 0) > 0 ? amber : muted,
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, size: 18),
          ],
        ),
        onTap: tap,
      );
}

class _Waves extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final pen = Paint()
      ..color = Colors.white.withValues(alpha: .17)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (int i = 0; i < 5; i++) {
      canvas.drawPath(
        Path()
          ..moveTo(s.width * .44, s.height)
          ..quadraticBezierTo(
            s.width * .87,
            s.height - i * 5,
            s.width,
            s.height * .28 + i * 11,
          ),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(_Waves oldDelegate) => false;
}

class DashboardData {
  final int totalOrders;
  final int pendingReview;
  final int revenueCents;
  final int vpsCount;
  final int expiringSoon;

  DashboardData({
    required this.totalOrders,
    required this.pendingReview,
    required this.revenueCents,
    required this.vpsCount,
    required this.expiringSoon,
  });
}
