import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:opensource_adminapp/app_state.dart';
import 'package:opensource_adminapp/models/session.dart';
import 'package:opensource_adminapp/services/api_client.dart';
import 'package:opensource_adminapp/screens/login_approvals.dart';

class FakeClient extends ApiClient {
  FakeClient() : super(baseUrl: 'https://test.invalid');
  final pending = <Completer<Map<String, dynamic>>>[];
  final decisions = <Object?>[];
  @override
  Future<Map<String, dynamic>> postJson(
    String path, {
    http.Client? transport,
    Object? body,
    Map<String, String>? query,
  }) {
    if (path.endsWith('/pending')) {
      if (decisions.isNotEmpty) return Future.value({'status': 'idle'});
      final c = Completer<Map<String, dynamic>>();
      pending.add(c);
      return c.future;
    }
    if (!path.endsWith('/decision')) throw StateError(path);
    decisions.add(body);
    return Future.value({'ok': true});
  }
}

class FakeState extends AppState {
  final client = FakeClient();
  @override
  Session get session => const Session(
    username: 'alice',
    apiUrl: 'https://test.invalid',
    authType: 'password',
  );
  @override
  ApiClient get apiClient => client;
}

void main() {
  test('QR accepts only an opaque local administrator request', () {
    const id = '12345678901234567890123456789012';
    expect(approvalId('xiaoheifs://admin-login/$id'), id);
    for (final v in [
      null,
      'https://other.site/$id',
      'xiaoheifs://admin-login/$id?server=evil',
      'xiaoheifs://admin-login/short',
    ]) {
      expect(approvalId(v), isNull);
    }
  });
  testWidgets('network failures back off and listener resumes', (tester) async {
    final state = FakeState();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const MaterialApp(home: LoginApprovals(child: Scaffold())),
      ),
    );
    await tester.pump(const Duration(milliseconds: 10));
    state.client.pending.single.completeError(TimeoutException('offline'));
    await tester.pump(const Duration(milliseconds: 900));
    expect(state.client.pending, hasLength(1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(state.client.pending, hasLength(2));
    await tester.pump(const Duration(seconds: 2));
    expect(state.client.pending, hasLength(2));
    state.client.pending.last.complete({'status': 'idle'});
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final approve in [true, false]) {
    testWidgets('only foreground, no implicit approval, decision $approve', (
      tester,
    ) async {
      final state = FakeState();
      final client = state.client;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: const MaterialApp(home: LoginApprovals(child: Scaffold())),
        ),
      );
      await tester.pump(const Duration(milliseconds: 10));
      expect(client.pending, hasLength(1));
      final request = {
        'number': '1234',
        'id': 'a' * 32,
        'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 120,
        'ip': '127.0.0.1',
        'browser': 'Edge',
      };
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      client.pending.first.complete(request);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('1234'), findsNothing);
      expect(client.pending, hasLength(1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 10));
      expect(client.pending, hasLength(2));
      client.pending.last.complete(request);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('1234'), findsOneWidget);
      expect(client.decisions, isEmpty);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(approve ? '同意登录' : '拒绝'));
      await tester.pumpAndSettle();
      expect(client.decisions, [
        {'id': 'a' * 32, 'decision': approve ? 'approve' : 'deny'},
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'fallback polling dismisses cancelled maintenance without a decision',
    (t) async {
      final s = FakeState();
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: s,
          child: const MaterialApp(home: LoginApprovals(child: Scaffold())),
        ),
      );
      await t.pump(const Duration(milliseconds: 5));
      s.client.pending.single.complete({
        'id': 'b' * 32,
        'purpose': 'maintenance',
        'number': '0012',
        'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 120,
      });
      await t.pumpAndSettle();
      expect(find.text('0012'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
      expect(s.client.pending, hasLength(2));
      s.client.pending.last.complete({'status': 'idle'});
      await t.pumpAndSettle();
      expect(find.text('0012'), findsNothing);
      expect(s.client.decisions, isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final purpose in ['maintenance', 'unexpected']) {
    for (final allow in [true, false]) {
      testWidgets('approval purpose $purpose decision $allow', (t) async {
        final s = FakeState();
        await t.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: s,
            child: const MaterialApp(home: LoginApprovals(child: Scaffold())),
          ),
        );
        await t.pump(const Duration(milliseconds: 5));
        final id = 'a' * 32;
        s.client.pending.single.complete({
          'id': id,
          'purpose': purpose,
          'number': '0362',
          'browser': 'Chrome',
          'ip': '192.0.2.10',
          'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 120,
          'message': '授权当前网页操作，30 分钟内可继续操作。',
        });
        await t.pumpAndSettle();
        expect(find.text('同意登录'), findsNothing);
        expect(s.client.decisions, isEmpty);
        if (purpose == 'maintenance') {
          expect(find.text('授权插件与系统更新'), findsOneWidget);
          expect(find.text('0362'), findsOneWidget);
          expect(find.textContaining('30 分钟'), findsOneWidget);
          await t.tap(find.text(allow ? '同意授权' : '拒绝'));
          await t.pumpAndSettle();
          expect(s.client.decisions, [
            {
              'id': id,
              'purpose': purpose,
              'decision': allow ? 'approve' : 'deny',
            },
          ]);
        } else {
          expect(find.text('同意授权'), findsNothing);
        }
        await t.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
