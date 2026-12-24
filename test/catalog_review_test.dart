import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:opensource_adminapp/screens/catalog/catalog_review.dart';
import 'package:opensource_adminapp/screens/catalog/catalog_sync_sheet.dart';
import 'package:opensource_adminapp/services/api_client.dart';
import 'package:opensource_adminapp/widgets/console.dart';

final rev = 'a' * 64, undo = 'b' * 64;
Map<String, dynamic> preview() => {
  'revision': rev,
  'undo': undo,
  'changes': [
    {
      'key': 'r',
      'region': '华南',
      'field': '地区绑定',
      'before': '未绑定',
      'after': '华南 · #9',
      'checked': true,
    },
    {
      'key': 'l',
      'region': '华南',
      'line': '广州',
      'field': '线路名称',
      'before': '广州一区',
      'after': '广州一区 BGP',
      'checked': true,
      'requires': ['r'],
    },
    {
      'key': 's',
      'region': '华南',
      'line': '广州',
      'product': '标准套餐',
      'field': '套餐规格',
      'before': '1 核',
      'after': '2 核',
      'checked': false,
      'requires': ['l'],
    },
    {
      'key': 'p',
      'region': '华南',
      'line': '广州',
      'product': '标准套餐',
      'field': '保留本地售价',
      'before': '¥39.90',
      'after': '报价 ¥29.90',
      'reason': '未启用跟价',
      'checked': true,
      'disabled': true,
    },
  ],
};

class Client extends ApiClient {
  Client() : super(baseUrl: 'https://example.com');
  final calls = <Map<String, dynamic>>[];
  bool stale = false;
  @override
  Future<Map<String, dynamic>> postJson(
    String path, {
    Object? body,
    Map<String, String>? query,
    http.Client? transport,
  }) async {
    expect(path, '/admin/api/v1/goods-types/3/sync-automation');
    expect(query?['review'], '1');
    expect(query?['mode'], 'review');
    final payload = jsonDecode(jsonEncode(body)) as Map<String, dynamic>;
    calls.add(payload);
    if (payload['action'] == 'preview') return preview();
    if (stale) throw ApiException(status: 409, message: '目录已变化');
    return {'applied': 2};
  }
}

void main() {
  test('recommendations, nested dependencies, protected and stale items', () {
    final review = CatalogReview.fromJson(preview());
    expect(review.selected, {'r', 'l'});
    review.toggle(['r'], false);
    expect(review.selected, isEmpty);
    review.toggle(['s', 'p'], true);
    expect(review.selected, {'r', 'l', 's'});
    review.toggle(['l'], false);
    expect(review.selected, {'r'});
    review.reset();
    expect(review.selected, {'r', 'l'});
    expect(
      () => CatalogReview.fromJson({'products': 1}),
      throwsFormatException,
    );
    expect(
      CatalogReview.fromJson({'revision': rev, 'changes': null}).rows,
      isEmpty,
    );
  });
  Future<Client> open(WidgetTester t, {int line = 0}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
    final client = Client();
    await t.pumpWidget(
      MaterialApp(
        theme: consoleTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showCatalogSync(
                context,
                client: client,
                id: 3,
                name: '商品类型超长名称测试',
                lineId: line,
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    return client;
  }

  Future<void> tap(WidgetTester t, String label) async {
    final f = find.text(label).last;
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('phone previews, selects group, confirms selected keys only', (
    t,
  ) async {
    final c = await open(t);
    expect(c.calls.single['action'], 'preview');
    expect(c.calls.single['scopes'], ['regions', 'lines', 'images']);
    await tap(t, '套餐');
    expect(c.calls.last['scopes'], contains('products'));
    await tap(t, '标准套餐');
    await tap(t, '应用所选 (3)');
    expect(c.calls.every((p) => p['action'] == 'preview'), isTrue);
    await tap(t, '确认应用');
    expect(c.calls.last['selected'], ['r', 'l', 's']);
    expect(c.calls.last['revision'], rev);
    expect(c.calls.last['action'], 'apply');
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'line images use the upstream line and stale result cannot be replayed',
    (t) async {
      final c = await open(t, line: 73);
      c.stale = true;
      expect(c.calls.single['scopes'], ['images']);
      expect(c.calls.single['line_id'], 73);
      expect(find.text('撤销上次'), findsNothing);
      await tap(t, '应用所选 (2)');
      await tap(t, '确认应用');
      expect(find.textContaining('目录已变化'), findsOneWidget);
      expect(c.calls.length, 2);
      await tap(t, '重新计算');
      expect(c.calls.last['action'], 'preview');
      await tap(t, '取消');
      expect(c.calls.length, 3);
    },
  );
  testWidgets('undo has separate confirmation and revision', (t) async {
    final c = await open(t);
    await tap(t, '撤销上次');
    await tap(t, '确认撤销');
    expect(c.calls.last['action'], 'undo');
    expect(c.calls.last['revision'], undo);
    expect(c.calls.last['confirm'], true);
    expect(c.calls.last['selected'], isEmpty);
  });

  testWidgets('force requires reconfirmation after a selection change', (
    t,
  ) async {
    final client = await open(t);
    await tap(t, '只新增');
    expect(client.calls.last['mode'], 'new');
    await tap(t, '优先上游');
    expect(client.calls.last['mode'], 'force');
    bool enabled() =>
        t.widget<FilledButton>(find.byType(FilledButton).last).onPressed !=
        null;
    expect(enabled(), isFalse);
    await tap(t, '确认用所选上游值替换本地设置');
    expect(enabled(), isTrue);
    await tap(t, '华南');
    expect(enabled(), isFalse);
    await tap(t, '恢复推荐');
    expect(enabled(), isFalse);
    await tap(t, '确认用所选上游值替换本地设置');
    await tap(t, '应用所选 (2)');
    await tap(t, '确认应用');
    expect(client.calls.last['confirm'], isTrue);
    expect(client.calls.last['mode'], 'force');
    expect(client.calls.last['selected'], ['r', 'l']);
  });
  testWidgets(
    'deselecting every scope stops the preview and clears selection',
    (t) async {
      final client = await open(t);
      await tap(t, '地区');
      await tap(t, '线路');
      await tap(t, '系统镜像');
      expect(client.calls.length, 3);
      expect(find.text('请至少选择一个同步范围'), findsOneWidget);
      expect(find.text('应用所选 (0)'), findsOneWidget);
    },
  );
}
