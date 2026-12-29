import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:opensource_adminapp/screens/market/controller.dart';
import 'package:opensource_adminapp/services/api_client.dart';

class Client extends ApiClient {
  Client() : super(baseUrl: 'https://example.invalid');
  int checks = 0, polls = 0;
  bool legacy = false;
  final job = <String, dynamic>{
    'ID': 'job',
    'Plugin': 'a',
    'Ended': 0,
    'Phase': '排队',
  };
  @override
  Future<Data> postJson(
    String path, {
    Map<String, String>? query,
    Object? body,
    http.Client? transport,
  }) async {
    expect(path, '$marketBase/check');
    expect(query, {'async': '1'});
    checks++;
    return legacy ? {'fresh': false} : {'accepted': true};
  }

  @override
  Future<Data> getJson(String path, {Map<String, String>? query}) async {
    if (path.endsWith('/reviews')) return {};
    if (path.endsWith('/jobs')) {
      polls++;
      return {
        'jobs': [
          {...job, 'Ended': 10},
        ],
        'checking': false,
        'failed': true,
      };
    }
    return {
      'Platform': 'linux_amd64',
      'Config': <String, dynamic>{},
      'Items': [],
      'Expires': now + 3600,
      'Jobs': [],
      if (!legacy) 'CheckFailed': polls > 0,
    };
  }
}

void main() {
  testWidgets(
    'check runs asynchronously once and can coexist with separate queued plugins',
    (t) async {
      final client = Client();
      final market = MarketController(client);
      addTearDown(market.dispose);
      await market.load();
      await market.load(check: true);
      await market.load(check: true);
      expect(client.checks, 1);
      expect(market.checking, true);
      market.accepted(client.job);
      expect(market.queued('a'), true);
      expect(market.queued('b'), false);
      expect(market.blocked({'ID': 'a'}, '1.0.0'), contains('正在处理'));
      expect(market.remaining, 1);
      await t.pump(const Duration(seconds: 2));
      expect(client.polls, 1);
      expect(market.remaining, 0);
      expect(market.installedRevision, 1);
      expect(market.checking, false);
      expect(market.offline, true);
    },
  );
  testWidgets('older synchronous checks do not start polling', (t) async {
    final client = Client()..legacy = true;
    final market = MarketController(client);
    await market.load(check: true);
    await t.pump(const Duration(seconds: 2));
    expect(market.offline, true);
    expect(market.checking, false);
    expect(client.polls, 0);
    market.dispose();
  });
}
