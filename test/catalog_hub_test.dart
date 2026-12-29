import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:opensource_adminapp/screens/catalog/catalog_hub_screen.dart';
import 'package:opensource_adminapp/app_state.dart';
import 'package:opensource_adminapp/widgets/console.dart';
import 'catalog_review_test.dart' show Client;

class _CatalogState extends AppState {
  @override
  final _CatalogClient apiClient = _CatalogClient();
}

class _CatalogClient extends Client {
  Map<String, dynamic>? saved;
  @override
  Future<Map<String, dynamic>> patchJson(
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async {
    expect(path, '/admin/api/v1/packages/3');
    saved = body as Map<String, dynamic>;
    return {};
  }

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
  }) async {
    if (path.endsWith('/capabilities')) {
      expect(path, '/admin/api/v1/goods-types/3/capabilities');
      return {
        'goods_type_id': 3,
        'provider': {
          'fields': [
            {
              'name': '独立 IP',
              'type': 'boolean',
              'change': 'free',
              'key': 'public_ip',
            },
          ],
        },
      };
    }
    final items = switch (path.split('/').last) {
      'goods-types' => [
        {
          'id': 3,
          'name': '云服务器 · 高性能计算型',
          'active': true,
          'code': 'CVM',
          'automation_plugin_id': 'lightboat',
          'automation_instance_id': 'default',
        },
      ],
      'lines' => [
        {
          'id': 57,
          'line_id': 73,
          'name': '广州一区 · 电信联通移动三网优化',
          'region_id': 45,
          'active': true,
        },
      ],
      'regions' => [
        {'id': 45, 'name': '华南', 'active': true},
      ],
      'packages' => [
        {
          'id': 3,
          'plan_group_id': 57,
          'name': '标准型 S5',
          'cores': 2,
          'memory_gb': 4,
          'disk_gb': 80,
          'bandwidth_mbps': 10,
          'active': true,
          'visible': true,
          'monthly_price': 39.90,
          'integration_package_id': 8,
          'price_sync': 'follow',
          'price_percent': 130,
          'provider_values': {'retired': 4, 'public_ip': false},
          'capacity_remaining': 18,
        },
      ],
      _ => [],
    };
    return {'items': items};
  }
}

void main() {
  testWidgets(
    'editing an advanced switch preserves retired parameters and skips upstream prices',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 760);
      addTearDown(t.view.reset);
      final state = _CatalogState();
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: consoleTheme(),
            home: const CatalogHubScreen(),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.text('套餐').first);
      await tap(find.text('编辑').first);
      expect(find.text('独立 IP'), findsOneWidget);
      await tap(find.byType(Switch).first);
      await tap(find.text('保存'));
      final payload = state.apiClient.saved!;
      expect(payload['provider_values'], {'retired': 4, 'public_ip': true});
      expect(payload.containsKey('monthly_price'), false);
      expect(payload.containsKey('integration_package_id'), false);
      expect(payload['disk_gb'], isA<int>());
    },
  );

  testWidgets('compact actions fit, all three sync entry points preview only', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 720);
    addTearDown(t.view.reset);
    final state = _CatalogState();
    await t.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: consoleTheme(),
          home: const CatalogHubScreen(),
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    final top = find.byIcon(Icons.sync);
    final header = t.getCenter(top);
    expect(
      (t.getCenter(find.byType(DropdownButtonFormField<int>).first).dy -
              header.dy)
          .abs(),
      lessThan(10),
    );
    await tap(find.text('同步').last);
    await tap(find.text('取消'));
    await tap(find.text('套餐').first);
    expect(
      t.getCenter(find.text('批量生成')).dy,
      t.getCenter(find.text('新增套餐')).dy,
    );
    await tap(top);
    await tap(find.text('套餐').last);
    await tap(find.text('取消'));
    await tap(find.text('系统镜像').first);
    await tap(find.text('选择同步线路').last);
    await tap(find.textContaining('(73)').last);
    await tap(find.text('同步镜像'));
    final calls = state.apiClient.calls;
    expect(calls.length, 4);
    expect(calls.last['line_id'], 73);
    expect(calls.every((c) => c['action'] == 'preview'), isTrue);
    expect(t.takeException(), isNull);
  });
}
