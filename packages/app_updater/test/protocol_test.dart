import 'dart:convert';
import 'dart:io';
import 'package:app_updater/protocol.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show Ed25519;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final bytes = utf8.encode('real-apk');
  late Directory temp;
  late UpdateSpec spec;
  late List<int> raw;
  late String sig;
  late Release release;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('updater-test');
    final alg = Ed25519();
    final kp = await alg.newKeyPair();
    spec = UpdateSpec(
      'admin',
      'Org/Admin',
      base64Encode((await kp.extractPublicKey()).bytes),
    );
    raw = utf8.encode(
      jsonEncode({
        'app': 'admin',
        'channel': 'release',
        'version': '1.4',
        'versionCode': 12,
        'minVersionCode': 11,
        'changelog': '# Updates',
        'size': bytes.length,
        'sha256': sha256.convert(bytes).toString(),
        'downloads': [
          for (final s in [Feed.cnb, Feed.github])
            {'name': s.name, 'url': '${spec.base(s)}v1.4/release.apk'},
        ],
      }),
    );
    sig = base64Encode((await alg.sign(raw, keyPair: kp)).bytes);
    release = await Release.verify(spec, Channel.release, raw, sig);
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });
  test(
    'checks signature over original bytes, channel and application',
    () async {
      expect(release.minimum, 11);
      for (final call in [
        Release.verify(spec, Channel.release, [...raw, 32], sig),
        Release.verify(spec, Channel.beta, raw, sig),
        Release.verify(
          UpdateSpec('user', spec.repository, spec.publicKey),
          Channel.release,
          raw,
          sig,
        ),
        Release.verify(
          UpdateSpec('admin', 'Org/Other', spec.publicKey),
          Channel.release,
          raw,
          sig,
        ),
      ]) {
        await expectLater(call, throwsFormatException);
      }
    },
  );
  test('falls back from invalid metadata, rejects stale versions', () async {
    final u = UpdateClient(
      spec,
      MockClient((req) async {
        if (req.url.host == 'cnb.cool') return http.Response('not signed', 200);
        return req.url.path.endsWith('sig')
            ? http.Response(sig, 200)
            : http.Response.bytes(raw, 200);
      }),
    );
    expect((await u.latest(Channel.release, Feed.cnb)).code, 12);
    await expectLater(
      u.latest(Channel.release, Feed.auto, floor: 13),
      throwsFormatException,
    );
  });
  test('resumes from exact Range and only reuses a verified APK', () async {
    final partial = File('${temp.path}/${release.digest}.apk.part');
    await partial.writeAsBytes(bytes.take(3).toList());
    int count = 0;
    final u = UpdateClient(
      spec,
      MockClient((req) async {
        count++;
        expect(req.headers['range'], 'bytes=3-');
        return http.Response.bytes(
          bytes.sublist(3),
          206,
          headers: {'content-range': 'bytes 3-7/8'},
        );
      }),
    );
    for (var i = 0; i < 2; i++) {
      final f = await u.download(release, Feed.github, temp, (_, _) {});
      expect(await f.readAsBytes(), bytes);
    }
    expect(count, 1);
  });
  test('a 200 response to Range replaces partial data', () async {
    await File('${temp.path}/${release.digest}.apk.part').writeAsString('old');
    final u = UpdateClient(
      spec,
      MockClient((req) async => http.Response.bytes(bytes, 200)),
    );
    expect(
      await (await u.download(
        release,
        Feed.auto,
        temp,
        (_, _) {},
      )).readAsBytes(),
      bytes,
    );
  });
  test(
    'corrupt mirror falls back to GitHub, exchanges no credentials',
    () async {
      final seen = <String>[];
      final u = UpdateClient(
        spec,
        MockClient((req) async {
          expect(req.headers.containsKey('Authorization'), false);
          seen.add(req.url.host);
          return req.url.host == 'cnb.cool'
              ? http.Response('fake-apk', 200)
              : http.Response.bytes(bytes, 200);
        }),
      );
      final f = await u.download(release, Feed.auto, temp, (_, _) {});
      expect(await f.readAsBytes(), bytes);
      expect(seen, ['cnb.cool', 'github.com']);
    },
  );
  test('blocks corrupt files, including previously cached files', () async {
    await File('${temp.path}/${release.digest}.apk').writeAsString('fake-apk');
    final u = UpdateClient(
      spec,
      MockClient((req) async => http.Response('fake-apk', 200)),
    );
    await expectLater(
      u.download(release, Feed.auto, temp, (_, _) {}),
      throwsA(isA<HttpException>()),
    );
  });
  test('does not download on mobile data when Wi-Fi is required', () async {
    final u = UpdateClient(
      spec,
      MockClient((req) async => fail('unexpected request')),
    );
    await expectLater(
      u.download(
        release,
        Feed.auto,
        temp,
        (_, _) {},
        allowed: () async => false,
      ),
      throwsA(isA<WifiPaused>()),
    );
  });
}
