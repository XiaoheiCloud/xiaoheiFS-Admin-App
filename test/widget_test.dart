import 'package:opensource_adminapp/services/list_query.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:opensource_adminapp/app_state.dart';
import 'package:opensource_adminapp/main.dart';
import 'package:opensource_adminapp/models/session.dart';
import 'package:opensource_adminapp/services/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ConsoleState extends AppState {
  final client = ConsoleClient();
  @override
  bool get isReady => true;
  @override
  Session get session => const Session(
    apiUrl: 'https://cloud.example.com',
    username: 'danvei',
    authType: 'password',
  );
  @override
  bool get isLoggedIn => true;
  @override
  ApiClient get apiClient => client;
}

const bank = {
  'key': 'bank',
  'name': '银行转账',
  'enabled': true,
  'schema_json': {
    'title': '银行转账',
    'type': 'object',
    'required': ['merchant'],
    'properties': {
      'merchant': {'title': '商户号', 'type': 'string'},
      'secret': {'title': '签名密钥', 'type': 'string', 'format': 'password'},
      'sandbox': {'title': '沙箱模式', 'type': 'boolean'},
    },
  },
  'config_json': {'merchant': '1000286', 'sandbox': false},
};

class ConsoleClient extends ApiClient {
  ConsoleClient() : super(baseUrl: 'https://cloud.example.com');
  final calls = <String>[];
  final posts = <String>[];
  Object? paymentPatch;
  Future<void>? identityWait;
  int identityBatches = 0;
  final queries = <Map<String, String>>[];
  Map<String, dynamic> user = {
    'id': 7,
    'username': 'chen',
    'user_tier_group_id': 3,
    'email': 'chen@example.com',
    'role': 'user',
    'status': 'active',
    'created_at': '2026-12-10T06:15:00Z',
  };
  Map<String, dynamic> order = {
    'id': 12,
    'order_no': 'ORD202612180012',
    'status': 'pending_review',
    'can_review': true,
    'user_id': 7,
    'currency': 'CNY',
    'total_amount': 129.50,
    'created_at': '2026-12-18T13:30:00Z',
  };
  int extraTickets = 0;
  List<Map<String, dynamic>> verifications = [];
  Map<String, dynamic> ticket = {
    'id': 51,
    'subject': '云服务器无法连接',
    'user_id': 7,
    'status': 'open',
    'created_at': '2026-12-16T17:15:00Z',
  };
  Map<String, dynamic> instance = {
    'id': 24,
    'user_id': 7,
    'name': '生产环境 · Web 01',
    'region': '广州一区',
    'ip': '192.0.2.25',
    'package_name': '标准型 S2',
    'cpu': 2,
    'memory_gb': 4,
    'disk_gb': 80,
    'bandwidth_mbps': 10,
    'status': 'running',
    'admin_status': 'normal',
    'expire_at': DateTime.now().add(const Duration(days: 3)).toIso8601String(),
    'monthly_price': 39.5,
  };
  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
  }) async {
    final key = path.split('/v1/').last.split('?').first;
    calls.add(key);
    if (path.contains('identity_id=')) {
      identityBatches++;
      await identityWait;
    }
    if (key == 'pages') {
      final start = int.parse(query!['offset']!);
      return {
        'items': [
          for (int i = start; i < start + 2 && i < 5; i++) {'id': i},
        ],
        'total': 5,
      };
    }
    queries.add({...?query});
    final data = switch (key) {
      'realname/records' => verifications,
      'cms/categories' => [
        {
          'id': 3,
          'key': 'news',
          'name': '新闻公告',
          'visible': true,
          'lang': 'zh-CN',
          'sort_order': 1,
        },
      ],
      'cms/posts' => [
        {
          'id': 11,
          'title': '广州地域云服务器升级公告',
          'category_id': 3,
          'status': 'draft',
          'lang': 'zh-CN',
          'content_html': '<h2>升级说明</h2><p>升级期间业务不受影响。</p>',
          'slug': 'cloud-news',
          'summary': '广州一区新增高性能云服务器规格。',
        },
      ],
      'cms/blocks' => [
        {
          'id': 1,
          'type': 'banner',
          'title': '首页轮播',
          'key': 'home',
          'enabled': true,
          'content_json': '{}',
        },
      ],
      'payments/providers' => [bank],
      'audit-logs' => [
        {
          'action': 'vps.instance.resize',
          'target_type': '实例',
          'target_id': '24',
          'admin_id': 1,
          'created_at': 1797632100,
          'detail': {'cpu': 4},
        },
        {
          'action': 'payment.provider.update',
          'target_type': '支付渠道',
          'target_id': '3',
          'admin_id': 1,
          'created_at': 1797628300,
        },
      ],

      'user-tiers' => [
        {'id': 3, 'name': '企业用户'},
      ],
      'settings' => [
        {'key': 'site_name', 'value': '云享互联'},
      ],
      'orders' => [
        if ((query?['status'] ?? '').isEmpty ||
            query?['status'] == 'pending_review')
          order,
        if ((query?['status'] ?? '').isEmpty || query?['status'] == 'active')
          {
            ...order,
            'id': 13,
            'order_no': 'ORD202612180013',
            'can_review': false,
            'status': 'active',
            'total_amount': 68,
          },
      ],
      'tickets' => [
        for (int i = 0; i < extraTickets; i++)
          {...ticket, 'id': 100 + i, 'subject': '测试工单 $i'},
        ticket,
        {...ticket, 'id': 52, 'subject': '申请升级磁盘容量', 'status': 'waiting_admin'},
      ],
      'vps' => [
        instance,
        {
          ...instance,
          'id': 25,
          'name': '数据库 · Test',
          'status': 'stopped',
          'expire_at': DateTime.now()
              .add(const Duration(days: 30))
              .toIso8601String(),
        },
      ],
      'users' => [
        user,
        {
          ...user,
          'id': 8,
          'username': 'linduo',
          'email': 'lin@example.com',
          'status': 'blocked',
        },
      ],
      'wallet/orders' => [
        {
          'id': 13,
          'user_id': 7,
          'amount': 150,
          'type': 'recharge',
          'status': 'pending_review',
          'created_at': '2026-12-09T07:00:00Z',
        },
      ],
      _ => [],
    };
    return switch (key) {
      'users/7' || 'profile' => user,
      'orders/12' => {
        'order': order,
        'items': [],
        'payments': [],
        'events': [
          for (final type in ['payment_created', 'order_created'])
            {'type': type, 'created_at': '2026-12-18T13:30:00Z'},
        ],
      },
      'vps/24' => instance,
      'tickets/51' => {
        'ticket': ticket,
        'messages': [
          {
            'id': 1,
            'sender_role': 'user',
            'content': '重启后还是无法连接，可以帮忙看看吗？',
            'created_at': '2026-12-18T12:30:00Z',
          },
        ],
      },
      'wallets/7' => {'balance': 125.5, 'frozen': 0},
      _ => {'items': data, 'total': data.length},
    };
  }

  @override
  Future<Map<String, dynamic>> patchJson(
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async {
    if (path.endsWith('/payments/providers/bank')) {
      paymentPatch = body;
      return {};
    }
    throw StateError('status update failed');
  }

  @override
  Future<Map<String, dynamic>> postJson(
    String path, {
    http.Client? transport,
    Object? body,
    Map<String, String>? query,
  }) async {
    if (path.endsWith('/pending')) {
      if ((body as Map)['wait'] == false) {
        return {
          'id': 'e' * 32,
          'number': '3628',
          'browser': 'Chrome · Windows',
          'ip': '192.0.2.6',
          'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 90,
        };
      }
      return {"status": "idle"};
    }
    if (path.endsWith('/overview')) {
      return {
        'total_orders': 317,
        'pending_review': 1,
        'revenue': 1684250,
        'vps_count': 82,
        'expiring_soon': 1,
      };
    }
    posts.add(path);
    return {};
  }
}

