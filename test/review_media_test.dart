import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:opensource_adminapp/screens/market/controller.dart';
import 'package:opensource_adminapp/screens/market/media.dart';
import 'package:opensource_adminapp/services/review_vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const origin = 'https://example.invalid';
  const path = '/uploads/20261224/021004_123abcdef456.jpg';
  const image =
      'https://github.com/user-attachments/assets/12345678-1234-1234-1234-123456789abc';
  test('keeps ordered inline images, avoids loading foreign uploads', () {
    final parts = reviewParts(
      'hello\n<img alt="sample" src="$image" onerror="unsafe"/>\n![test]($origin$path) ![](https://other.invalid$path)',
      origin,
    ).toList();
    expect(parts.where((e) => e.image != null).map((e) => e.image), [
      image,
      '$origin$path',
    ]);
    expect(parts.first.text, 'hello\n');
    expect(parts.last.external, 'https://other.invalid$path');
    for (final bad in [
      'https://github.com/login',
      'https://user@example.invalid$path',
      'https://other.invalid/tracker.png',
      'javascript:alert',
      'data:image/png;base64,test',
    ]) {
      expect(reviewParts('<img src="$bad">', origin).single.image, isNull);
    }
  });
  test(
    'README images are resolved against selected release and repository only',
    () {
      const repo = 'https://github.com/org/repo';
      final commit = 'a' * 40;
      final root = 'https://raw.githubusercontent.com/org/repo/$commit/';
      String? resolve(String url) =>
          readmeImage(url, repo, commit, 'payment', 'alipay_open');
      expect(resolve(image), image);
      expect(
        resolve('./images/screen 1.jpg'),
        '${root}plugins/payment/alipay_open/images/screen%201.jpg',
      );
      expect(resolve('/docs/x.png'), '${root}docs/x.png');
      expect(resolve('../../../guide/image.webp'), '${root}guide/image.webp');
      expect(
        resolve('$repo/blob/$commit/image.jpg?raw=true'),
        '${root}image.jpg',
      );
      for (final bad in [
        '//tracker.invalid/a.png',
        'http://example.invalid/a.png',
        '../../../../a.png',
        'bad.svg',
        'https://raw.githubusercontent.com/org/other/main/x.png',
        'https://org:pw@raw.githubusercontent.com/org/repo/main/a.jpg',
      ]) {
        expect(resolve(bad), isNull, reason: bad);
      }
    },
  );
  test('maintainer stars can be filtered but are excluded from average', () {
    final rows = <Data>[
      {'stars': 0, 'owner_stars': 1},
      {'stars': 4},
      {'stars': 0},
    ];
    expect(rows.map(displayedStars), [1, 4, 0]);
    expect(score(rows), (4, 1));
  });
  test('saved GitHub identity is isolated by site and administrator', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final vault = ReviewVault(origin, 1);
    await vault.save('alice', 'sample', repository: 'images');
    expect((await ReviewVault(origin, 1).read())?.repository, 'images');
    expect((await ReviewVault(origin, 1).read())?.user, 'alice');
    expect(await ReviewVault(origin, 2).read(), isNull);
    expect(await ReviewVault('https://another.invalid', 1).read(), isNull);
    await vault.clear();
    expect(await vault.read(), isNull);
  });
}
