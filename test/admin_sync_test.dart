import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:http/http.dart' as http;
import 'package:opensource_adminapp/screens/catalog/catalog_hub_screen.dart';
import 'package:opensource_adminapp/screens/settings_extra_screens.dart';
import 'package:opensource_adminapp/app_state.dart';
import 'package:opensource_adminapp/services/api_client.dart';
import 'package:opensource_adminapp/widgets/console.dart';

typedef RowData = Map<String, dynamic>;

class _App extends AppState {
  @override
  final _Client apiClient = _Client();
}

class _Client extends ApiClient {
  _Client() : super(baseUrl: 'https://example.invalid');
  String category = 'automation';
  final writes = <String, RowData>{};
  final reads = <String>[];
  @override
  Future<RowData> getJson(String path, {Map<String, String>? query}) async {
    reads.add(path);
    final offset = int.parse(query?['offset'] ?? '0');
    final items = switch (path.split('/').last) {
      'plugins' => [
        {
          'category': category,
          'plugin_id': 'lightboat',
          'name': '轻舟',
          'instance_id': 'default',
          'enabled': true,
          'loaded': true,
        },
      ],
      'goods-types' => [
        for (final i in [1, 2])
          {
            'id': i,
            'name': '上游$i',
            'code': 'up$i',
            'active': true,
            'automation_plugin_id': 'lightboat',
          },
      ],
      'user-tiers' => [
        {'id': 1, 'name': 'VIP'},
      ],
      'discount-rules' => [
        {'id': 1, 'scope': 'package', 'discount_permille': 1000},
      ],
      'coupon-groups' => [
        {'id': 2, 'name': '云服务器', 'active': true},
      ],
      'coupons' => [
        {
          'id': offset + 1,
          'code': 'TEST$offset',
          'active': false,
          'product_group_id': 2,
          'discount_permille': 250,
          'total_limit': 0,
          'per_user_limit': 0,
          'starts_at': '2026-01-01T00:00:00Z',
          'ends_at': '2026-10-01T00:00:00Z',
          'note': 'old',
        },
      ],
      'settings' => [
        {'key': 'integration_sync_log_retention_days', 'value': '42'},
      ],
      _ => [],
    };
    if (path.endsWith('/config/schema')) {
      return {
        'json_schema': jsonEncode({
          'type': 'object',
          'properties': {
            'base_url': {'type': 'string', 'title': '上游地址'},
            'api_key': {'type': 'string', 'title': 'API Key', 'x-secret': true},
            'timeout': {'type': 'integer', 'default': 25},
          },
        }),
      };
    }
    if (path.endsWith('/automation-config')) {
      return {
        'plugin_id': 'lightboat',
        'config_json': jsonEncode({
          'base_url': path.contains('/1/')
              ? 'https://a.invalid'
              : 'https://b.invalid',
          'api_key': '',
        }),
      };
    }
    return {'items': items, if (path.endsWith('/coupons')) 'total': 201};
  }

  Future<RowData> write(String key, Object? body) async {
    writes[key] = body as RowData;
    return {'ok': true};
  }

  @override
  Future<RowData> putJson(
    String path, {
    Object? body,
    Map<String, String>? query,
  }) => write('PUT $path', body);
  @override
  Future<RowData> patchJson(
    String path, {
    Object? body,
    Map<String, String>? query,
  }) => write('PATCH $path', body);
  @override
  Future<RowData> postJson(
    String path, {
    Object? body,
    Map<String, String>? query,
    http.Client? transport,
  }) => write('POST $path', body);
}

Future<_Client> _open(
  WidgetTester t,
  Widget screen, {
  String category = 'automation',
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(360, 800);
  addTearDown(t.view.reset);
  final app = _App();
  app.apiClient.category = category;
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(theme: consoleTheme(), home: screen),
    ),
  );
  await t.pumpAndSettle();
  return app.apiClient;
}

Future<void> tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

void main() {
  for (final category in ['automation', 'payment', 'sms', 'kyc']) {
    testWidgets('instance controls for $category', (t) async {
      await _open(
        t,
        Scaffold(
          body: PluginsSettingsScreen(
            catalog: const [],
            onChanged: () {},
            onDetails: (_) {},
            onMarket: () {},
            preventLaunch: false,
          ),
        ),
        category: category,
      );
      expect(find.text('商品配置'), findsNothing);
      expect(
        find.text('配置'),
        category == 'automation' ? findsNothing : findsOneWidget,
      );
      await tap(t, find.text('更多').last);
      expect(
        find.text('新增实例'),
        ['sms', 'kyc'].contains(category) ? findsOneWidget : findsNothing,
      );
    });
  }
  testWidgets('goods editors read and write only the selected goods upstream', (
    t,
  ) async {
    final c = await _open(t, const CatalogHubScreen());
    await tap(t, find.text('编辑').first);
    expect(find.text('https://a.invalid'), findsOneWidget);
    await tap(t, find.text('保存').last);
    final saved = c.writes['PUT /admin/api/v1/goods-types/1']!;
    expect(saved.containsKey('automation_instance_id'), false);
    expect(jsonDecode(saved['automation_config_json'])['timeout'], 25);
    await tap(t, find.text('编辑').last);
    expect(find.text('https://b.invalid'), findsOneWidget);
    expect(find.text('https://a.invalid'), findsNothing);
    expect(c.reads.where((r) => r.endsWith('/config')), isEmpty);
  });
  testWidgets(
    'coupon paging and edits preserve zeros, disabled state and dates',
    (t) async {
      final c = await _open(t, const CouponSettingsAdvancedScreen());
      await tap(t, find.text('优惠码').first);
      for (var i = 0; i < 4; i++) {
        await tap(t, find.byTooltip('下一页').last);
      }
      await tap(t, find.text('TEST200'));
      await tap(t, find.text('保存').last);
      final data = c.writes['PATCH /admin/api/v1/coupons/201']!;
      expect(data['discount_permille'], 250);
      expect(data['starts_at'], '2026-01-01T00:00:00Z');
      expect(data['ends_at'], '2026-10-01T00:00:00Z');
      expect(data['note'], 'old');
      expect(data['active'], false);
      expect(data['total_limit'], 0);
      expect(data['per_user_limit'], 0);
      await tap(t, find.text('新增优惠码').last);
      expect(find.text('100'), findsOneWidget);
      expect(find.textContaining('2026-01-01'), findsNothing);
      await tap(t, find.text('取消').last);
      await tap(t, find.text('批量生成'));
      await tap(t, find.text('生成').last);
      expect(
        c.writes['POST /admin/api/v1/coupons/batch-generate']!['discount_permille'],
        100,
      );
      expect(find.text('TEST0'), findsOneWidget);
    },
  );
  testWidgets('user tier reduction uses ten-thousandths', (t) async {
    await _open(t, const UserTierSettingsAdvancedScreen());
    expect(find.textContaining('减免 10%'), findsOneWidget);
  });
  testWidgets('retention uses actual settings keys and preserves overrides', (
    t,
  ) async {
    final c = await _open(t, const DebugCenterScreen());
    await tap(t, find.text('保存策略'));
    final payload = c.writes['PATCH /admin/api/v1/settings']!;
    expect(
      {for (final row in payload['items']) row['key']: row['value']},
      {
        'audit_log_retention_days': '90',
        'automation_log_retention_days': '30',
        'integration_sync_log_retention_days': '42',
        'scheduled_task_run_retention_days': '14',
        'probe_status_event_retention_days': '30',
        'probe_log_session_retention_days': '7',
      },
    );
  });
}