Future<ConsoleState> boot(WidgetTester tester, {double width = 320}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 760);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final state = ConsoleState();
  await tester.pumpWidget(MyApp(appState: state));
  await tester.pumpAndSettle();
  return state;
}

Future<void> tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  if (target.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('tickets retain scroll and only refresh when visible', (t) async {
    final state = await boot(t);
    state.client.extraTickets = 8;
    await tap(t, '工单');
    final list = find.byKey(const PageStorageKey('工单管理'));
    final scroll = t.state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)).first,
    );
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await t.pumpAndSettle();
    final offset = scroll.position.pixels;
    expect(offset, greaterThan(100));
    await tap(t, '云服务器无法连接');
    int count() => state.client.calls.where((e) => e == 'tickets').length;
    final before = count();
    await t.pump(const Duration(seconds: 31));
    expect(count(), before);
    expect(find.byType(BackButton), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(scroll.position.pixels, closeTo(offset, 1));
    await t.pump(const Duration(seconds: 31));
    await t.pumpAndSettle();
    expect(count(), before + 2);
    expect(scroll.position.pixels, closeTo(offset, 1));
    await finish(t);
  });

  testWidgets('user details resolve the tier group id', (tester) async {
    await boot(tester);
    await tap(tester, '用户');
    await tap(tester, 'chen');
    expect(find.text('企业用户'), findsOneWidget);
    await finish(tester);
  });
  testWidgets('wallet status still applies when a user ID is specified', (
    tester,
  ) async {
    await boot(tester);
    await tap(tester, '钱包订单');
    await tester.enterText(find.byType(TextField).last, '7');
    await tap(tester, '已拒绝');
    expect(find.textContaining('150.00'), findsNothing);
    await tap(tester, '待审核');
    expect(find.textContaining('150.00'), findsOneWidget);
    await finish(tester);
  });
  test(
    'search counts matches beyond the first server page and paginates matches only',
    () async {
      final client = ConsoleClient();
      final result = await listQuery<int>(
        client,
        '/admin/api/v1/pages',
        (row) => row['id'] as int,
        limit: 1,
        offset: 1,
        matches: (id) => id.isEven,
      );
      expect(client.calls.length, 3);
      expect(result.total, 3);
      expect(result.items, [2]);
    },
  );
  test('superseded searches stop without loading subsequent pages', () async {
    final client = ConsoleClient();
    final result = await listQuery<int>(
      client,
      '/admin/api/v1/pages',
      (row) => row['id'] as int,
      limit: 2,
      offset: 0,
      matches: (_) => true,
      cancelled: () => true,
    );
    expect(client.calls.length, 1);
    expect(result.items, isEmpty);
  });
  testWidgets('about is the last blue settings entry and remains searchable', (
    tester,
  ) async {
    await boot(tester);
    await tester.tap(find.byTooltip('管理设置'));
    await tester.pumpAndSettle();
    final about = find.text('关于与更新');
    final tiles = find.byType(ListTile);
    expect(
      tester.widget<ListTile>(tiles.last).title,
      isA<Text>().having((t) => t.data, 'label', '关于与更新'),
    );
    await tester.ensureVisible(about);
    await tester.pumpAndSettle();
    final icon = find.descendant(
      of: tiles.last,
      matching: find.byIcon(Icons.info_outline),
    );
    expect(
      tester.widget<Icon>(icon).color,
      Theme.of(tester.element(icon)).colorScheme.primary,
    );
    expect(
      find.ancestor(of: icon, matching: find.byType(Badge)),
      findsOneWidget,
    );
    await tester.drag(about, const Offset(0, 650));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '关于');
    await tester.pumpAndSettle();
    expect(about, findsOneWidget);
    expect(find.text('未找到设置项'), findsNothing);
    await tap(tester, '关于与更新');
    expect(find.text('检查更新'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('settings search goes directly to the requested screen', (
    tester,
  ) async {
    await boot(tester);
    await tester.tap(find.byTooltip('管理设置'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '站点设置');
    await tester.pumpAndSettle();
    await tap(tester, '站点设置');
    expect(find.text('站点名称'), findsOneWidget);
    await finish(tester);
  });
  testWidgets(
    'when reply succeeds but status fails the composer clears and warns against retry',
    (tester) async {
      final state = await boot(tester);
      await tap(tester, '工单');
      await tap(tester, '云服务器无法连接');
      await tester.enterText(find.byType(TextField).last, '已经恢复，请复查。');
      await tester.pumpAndSettle();
      await tap(tester, '回复后保持状态');
      await tap(tester, '等待用户回复');
      await tap(tester, '发送');
      expect(find.text('已经恢复，请复查。'), findsNothing);
      expect(find.textContaining('回复已发送'), findsOneWidget);
      expect(state.client.posts.single, endsWith('/tickets/51/messages'));
      await finish(tester);
    },
  );
  testWidgets('changing an instance lock requires explicit confirmation', (
    tester,
  ) async {
    final state = await boot(tester);
    await tap(tester, '7 天内到期及已到期');
    await tap(tester, '更多操作');
    await tap(tester, '锁定实例');
    expect(state.client.posts, isEmpty);
    await tap(tester, '取消');
    expect(state.client.posts, isEmpty);
    await finish(tester);
  });
  testWidgets(
    'dashboard launches a filtered review and approval requires confirmation',
    (tester) async {
      final state = await boot(tester);
      expect(state.client.calls, isNot(contains('orders')));
      await tap(tester, '待审核订单');
      expect(
        state.client.queries,
        contains(containsPair('status', 'pending_review')),
      );
      expect(find.text('ORD202612180012'), findsOneWidget);
      expect(find.text('ORD202612180013'), findsNothing);
      await tap(tester, '通过');
      expect(state.client.posts, isEmpty);
      await tap(tester, '取消');
      expect(state.client.posts, isEmpty);
      await tap(tester, '通过');
      await tap(tester, '确认通过');
      expect(state.client.posts.single, endsWith('/orders/12/approve'));
      await finish(tester);
    },
  );
  testWidgets(
    'main tabs work on a narrow screen and manual approval stays available',
    (tester) async {
      final state = await boot(tester);
      await tap(tester, '7 天内到期及已到期');
      expect(find.text('生产环境 · Web 01'), findsOneWidget);
      expect(find.text('数据库 · Test'), findsNothing);
      await tap(tester, '全部');
      expect(find.text('数据库 · Test'), findsOneWidget);
      await tap(tester, '用户');
      await tester.tap(find.text("已禁用").first);
      await tester.pumpAndSettle();
      expect(find.text('chen'), findsNothing);
      await tap(tester, '工单');
      await tester.tap(find.byTooltip('登录与维护确认'));
      await tester.pumpAndSettle();
      expect(find.text('3628'), findsOneWidget);
      expect(state.client.posts, isEmpty);
      await tap(tester, '拒绝');
      expect(state.client.posts.single, endsWith('/decision'));
      await finish(tester);
    },
  );
  testWidgets('wallet approval can be cancelled without sending a write', (
    tester,
  ) async {
    final state = await boot(tester);
    await tap(tester, '钱包订单');
    await tap(tester, '通过');
    expect(find.text('确认通过'), findsOneWidget);
    await tap(tester, '取消');
    expect(state.client.posts, isEmpty);
    await finish(tester);
  });
}
