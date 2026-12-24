import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opensource_adminapp/screens/realname_records_screen.dart';
import 'widget_test.dart' as fixtures;

void main() {
  testWidgets(
    'tickets appear before profile lookup and refresh reuses the same labels',
    (t) async {
      final app = await fixtures.boot(t, width: 365);
      final waiting = Completer<void>();
      app.client.identityWait = waiting.future;
      await fixtures.tap(t, '工单');
      expect(find.text('云服务器无法连接'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(app.client.identityBatches, 1);
      waiting.complete();
      await t.pumpAndSettle();
      expect(find.textContaining('chen'), findsWidgets);
      await t.tap(find.byTooltip('刷新工单管理'));
      await t.pumpAndSettle();
      expect(app.client.calls.where((e) => e == 'tickets'), hasLength(2));
      expect(app.client.identityBatches, 1);
      await fixtures.finish(t);
    },
  );

  testWidgets(
    'realname tiles can be built after scrolling and keep numbers separate',
    (t) async {
      final app = await fixtures.boot(t, width: 365);
      app.client.verifications = List.generate(
        20,
        (i) => {
          'id': i + 1,
          'user_id': i + 1,
          'real_name': '测试用户$i',
          'id_number': 'TEST-ID-$i',
          'status': 'verified',
          'provider': 'manual',
          'created_at': '2026-12-22T18:00:00Z',
        },
      );
      t
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute(builder: (_) => const RealnameRecordsScreen()),
          );
      await t.pumpAndSettle();
      final list = find.byKey(const PageStorageKey('认证记录'));
      expect(find.text('测试用户0'), findsOneWidget);
      for (var i = 0; i < 6; i++) {
        await t.drag(list, const Offset(0, -380));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }
      expect(find.byType(ErrorWidget), findsNothing);
      expect(find.textContaining('TEST-ID-'), findsNothing);
      final view = find.text('查看证件号码').hitTestable().first;
      await t.tap(view);
      await t.pumpAndSettle();
      expect(find.textContaining('TEST-ID-'), findsOneWidget);
      await fixtures.finish(t);
    },
  );
}
