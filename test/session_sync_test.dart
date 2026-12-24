import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:opensource_adminapp/app_state.dart';
import 'package:opensource_adminapp/models/auth_tokens.dart';
import 'package:opensource_adminapp/models/session.dart';
import 'package:opensource_adminapp/screens/login_approvals.dart';
import 'package:opensource_adminapp/services/api_client.dart';

class Channel extends Stream<dynamic> implements WebSocket {
  final controller = StreamController<String>();
  @override
  Duration? pingInterval;
  @override
  int? closeCode;
  @override
  String? closeReason;
  @override
  Future<void> close([int? code, String? reason]) => controller.close();
  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => controller.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  void sync(String? id, {String? purpose}) => controller.add(
    jsonEncode({
      'type': 'approval.sync',
      'server_time': 123,
      'pending': id == null
          ? null
          : {
              'id': id.padLeft(32, '0'),
              'number': id,
              'expires_at': 243,
              if (purpose != null) 'purpose': purpose,
            },
    }),
  );
}

class Channels extends ApiClient {
  Channels() : super(baseUrl: 'https://test.invalid', token: 'example');
  final sockets = <Channel>[];
  @override
  Future<WebSocket> connectApproval() async {
    final socket = Channel();
    sockets.add(socket);
    return socket;
  }
}

class Demo extends AppState {
  final client = Channels();
  @override
  ApiClient get apiClient => client;
  @override
  Session get session => const Session(
    apiUrl: 'https://test.invalid',
    username: 'a',
    authType: 'password',
  );
}

class RotatingDemo extends Demo {
  int renewals = 0;
  @override
  Future<AuthTokens?> refreshTokens() async {
    renewals++;
    client.token = 'new';
    return const AuthTokens(
      accessToken: 'new',
      refreshToken: 'updated',
      expiresIn: 3600,
    );
  }
}

void main() {
  testWidgets(
    '4401 rotates once and avoids a refresh loop if the replacement is rejected',
    (t) async {
      final state = RotatingDemo();
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: const MaterialApp(home: LoginApprovals(child: Scaffold())),
        ),
      );
      await t.pump(const Duration(milliseconds: 1));
      final old = state.client.sockets.single;
      old.closeCode = 4401;
      unawaited(old.close());
      await t.pump();
      await t.pump(const Duration(milliseconds: 5));
      expect(state.renewals, 1);
      expect(state.client.token, 'new');
      expect(state.client.sockets, hasLength(2));
      final next = state.client.sockets.last;
      next.closeCode = 4401;
      unawaited(next.close());
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(state.renewals, 1);
      expect(state.client.sockets, hasLength(2));
      await t.pumpWidget(const SizedBox());
      await t.pump();
    },
  );

  test(
    'websocket upgrade and image upload use the authenticated administrator API',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((req) async {
          expect(req.headers.value('authorization'), 'Bearer sample');
          expect(req.uri.query, isEmpty);
          if (WebSocketTransformer.isUpgradeRequest(req)) {
            expect(req.uri.path, '/admin/api/v1/auth/approval/ws');
            final peer = await WebSocketTransformer.upgrade(req);
            peer.add('approval.sync');
            await peer.close();
          } else {
            expect(req.uri.path, '/admin/api/v1/uploads');
            final body = await utf8.decoder.bind(req).join();
            expect(body, contains('name="file"; filename="a.png"'));
            req.response.write('{"url":"/uploads/a.png"}');
            await req.response.close();
          }
        });
        final client = ApiClient(
          baseUrl: 'http://127.0.0.1:${server.port}',
          token: 'sample',
        );
        final channel = await client.connectApproval();
        expect(await channel.first, 'approval.sync');
        await channel.close();
        expect(
          (await client.uploadImage('a.png', [1, 2, 3]))['url'],
          '/uploads/a.png',
        );
      }, _LocalHttp());
    },
  );

  testWidgets(
    'sync respects server clock, duplicates, replacement and cancellation',
    (t) async {
      final state = Demo();
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: const MaterialApp(home: LoginApprovals(child: Scaffold())),
        ),
      );
      await t.pump(const Duration(milliseconds: 1));
      final socket = state.client.sockets.single;
      socket.sync('0032');
      await t.pumpAndSettle();
      socket.sync('0032');
      await t.pumpAndSettle();
      expect(find.text('0032'), findsOneWidget);
      expect(find.text('同意登录'), findsOneWidget);
      socket.sync('0312', purpose: 'maintenance');
      await t.pumpAndSettle();
      expect(find.text('0032'), findsNothing);
      expect(find.text('0312'), findsOneWidget);
      expect(find.text('同意授权'), findsOneWidget);
      expect(find.text('同意登录'), findsNothing);
      socket.sync(null);
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      expect(socket.controller.isClosed, isTrue);
    },
  );
  test(
    'refresh rotation coalesces, persists and distinguishes rejection from downtime',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var count = 0;
        var code = 200;
        server.listen((req) async {
          count++;
          await req.drain<void>();
          req.response.statusCode = code;
          req.response.write(
            jsonEncode(
              code == 200
                  ? {
                      'access_token': 'second',
                      'refresh_token': 'new',
                      'expires_in': 3600,
                    }
                  : {'error': 'invalid refresh token'},
            ),
          );
          await req.response.close();
        });
        final state = AppState();
        await state.loginWithPassword(
          apiUrl: 'http://127.0.0.1:${server.port}',
          username: 'a',
          tokens: const AuthTokens(
            accessToken: 'first',
            refreshToken: 'before',
            expiresIn: 5,
          ),
        );
        final client = state.apiClient!;
        await Future.wait([
          state.ensureFresh(),
          state.ensureFresh(),
          client.refreshAuth!(),
        ]);
        expect(count, 1);
        expect(client.token, 'second');
        final other = AppState();
        await other.load();
        expect(other.session?.refreshToken, 'new');
        code = 503;
        await state.refreshTokens();
        expect(state.session?.refreshToken, 'new');
        code = 401;
        await state.refreshTokens();
        expect(state.session, isNull);
      }, _LocalHttp());
    },
  );
}

class _LocalHttp extends HttpOverrides {}
