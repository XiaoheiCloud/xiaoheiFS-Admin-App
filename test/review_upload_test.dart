import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opensource_adminapp/screens/market/media.dart';
import 'package:opensource_adminapp/services/review_images.dart';

void main() {
  const origin = 'https://admin.example';
  const token = 'test-token';
  const repo = 'alice/xiaoheifs-review-images';
  final sha = 'a' * 40;
  final bytes = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0, 1]);
  final info = {
    'full_name': repo,
    'private': false,
    'archived': false,
    'default_branch': 'main',
    'permissions': {'push': true},
  };
  http.Response response(Object body, [int status = 200]) =>
      http.Response(jsonEncode(body), status);
  test(
    'attachments bypass repository access and accept GitHub editor formats only',
    () async {
      const url =
          'https://github.com/user-attachments/assets/6850428d-11c7-4247-b5f1-8420417b413a';
      for (final sample in [
        url,
        '![photo]($url)',
        '<img width="1080" height="2376" alt="test.png"\n src="$url" />',
      ]) {
        expect(attachmentUrl(sample), url);
      }
      for (final invalid in [
        '$url?token=1',
        url.replaceFirst('github.com', 'github.com.evil'),
        '<img data-src="$url"/>',
        'notes $url',
        '$url $url',
      ]) {
        expect(attachmentUrl(invalid), isNull);
      }
      final host = ReviewImages(
        MockClient((_) async => throw StateError('unexpected image upload')),
      );
      expect(await ReviewPicture.attachment(url).upload(host, '', ''), url);
      const raw = 'https://raw.githubusercontent.com/alice/photos/';
      final full = '$raw$sha/reviews/a00391e8-c943-4d12-8acd-6259789f9804.jpeg';
      expect(reviewParts('![图片]($full)', origin).single.image, full);
    },
  );
  test('only the signed-in user can supply a public gallery name', () {
    expect(ReviewImages.repository('alice', ''), repo);
    expect(
      ReviewImages.repository('alice', 'screenshots'),
      'alice/screenshots',
    );
    for (final invalid in [
      '..',
      '../other',
      'org/repo',
      'https://example.test',
      'bad?ref=main',
    ]) {
      expect(
        () => ReviewImages.repository('alice', invalid),
        throwsFormatException,
      );
    }
  });
  test(
    'uses only the public GitHub repository, pins images to the commit and reuses a successful upload',
    () async {
      final requests = <http.Request>[];
      final host = ReviewImages(
        MockClient((request) async {
          requests.add(request);
          expect(request.url.origin, 'https://api.github.com');
          expect(request.headers['authorization'], 'Bearer $token');
          expect(request.followRedirects, isFalse);
          if (request.method == 'GET') {
            expect(request.url.path, '/repos/$repo');
            return response(info);
          }
          expect(request.method, 'PUT');
          expect(
            request.url.pathSegments.last,
            matches(
              RegExp(r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}\.png$'),
            ),
          );
          expect(
            request.url.path,
            startsWith('/repos/$repo/contents/reviews/'),
          );
          expect(jsonDecode(request.body)['content'], base64Encode(bytes));
          return response({
            'commit': {'sha': sha},
          }, 201);
        }),
      );
      await host.check(token, repo);
      final pic = ReviewPicture(bytes, 'review.png');
      final url = await pic.upload(host, token, repo);
      expect(
        url,
        'https://raw.githubusercontent.com/$repo/$sha/reviews/${requests.last.url.pathSegments.last}',
      );
      expect(await pic.upload(host, token, repo), url);
      expect(requests.length, 2);
      expect(reviewParts('![图]($url)', origin).single.image, url);
      for (final invalid in [
        url.replaceFirst('raw.githubusercontent.com', 'foo.example'),
        url.replaceFirst(sha, 'main'),
        '$url?token=x',
        url.replaceFirst('.png', '.svg'),
      ]) {
        expect(reviewParts('![图]($invalid)', origin).single.image, isNull);
      }
    },
  );
  test(
    'missing, inaccessible and private galleries never cause writes',
    () async {
      final methods = <String>[];
      final host = ReviewImages(
        MockClient((r) async {
          methods.add(r.method);
          return response({}, 404);
        }),
      );
      await expectLater(host.check(token, repo), throwsFormatException);
      expect(methods, ['GET']);
      for (final wrong in [
        {'private': true},
        {
          'permissions': {'push': false},
        },
        {'full_name': 'bob/other'},
        {'archived': true},
      ]) {
        final bad = ReviewImages(
          MockClient((r) async => response({...info, ...wrong})),
        );
        await expectLater(bad.check(token, repo), throwsFormatException);
      }
    },
  );
  test(
    'rejects redirects, permission errors and malformed upload responses without fallback',
    () async {
      for (final code in [302, 403, 404, 409, 422, 500, 201]) {
        final urls = <Uri>[];
        final host = ReviewImages(
          MockClient((r) async {
            urls.add(r.url);
            return response({'url': '$origin/uploads/a.png'}, code);
          }),
        );
        final pic = ReviewPicture(bytes, 'review.png');
        await expectLater(pic.upload(host, token, repo), throwsFormatException);
        expect(urls.single.origin, 'https://api.github.com');
      }
    },
  );
}
