import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:opensource_adminapp/services/api_client.dart';

class _Loopback extends HttpOverrides {}

void main() {
  test(
    'slow read aborts; duplicate reads share a call, recovered reads work, writes never auto retry',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final client = ApiClient(
          baseUrl: 'http://127.0.0.1:${server.port}',
          readTimeout: const Duration(milliseconds: 900),
        );
        addTearDown(client.close);
        final calls = <String, int>{};
        final ports = <int>{};
        server.listen((req) async {
          final key = req.uri.path;
          final n = calls.update(key, (n) => n + 1, ifAbsent: () => 1);
          ports.add(req.connectionInfo!.remotePort);
          await req.drain<void>();
          if (key == '/slow' && n == 1) return;
          if (key == '/failOnce' && n == 1 || key == '/write') {
            req.response.statusCode = 503;
          }
          req.response.write('{"count":$n}');
          await req.response.close();
        });
        await Future.wait([client.getJson('/a'), client.getJson('/a')]);
        expect(calls['/a'], 1);
        await client.getJson('/b');
        expect(ports, hasLength(1));
        expect((await client.getJson('/failOnce'))['count'], 2);
        await expectLater(
          client.postJson('/write'),
          throwsA(isA<ApiException>()),
        );
        expect(calls['/write'], 1);
        await expectLater(
          client.getJson('/slow'),
          throwsA(isA<TimeoutException>()),
        );
        expect((await client.getJson('/slow'))['count'], 2);
      }, _Loopback());
    },
  );
}
