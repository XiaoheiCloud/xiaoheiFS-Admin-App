import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:opensource_adminapp/app_state.dart';
import 'package:opensource_adminapp/screens/servers_screen.dart';
import 'package:opensource_adminapp/services/api_client.dart';
import 'package:opensource_adminapp/widgets/console.dart';

class _Client extends ApiClient {
  _Client() : super(baseUrl: 'https://mock.invalid');
  final requests = <Map>[];
  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
  }) async {
    if (path.endsWith('/system-images')) expect(query, {'plan_group_id': '24'});
    return {
      'items': switch (path.split('/').last) {
        'users' => [
          {'id': 1, 'username': 'tester'},
        ],
        'goods-types' => [
          {'id': 2, 'name': '测试云'},
        ],
        'regions' => [
          {'id': 3, 'name': '华南'},
        ],
        'plan-groups' => [
          {'id': 24, 'line_id': 77, 'region_id': 3, 'name': '广州一区'},
        ],
        'packages' => [
          {
            'id': 7,
            'name': '标准模板',
            'monthly_price': 32,
            'cores': 2,
            'memory_gb': 4,
          },
        ],
        'system-images' => [
          {'id': 12, 'name': 'Debian', 'enabled': true},
        ],
        _ => [],
      },
    };
  }

  @override
  Future<Map<String, dynamic>> postJson(
    String path, {
    Object? body,
    Map<String, String>? query,
    http.Client? transport,
  }) async {
    expect(path, '/admin/api/v1/vps');
    requests.add(body as Map);
    return {};
  }
}

class _State extends AppState {
  @override
  final _Client apiClient = _Client();
}

void main() {
  testWidgets(
    'provision requires image and explicit confirmation, using the package upstream line',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 760);
      addTearDown(t.view.reset);
      final state = _State();
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: consoleTheme(),
            home: const Scaffold(body: ServersScreen()),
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

      await tap(find.text('新建记录'));
      expect(
        t.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        false,
      );
      await tap(find.byType(SwitchListTile));
      await t.enterText(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            )
            .first,
        'test-01',
      );
      final names = ['tester', '测试云', '华南', '广州一区', '标准模板'];
      for (final (i, name) in names.indexed) {
        await tap(find.byType(DropdownButtonFormField<int>).at(i));
        await tap(find.textContaining(name).last);
      }
      await tap(find.text('下一步'));
      expect(state.apiClient.requests, isEmpty);
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '确认开通'))
            .onPressed,
        isNull,
      );
      await tap(find.byType(DropdownButtonFormField<int>).last);
      await tap(find.text('Debian').last);
      expect(state.apiClient.requests, isEmpty);
      await tap(find.text('确认开通'));
      final body = state.apiClient.requests.single;
      expect(body['provision'], true);
      expect(body['system_id'], 12);
      expect(body['package_id'], 7);
      expect(body.containsKey('line_id'), false);
      expect(t.takeException(), isNull);
    },
  );
}
