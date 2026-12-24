import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:opensource_adminapp/app_state.dart';
import 'package:opensource_adminapp/screens/market/market.dart';
import 'package:opensource_adminapp/screens/market/controller.dart';
import 'package:opensource_adminapp/services/github_discussion.dart';
import 'package:opensource_adminapp/widgets/console.dart';

import 'plugin_market_test.dart' show MarketClient;

class _State extends AppState {
  @override
  final _Api apiClient = _Api();
}

class _Api extends MarketClient {
  int lists = 0, catalogs = 0;
  final status = <String, dynamic>{
    'Current': 'v0.4.2-beta.10',
    'OS': 'linux',
    'Arch': 'amd64',
    'Settings': {'auto': true, 'channel': 'beta', 'source': 'auto'},
    'Available': true,
    'Latest': {
      'Tag': 'v0.4.3',
      'Sources': ['cnb'],
      'Size': 5000000,
    },
    'History': [
      {
        'ID': 'job',
        'From': 'v0.4.1',
        'To': 'v0.4.2-beta.10',
        'State': 'success',
        'Admin': 1,
      },
    ],
    'Rollbacks': [
      {'ID': 'job'},
    ],
  };
  @override
  Future<Data> getJson(String path, {Map<String, String>? query}) async {
    if (path.endsWith('/system-update/status')) return status;
    if (path.endsWith('/plugins')) {
      lists++;
      return {
        'items': [
          {
            'plugin_id': 'lightboat',
            'category': 'automation',
            'name': 'raw',
            'instance_id': 'default',
            'version': '0.1.1',
            'signature_status': 'official',
            'enabled': true,
            'health_status': 'HEALTH_STATUS_OK',
          },
        ],
      };
    }
    if (path.endsWith('/plugin-market/status')) catalogs++;
    return super.getJson(path, query: query);
  }

  @override
  Future<Data> postJson(
    String path, {
    Map<String, String>? query,
    Object? body,
    http.Client? transport,
  }) async {
    expect(path, '/admin/api/v1/system-update/action');
    writes.add(body as Data);
    return status;
  }
}

void main() {
  Future<_Api> open(WidgetTester t, Widget screen) async {
    t.view.physicalSize = const Size(320, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = _State();
    s.apiClient.native = true;
    s.apiClient.item.addAll({
      'Category': 'automation',
      'plugin_id': 'lightboat',
    });
    await t.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: s,
        child: MaterialApp(theme: consoleTheme(), home: screen),
      ),
    );
    await t.pumpAndSettle();
    return s.apiClient;
  }

  Future<void> tap(WidgetTester t, String label) async {
    final f = find.text(label).last;
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets(
    'native system update and rollback need explicit consent but no TOTP',
    (t) async {
      final c = await open(t, const SystemUpdateScreen());
      await tap(t, '立即更新');
      await tap(t, '取消');
      expect(c.writes, isEmpty);
      await tap(t, '立即更新');
      expect(c.writes, isEmpty);
      await tap(t, '确认提交');
      expect(c.writes.single, {'action': 'install', 'tag': 'v0.4.3'});
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      await t.drag(find.byType(ListView).first, const Offset(0, -750));
      await t.pumpAndSettle();
      await tap(t, '回滚至 v0.4.1');
      expect(c.writes.length, 1);
      await tap(t, '确认提交');
      expect(c.writes.last, {
        'action': 'rollback',
        'tag': 'v0.4.1',
        'backup': 'job',
      });
    },
  );

  testWidgets('home update link opens the server update page without writing', (
    t,
  ) async {
    final c = await open(t, const Scaffold(body: SystemUpdateLink()));
    expect(find.text('有新版本'), findsOneWidget);
    await tap(t, '系统更新');
    expect(find.text('v0.4.2-beta.10'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
    expect(c.writes, isEmpty);
  });
  testWidgets('installed plugin actions fit a single row at 320px', (t) async {
    final c = await open(t, const PluginCenter());
    await tap(t, '已安装');
    final y = t.getCenter(find.text('刷新')).dy;
    for (final label in ['发现插件', '市场安装']) {
      expect(t.getCenter(find.text(label)).dy, closeTo(y, 1));
    }
    await tap(t, '刷新');
    expect(c.lists, 2);
    await tap(t, '市场安装');
    expect(find.text('查看详情'), findsOneWidget);
  });

  testWidgets(
    'installed plugin links by category and plugin id, cache is session scoped',
    (t) async {
      final c = await open(t, const PluginCenter());
      await tap(t, '已安装');
      expect(find.text('示例支付'), findsOneWidget);
      await tap(t, '商店详情 ›');
      expect(find.text('功能与权限'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await tap(t, '插件市场');
      await tap(t, '已安装');
      expect(c.lists, 1);
      final other = MarketController(c)..start();
      expect(other.items.single['Title'], '示例支付');
      other.dispose();
      expect(c.catalogs, 1);
      c.token = 'different';
      expect(PluginCache.of(c).view, isEmpty);
      expect(PluginCache.of(c).installed, isNull);
    },
  );

  test(
    'GitHub post, reply and rating edit use separate mutations after paged lookup',
    () async {
      final writes = <Data>[];
      final git = GitHubDiscussion(
        MockClient((req) async {
          expect(req.url.toString(), 'https://api.github.com/graphql');
          expect(req.headers['authorization'], 'Bearer example');
          expect(req.followRedirects, isFalse);
          final q = jsonDecode(req.body);
          final vars = q['variables'];
          http.Response ok(Data data) =>
              http.Response(jsonEncode({'data': data}), 200);
          if (vars['input'] != null) {
            writes.add(vars['input']);
            final edit = q['query'].contains('updateDiscussionComment');
            return ok({
              edit ? 'updateDiscussionComment' : 'addDiscussionComment': {
                'comment': {
                  'url': 'new',
                  'author': {'login': 'alice'},
                },
              },
            });
          }
          final first = vars['cursor'] == null;
          return ok({
            'viewer': {
              'login': 'alice',
              'databaseId': vars['number'] == 9 ? 122994609 : 1,
            },
            'repository': {
              'discussion': {
                'id': 'thread',
                'locked': vars['number'] == 8,
                'comments': {
                  'nodes': [
                    {
                      'id': first ? 'other' : 'rating',
                      'author': {'login': first ? 'bob' : 'alice'},
                      'url': first ? 'u' : 'v',
                      'body': '/rate 4\nversion: 1.0.0',
                      'isMinimized': false,
                    },
                  ],
                  'pageInfo': {'hasNextPage': first, 'endCursor': 'cursor'},
                },
              },
            },
          });
        }),
      );
      final topic = await git.find('example', 6);
      final reply = await git.find('example', 6, replyTo: 'u');
      final edit = await git.find('example', 6, rating: true);
      await expectLater(git.find('example', 8), throwsFormatException);
      expect((await git.find('example', 9, rating: true)).owner, isTrue);
      await expectLater(
        git.find('example', 6, replyTo: 'missing'),
        throwsFormatException,
      );
      expect(writes, isEmpty);
      await git.publish('example', topic, 'comment', reply: false);
      await git.publish('example', reply, 'reply', reply: true);
      await git.publish('example', edit, '/rate 5', reply: false);
      expect(writes, [
        {'discussionId': 'thread', 'body': 'comment'},
        {'discussionId': 'thread', 'replyToId': 'other', 'body': 'reply'},
        {'commentId': 'rating', 'body': '/rate 5'},
      ]);
    },
  );
}
