import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opensource_adminapp/app_state.dart';
import 'package:opensource_adminapp/screens/payment_providers_screen.dart';
import 'package:opensource_adminapp/services/api_client.dart';
import 'package:opensource_adminapp/widgets/console.dart';
import 'package:provider/provider.dart';

class _Api extends ApiClient {
  _Api() : super(baseUrl: 'https://test.invalid');
  final writes = <(String, Object?)>[];
  bool multiple = false, fail = false;
  @override
  Future<JsonMap> getJson(String path, {Map<String, String>? query}) async {
    if (path.endsWith('/plugins')) {
      return {
        'items': [
          for (final id in ['default', 'store2'])
            {
              'category': 'payment',
              'plugin_id': 'ezpay',
              'instance_id': id,
              'enabled': true,
              'loaded': true,
              'manifest': {
                'capabilities': {
                  'payment': {
                    'methods': ['alipay'],
                  },
                },
              },
            },
        ],
      };
    }
    expect(path, '/admin/api/v1/payments/providers');
    expect(query?['include_disabled'], 'true');
    return {
      'items': [
        {
          'key': 'ezpay.alipay',
          'name': '易支付',
          'channel_enabled': false,
          'enabled': true,
          'order_enabled': true,
          'wallet_enabled': true,
        },
        if (multiple)
          {
            'key': 'ezpay.store2.alipay',
            'channel_enabled': true,
            'order_enabled': true,
            'wallet_enabled': false,
          },
        {
          'key': 'balance',
          'channel_enabled': true,
          'wallet_enabled': true,
          'order_enabled': true,
          'config_json': '{"preserve":true}',
        },
      ],
    };
  }

  @override
  Future<JsonMap> patchJson(
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async {
    writes.add((path, body));
    if (fail) throw Exception('offline');
    return {'ok': true};
  }
}

class _State extends AppState {
  @override
  final _Api apiClient = _Api();
}

void main() {
  Future<_Api> open(WidgetTester t, {bool multiple = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 720);
    addTearDown(t.view.reset);
    final state = _State();
    state.apiClient.multiple = multiple;
    await t.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          theme: consoleTheme(),
          home: const PaymentProvidersScreen(),
        ),
      ),
    );
    await t.pumpAndSettle();
    return state.apiClient;
  }

  Finder tile(String key) => find.byKey(ValueKey(key));
  bool value(WidgetTester t, String key) =>
      t.widget<SwitchListTile>(tile(key)).value;
  Future<void> change(WidgetTester t, String key, {bool cancel = false}) async {
    await t.ensureVisible(tile(key));
    await t.pumpAndSettle();
    await t.tap(tile(key));
    await t.pumpAndSettle();
    await t.tap(find.text(cancel ? '取消' : '确认'));
    await t.pumpAndSettle();
  }

  testWidgets(
    'disabled EZPay channel keeps both scene choices and never aliases another store',
    (t) async {
      final c = await open(t);
      expect(find.textContaining('ezpay/store2'), findsOneWidget);
      expect(tile('ezpay.store2.alipay:channel'), findsNothing);
      expect(value(t, 'ezpay.alipay:channel'), isFalse);
      expect(value(t, 'ezpay.alipay:order'), isTrue);
      expect(value(t, 'ezpay.alipay:wallet'), isTrue);
      await change(t, 'ezpay.alipay:channel', cancel: true);
      expect(c.writes, isEmpty);
      await change(t, 'ezpay.alipay:channel');
      expect(
        c.writes.single.$1,
        '/admin/api/v1/payments/providers/ezpay.alipay',
      );
      expect(c.writes.single.$2, {'enabled': true});
      expect(find.text('订单、充值'), findsOneWidget);
      await change(t, 'ezpay.alipay:wallet');
      expect(c.writes.last.$2, {'scene': 'wallet', 'enabled': false});
      expect(value(t, 'ezpay.alipay:channel'), isTrue);
      c.fail = true;
      await change(t, 'ezpay.alipay:order');
      expect(value(t, 'ezpay.alipay:order'), isTrue);
    },
  );
  testWidgets('server-issued instance channel routes to its own provider key', (
    t,
  ) async {
    final c = await open(t, multiple: true);
    await change(t, 'ezpay.store2.alipay:order');
    expect(
      c.writes.single.$1,
      '/admin/api/v1/payments/providers/ezpay.store2.alipay',
    );
    expect(c.writes.single.$2, {'scene': 'order', 'enabled': false});
    expect(value(t, 'ezpay.alipay:order'), isTrue);
  });
  testWidgets('balance cannot recharge itself and retains existing config', (
    t,
  ) async {
    final c = await open(t);
    await change(t, 'balance:channel');
    expect(tile('balance:wallet'), findsNothing);
    expect(c.writes.single.$2, {
      'enabled': false,
      'config_json': '{"preserve":true}',
    });
  });
}
