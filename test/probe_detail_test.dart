import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:opensource_adminapp/app_state.dart';
import 'package:opensource_adminapp/services/api_client.dart';
import 'package:opensource_adminapp/screens/probe_detail_screen.dart';
import 'package:opensource_adminapp/widgets/console.dart';

class ProbeClient extends ApiClient {
  ProbeClient() : super(baseUrl: 'https://example.invalid');
  bool failSla = false, failProbe = false;
  int slas = 0, details = 0, forced = 0;
  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
  }) async {
    if (path.endsWith('/sla')) {
      slas++;
      if (failSla) throw Exception('offline');
      return {
        'sla': {'uptime_percent': 99.98, 'online_seconds': 604679},
      };
    }
    expect(path, '/admin/api/v1/probes/17');
    details++;
    if (query?['refresh'] == '1') forced++;
    if (failProbe) throw Exception('offline');
    return {
      'online': true,
      'probe': {
        'id': 17,
        'name': '华东生产节点',
        'agent_id': 'sh-prod-02',
        'status': 'offline',
        'os_type': 'linux',
        'tags': ['上海', '主控'],
        'last_heartbeat_at': DateTime.now().toIso8601String(),
        'last_snapshot_at': DateTime.now().toIso8601String(),
        'snapshot': {
          'system': {
            'uptime': 863000,
            'platform': 'OpenCloudOS 9',
            'hostname': 'sh-prod-02',
            'kernel': '6.6.0-17',
          },
          'cpu': {
            'model': 'Intel Xeon Platinum',
            'cores': 8,
            'usage_percent': 27.2,
          },
          'memory': {
            'total': 8589934592,
            'used': 5368709120,
            'usage_percent': 62.5,
          },
          'disks': [
            {
              'mount': '/',
              'fs': 'ext4',
              'total': 85899345920,
              'used': 21474836480,
              'usage_percent': 25,
            },
          ],
          'ports': [
            for (int i = 0; i < 12; i++)
              {
                'port': 8000 + i,
                'listen': i != 4,
                'proto': 'tcp',
                'process_name': 'server-$i',
              },
          ],
        },
      },
    };
  }
}

class _State extends AppState {
  @override
  final ProbeClient apiClient = ProbeClient();
}

Future<ProbeClient> openProbe(WidgetTester t, {bool fail = false}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(320, 720);
  addTearDown(t.view.reset);
  final state = _State();
  state.apiClient.failSla = fail;
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: consoleTheme(),
        home: const ProbeDetailScreen(probeId: 17),
      ),
    ),
  );
  await t.pumpAndSettle();
  return state.apiClient;
}

void main() {
  testWidgets(
    'mobile probe separates resources, system, searchable ports and log controls',
    (t) async {
      await openProbe(t);
      expect(find.text('在线'), findsOneWidget);
      expect(find.text('99.98%'), findsOneWidget);
      expect(find.text('27.2%'), findsOneWidget);
      expect(find.text('开始读取'), findsNothing);
      Future<void> tap(String label) async {
        await t.tap(find.text(label).first);
        await t.pumpAndSettle();
      }

      await tap('系统');
      expect(find.text('OpenCloudOS 9'), findsOneWidget);
      await tap('端口');
      await t.enterText(find.byType(TextField).first, '8011');
      await t.pumpAndSettle();
      expect(find.text('server-11'), findsOneWidget);
      expect(find.text('server-0'), findsNothing);
      await tap('日志');
      expect(find.text('开始读取'), findsOneWidget);
      await tap('日志设置');
      expect(find.text('自动滚动'), findsOneWidget);
      await tap('取消');
      await tap('概览');
      expect(find.text('62.5%'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'SLA failure does not block monitoring or trigger repeated snackbars',
    (t) async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final api = await openProbe(t, fail: true);
      expect(find.text('27.2%'), findsOneWidget);
      api.failProbe = true;
      await t.pump(const Duration(seconds: 5));
      await t.pump();
      expect(api.details, 2);
      expect(api.slas, 1);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('27.2%'), findsOneWidget);
      api.failSla = api.failProbe = false;
      await t.tap(find.byTooltip('刷新快照'));
      await t.pumpAndSettle();
      expect(api.forced, 1);
      expect(find.text('99.98%'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
}
