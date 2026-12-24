import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:opensource_adminapp/services/review_vault.dart';
import 'package:opensource_adminapp/screens/market/media.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:opensource_adminapp/app_state.dart';
import 'package:opensource_adminapp/services/api_client.dart';
import 'package:opensource_adminapp/screens/market/market.dart';
import 'package:opensource_adminapp/widgets/console.dart';

class Browser extends UrlLauncherPlatform {
  @override
  Null get linkDelegate => null;
  late Uri uri;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    uri = Uri.parse(url);
    return true;
  }
}

class MarketState extends AppState {
  @override
  final MarketClient apiClient = MarketClient();
}

class MarketClient extends ApiClient {
  MarketClient() : super(baseUrl: 'https://example.invalid');
  final writes = <Map<String, dynamic>>[];
  final job = {
    'Plugin': 'example',
    'ID': 'a' * 32,
    'Ended': 0,
    'Phase': '下载',
    'Version': '2.0.0',
    'Size': 100,
    'Bytes': 34,
  };
  bool native = false;
  bool denied = false;
  bool legacy = false, expired = false, locked = false;
  int polls = 0;
  List<Map<String, dynamic>>? customReviews;
  final item = <String, dynamic>{
    'ID': 'example',
    'Title': '示例支付',
    'Author': '示例',
    'Publisher': 'xiaohei',
    'Category': 'payment',
    'Current': '1.0.0',
    'Latest': '2.0.0',
    'Update': true,
    'Versions': <Map<String, dynamic>>[
      {
        'Version': '2.0.0',
        'Platforms': {
          'linux_amd64': {
            'Size': 100,
            'Sources': [
              {'source_id': 'github', 'enabled': true},
            ],
          },
        },
      },
    ],
  };
  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
  }) async {
    if (path.endsWith('/profile')) return {'id': 1};
    if (path.endsWith('/operation-auth/status')) {
      return {'native': native, 'verified': native, 'expires_at': 0};
    }
    if (path.endsWith('/plugins')) return {'items': []};
    expect(path, startsWith('/admin/api/v1/plugin-market/'));
    if (denied) throw ApiException(status: 403, message: 'denied');
    if (legacy) throw ApiException(status: 404, message: '');
    if (path.endsWith('/jobs')) {
      polls++;
      return {
        'jobs': [
          {...job, 'Ended': 100},
        ],
      };
    }
    if (path.endsWith('/reviews')) {
      return {
        'example':
            customReviews ??
            [
              {'stars': 4, 'user': 'sample', 'body': '好用'},
              {'stars': 0},
            ],
      };
    }
    return {
      'Items': [item],
      'Platform': 'linux_amd64',
      'Expires': expired ? 1 : 4102444800,
      'Config': {
        'Mode': 'auto',
        'Index': 'auto',
        'Channel': 'release',
        'Keep': 3,
        'Preferences': {
          'example': {'Locked': locked},
          'other': {'Locked': true},
        },
        'AllowLocal': true,
      },
      'Local': [
        {'ID': 'payment/demo', 'Hash': 'c' * 64, 'Status': 'unsigned'},
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> postJson(
    String path, {
    Map<String, String>? query,
    Object? body,
    http.Client? transport,
  }) async {
    expect(path, startsWith('/admin/api/v1/plugin-market/'));
    if (path.endsWith('/reviews/refresh')) {
      return {
        'fresh': true,
        'reviews': await getJson('/admin/api/v1/plugin-market/reviews'),
      };
    }
    final payload = body as Map<String, dynamic>;
    writes.add(payload);
    if (path.endsWith('/plan')) {
      return {
        'ID': 'example',
        'Version': '2.0.0',
        'Current': '1.0.0',
        'Action': payload['backup'] == '' ? '升级' : '回滚',
        'Backup': payload['backup'],
        'Sources': [
          {'source_id': 'cnb'},
          {'source_id': 'github'},
        ],
        'Platform': 'linux_amd64',
        'Token': 'b' * 32,
        'Active': 2,
        'Instances': 3,
        'Digest': 'f' * 64,
        'Until': 4102444800,
        'Size': 100,
      };
    }
    if (path.endsWith('/check')) return {'fresh': false};
    expect(path, endsWith('/action'));
    return {'job': job};
  }
}

void main() {
  Future<MarketClient> open(
    WidgetTester t, {
    bool legacy = false,
    bool locked = false,
    bool expired = false,
  }) async {
    t.view.physicalSize = const Size(320, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = MarketState();
    final client = s.apiClient
      ..legacy = legacy
      ..locked = locked
      ..expired = expired;
    await t.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: s,
        child: MaterialApp(theme: consoleTheme(), home: const PluginCenter()),
      ),
    );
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

  testWidgets(
    'phone preview requires explicit confirmation, polls until finished',
    (t) async {
      final c = await open(t);
      expect(find.textContaining('4.0 分'), findsOneWidget);
      await tap(t, '升级');
      expect(c.writes.single, {
        'id': 'example',
        'version': '2.0.0',
        'mode': '',
        'source': '',
        'backup': '',
      });
      expect(find.textContaining('2 个'), findsWidgets);
      final code = find.byKey(const Key('market-code'));
      await t.enterText(code, '01234');
      await t.pump();
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '确认升级'))
            .onPressed,
        isNull,
      );
      await t.enterText(code, '012345');
      await t.pump();
      await tap(t, '确认升级');
      expect(c.writes.last, {
        'action': 'install',
        'token': 'b' * 32,
        'code': '012345',
      });
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(c.polls, 1);
      await t.pump(const Duration(seconds: 3));
      expect(c.polls, 1);
    },
  );
  testWidgets('verified native session requires confirmation but omits code', (
    t,
  ) async {
    final c = await open(t);
    c.native = true;
    await tap(t, '升级');
    expect(c.writes, hasLength(1));
    expect(find.byKey(const Key('market-code')), findsNothing);
    await tap(t, '确认升级');
    expect(c.writes.last, {'action': 'install', 'token': 'b' * 32});
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
  });
  testWidgets('legacy host still has installed controls', (t) async {
    final c = await open(t, legacy: true);
    expect(find.textContaining('只读目录'), findsNothing);
    expect(find.text('安装插件'), findsNothing);
    expect(find.text('支付宝开放平台'), findsNothing);
    expect(c.writes, isEmpty);
    expect(find.text('暂无插件'), findsOneWidget);
  });
  testWidgets('locked version and expired security prevent plan', (t) async {
    final c = await open(t, locked: true);
    expect(
      t.widget<FilledButton>(find.widgetWithText(FilledButton, '升级')).onPressed,
      isNull,
    );
    c.locked = false;
    c.expired = true;
    await tap(t, '检查更新');
    expect(find.textContaining('安全信息已过期'), findsWidgets);
    expect(c.writes.single, isEmpty);
    expect(
      t.widget<FilledButton>(find.widgetWithText(FilledButton, '升级')).onPressed,
      isNull,
    );
  });
  testWidgets('native detail and all compact tabs fit', (t) async {
    final c = await open(t);
    await tap(t, '查看详情');
    for (final tab in ['功能与权限', '版本管理', '评价与讨论']) {
      await tap(t, tab);
      expect(t.takeException(), isNull);
    }
    await t.pageBack();
    await t.pumpAndSettle();
    for (final tab in ['已安装', '任务记录', '源与信任']) {
      await tap(t, tab);
      expect(t.takeException(), isNull);
    }
    expect(c.writes, isEmpty);
  });

  testWidgets('risk approval binds both exact phrase and file hash', (t) async {
    final c = await open(t);
    await tap(t, '源与信任');
    await tap(t, '核对风险');
    await t.enterText(find.byKey(const Key('market-code')), '012345');
    await t.pump();
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, '确认提交'))
          .onPressed,
      isNull,
    );
    await t.enterText(find.byKey(const Key('risk')), '我接受运行此未签名插件的风险');
    await t.pump();
    await tap(t, '确认提交');
    expect(c.writes.single, {
      'action': 'trust',
      'hash': 'c' * 64,
      'id': 'payment/demo',
      'confirmation': '我接受运行此未签名插件的风险',
      'code': '012345',
    });
  });
  testWidgets('unrelated plugin preferences survive settings changes', (
    t,
  ) async {
    final c = await open(t);
    await tap(t, '源与信任');
    await tap(t, '允许逐个授权未签名插件');
    await tap(t, '保存设置');
    expect(find.textContaining('清除全部已授权文件'), findsOneWidget);
    await t.enterText(find.byKey(const Key('market-code')), '123456');
    await t.pump();
    await tap(t, '确认提交');
    final s = c.writes.single;
    expect(s['action'], 'settings');
    expect(s['settings']['Preferences']['other']['Locked'], true);
    expect(s['settings']['AllowLocal'], false);
  });
  testWidgets('rollback selects backup and cancel never applies', (t) async {
    final c = await open(t);
    c.item['Backups'] = [
      {'ID': 'd' * 32, 'Version': '2.0.0', 'Date': 1234},
    ];
    await tap(t, '查看详情');
    await tap(t, '版本管理');
    await tap(t, '回滚');
    expect(find.text('确认回滚'), findsOneWidget);
    await tap(t, '取消');
    expect(c.writes.single, {
      'id': 'example',
      'mode': '',
      'source': '',
      'backup': 'd' * 32,
      'version': '2.0.0',
    });
  });
  testWidgets('mismatched digest cannot be submitted', (t) async {
    final c = await open(t);
    c.item['Versions'][0]['Platforms']['linux_amd64']['SHA256'] = 'e' * 64;
    await tap(t, '升级');
    expect(find.textContaining('计划信息不匹配'), findsOneWidget);
    expect(find.byKey(const Key('market-code')), findsNothing);
    expect(c.writes.length, 1);
  });
  testWidgets('declined access keeps only installed and makes no writes', (
    t,
  ) async {
    final c = await open(t);
    c.denied = true;
    await tap(t, '检查更新');
    expect(find.text('暂无插件'), findsOneWidget);
    expect(find.text('插件市场'), findsNothing);
    expect(c.writes.single, isEmpty);
  });
  testWidgets(
    'search and category narrow the list, changing tabs resets filters',
    (t) async {
      await open(t);
      await t.enterText(find.byType(TextField), 'example');
      await t.pumpAndSettle();
      expect(find.text('示例支付'), findsOneWidget);
      await tap(t, '短信');
      expect(find.text('没有匹配的插件'), findsOneWidget);
      await tap(t, '可用更新(1)');
      expect(find.text('示例支付'), findsOneWidget);
    },
  );
  test('accept only public HTTPS mirror directories with distinct IDs', () {
    final mirror = <String, dynamic>{
      'source_id': 'foo',
      'url': 'https://mirror.example.org/releases',
      'priority': 0,
      'enabled': true,
    };
    final config = {
      'Mirrors': [mirror],
    };
    expect(validateMirrors(config), isNull);
    for (final url in [
      'http://mirror.com',
      'https://user:pass@test.com',
      'https://192.168.1.1',
      'https://test.com:8050',
      'https://test.com?token=t',
      'https://localhost',
    ]) {
      mirror['url'] = url;
      expect(validateMirrors(config), isNotNull);
    }
    mirror['url'] = 'https://mirror.example.org';
    mirror['source_id'] = 'github';
    expect(validateMirrors(config), isNotNull);
  });

  testWidgets(
    'capabilities use individual labels, including unavailable features',
    (t) async {
      final c = await open(t);
      c.item['Permissions'] = ['网络访问', '本机原生执行'];
      c.item['Versions'][0]['Capabilities'] = {
        'automation': {
          'features': ['catalog_sync', 'vnc', 'port_mapping'],
          'not_supported_reasons': {'backup': '上游未提供备份'},
        },
      };
      await tap(t, '查看详情');
      await tap(t, '功能与权限');
      for (final text in [
        '网络访问',
        '本机原生执行',
        '同步商品目录',
        'VNC 远程控制',
        '端口映射',
        '上游未提供备份',
      ]) {
        expect(find.text(text), findsOneWidget);
      }
      expect(find.textContaining('catalog_sync'), findsNothing);
    },
  );
  testWidgets('version selection changes target without starting an install', (
    t,
  ) async {
    final c = await open(t);
    c.item['Versions'].insert(0, <String, dynamic>{
      'Version': '1.0.0',
      'Notes': '首个版本',
      'Platforms': c.item['Versions'][0]['Platforms'],
    });
    await tap(t, '查看详情');
    await tap(t, '版本管理');
    expect(find.text('目标版本'), findsNothing);
    await tap(t, '首个版本');
    expect(find.text('重新安装'), findsOneWidget);
    expect(c.writes, isEmpty);
    await tap(t, '更新偏好');
    expect(find.text('跳过 v1.0.0'), findsOneWidget);
  });
  testWidgets('payment methods and boolean capabilities render separately', (
    t,
  ) async {
    final c = await open(t);
    c.item['Versions'][0]['Capabilities'] = {
      'payment': {
        'methods': ['alipay', 'wechat_h5'],
        'refund': true,
        'close': false,
      },
    };
    await tap(t, '查看详情');
    await tap(t, '功能与权限');
    for (final label in [
      '支付功能',
      '支付宝',
      '微信 H5 支付',
      '退款',
      '关闭订单',
      '支持 3 项',
      '不支持',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(c.writes, isEmpty);
  });
  testWidgets(
    'GitHub attachment is the default and pasting keeps a draft without a site upload',
    (t) async {
      final c = await open(t);
      c.item['Discussion'] = 42;
      await tap(t, '查看详情');
      await tap(t, '评价与讨论');
      await tap(t, '添加图片');
      expect(find.text('粘贴 GitHub 附件'), findsOneWidget);
      expect(find.text('从设备选图'), findsOneWidget);
      const url =
          'https://github.com/user-attachments/assets/6850428d-11c7-4247-b5f1-8420417b413a';
      final input = find.byKey(const Key('review-body'));
      await t.enterText(input, '<img width="30" src="$url" />');
      await t.pumpAndSettle();
      expect(find.byTooltip('移除图片'), findsOneWidget);
      await t.enterText(input, '![photo]($url)');
      await t.pumpAndSettle();
      expect(find.byTooltip('移除图片'), findsOneWidget);
      await t.enterText(input, '文字');
      await t.pumpAndSettle();
      await tap(t, '预览');
      expect(find.text('文字'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is MarketImage && w.url == url),
        findsOneWidget,
      );
      expect(c.writes, isEmpty);
    },
  );
  for (final topic in [0, 42]) {
    testWidgets('review opens browser login with safe return target $topic', (
      t,
    ) async {
      final original = UrlLauncherPlatform.instance;
      final browser = Browser();
      UrlLauncherPlatform.instance = browser;
      final messenger = t.binding.defaultBinaryMessenger;
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(() {
        UrlLauncherPlatform.instance = original;
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      final c = await open(t);
      c.item['Discussion'] = topic;
      await tap(t, '查看详情');
      await tap(t, '评价与讨论');
      if (topic > 0) await tap(t, '评价 v2.0.0');
      final star = find.byTooltip('4 星');
      await t.ensureVisible(star);
      await t.pumpAndSettle();
      await t.tap(star);
      await t.enterText(find.byKey(const Key('review-body')), '体验不错');
      await t.pumpAndSettle();
      await t.drag(find.byType(ListView).last, const Offset(0, 650));
      await t.pumpAndSettle();
      await tap(t, '功能与权限');
      await tap(t, '评价与讨论');
      expect(find.text('体验不错'), findsOneWidget);
      await tap(t, '复制并前往 GitHub');
      expect(copied, startsWith('/rate 4\nversion: 2.0.0\n体验不错'));
      expect(browser.uri.origin, 'https://github.com');
      expect(browser.uri.path, '/login');
      expect(browser.uri.queryParameters, {
        'return_to':
            '/XiaoheiCloud/xiaoheiFS-Registry/discussions${topic == 0 ? '' : '/42'}',
      });
      expect(c.writes, isEmpty);
      if (topic == 0) expect(copied, contains('示例支付'));
    });
  }
  testWidgets(
    'multiple reviews, replies and images paginate without replacing earlier comments',
    (t) async {
      final c = await open(t);
      c.item['Discussion'] = 1;
      const pic =
          'https://github.com/user-attachments/assets/12345678-1234-1234-1234-123456789abc';
      c.customReviews = [
        <String, dynamic>{
          'user': 'admin',
          'owner_stars': 1,
          'stars': 0,
          'body': '配图\n<img src="$pic">',
          'time': '2026-10-02T12:34:56Z',
          'upvotes': 2,
          'url':
              'https://github.com/XiaoheiCloud/xiaoheiFS-Registry/discussions/1#discussioncomment-7',
          'replies': [
            <String, dynamic>{'user': 'bob', 'body': '回复配图\n![]($pic)'},
          ],
        },
        for (int i = 8; i > 0; i--)
          <String, dynamic>{
            'user': 'viewer',
            'body': '评论$i',
            'time': '2026-09-0${i}T12:34:56Z',
            'stars': 4,
          },
      ];
      await tap(t, '查看详情');
      await tap(t, '评价与讨论');
      expect(find.text('维护者 · 不计入均分'), findsOneWidget);
      expect(find.text('配图'), findsOneWidget);
      expect(find.text('回复配图'), findsOneWidget);
      expect(find.byType(MarketImage), findsNWidgets(2));
      expect(find.text('4.0 分 · 8 人 · 9 条讨论'), findsOneWidget);
      expect(find.text('评论8'), findsOneWidget);
      expect(find.text('评论1'), findsNothing);
      await tap(t, '加载更多（剩余 1 条）');
      expect(find.text('评论1'), findsOneWidget);
      expect(find.text('评论8'), findsOneWidget);
      await tap(t, '回复');
      expect(find.text('回复 admin'), findsOneWidget);
      expect(c.writes, isEmpty);
    },
  );
  testWidgets(
    'plugin README renders HTML and Markdown images using selected commit',
    (t) async {
      final c = await open(t);
      c.item['Repo'] = 'https://github.com/org/repo';
      c.item['plugin_id'] = 'pay';
      final v = c.item['Versions'][0];
      v['Commit'] = 'f' * 40;
      v['Readme'] =
          '图示\n\n![介绍](./img/example.jpg)\n\n<img src="/docs/home.png">\n\n![](https://other.invalid/tracker.png)';
      await tap(t, '查看详情');
      final urls = t
          .widgetList<MarketImage>(find.byType(MarketImage))
          .map((img) => img.url);
      expect(urls, [
        'https://raw.githubusercontent.com/org/repo/${'f' * 40}/plugins/payment/pay/img/example.jpg',
        'https://raw.githubusercontent.com/org/repo/${'f' * 40}/docs/home.png',
      ]);
    },
  );
  testWidgets(
    'remembered GitHub account can be removed without showing its token',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = await open(t);
      client.item['Discussion'] = 1;
      final vault = await ReviewVault.forClient(client);
      await vault.save('alice', 'sample-secret');
      await tap(t, '查看详情');
      await tap(t, '评价与讨论');
      await tap(t, 'GitHub · alice · 管理令牌');
      expect(find.text('sample-secret'), findsNothing);
      expect(
        t
            .widget<TextField>(
              find.byKey(const Key('github-review-repository')),
            )
            .controller!
            .text,
        'xiaoheifs-review-images',
      );
      final input = t.widget<TextField>(find.byKey(const Key('github-token')));
      expect(input.obscureText, isTrue);
      expect(input.controller!.text, isEmpty);
      await tap(t, '忘记令牌');
      expect(await vault.read(), isNull);
      expect(find.text('设置 GitHub 令牌'), findsOneWidget);
      expect(client.writes, isEmpty);
    },
  );
}
