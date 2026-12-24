import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

/// Comment images go straight from the device to the viewer's public repository.
/// This client has no site credentials or fallback to the CMS media library.
class ReviewImages {
  ReviewImages(this.client);
  final http.Client client;
  static const defaultName = 'xiaoheifs-review-images';
  static final _name = RegExp(r'^[A-Za-z0-9_.-]{1,100}$');
  static String repository(String viewer, String name) {
    name = name.trim();
    if (name.isEmpty) name = defaultName;
    if (!RegExp(r'^[a-zA-Z0-9-]{1,39}$').hasMatch(viewer) ||
        !_name.hasMatch(name) ||
        name == '.' ||
        name == '..') {
      throw const FormatException('请填写当前 GitHub 账号下的仓库名，无需填写网址或用户名。');
    }
    return '$viewer/$name';
  }

  Future<http.Response> _request(
    String token,
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final req = http.Request(method, Uri.https('api.github.com', path))
      ..followRedirects = false
      ..headers.addAll({
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'Cache-Control': 'no-store',
      });
    if (body != null) {
      req.headers['Content-Type'] = 'application/json; charset=utf-8';
      req.bodyBytes = utf8.encode(jsonEncode(body));
    }
    return client
        .send(req)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 45));
  }

  void _check(http.Response response, String repo) {
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is! Map ||
        data['full_name']?.toString().toLowerCase() != repo.toLowerCase() ||
        data['private'] != false ||
        data['archived'] == true ||
        data['disabled'] == true ||
        data['visibility'] != null && data['visibility'] != 'public') {
      throw const FormatException('请使用本人可写、未归档的 GitHub 公开仓库。');
    }
    if (data['permissions']?['push'] == false) {
      throw const FormatException('图床令牌缺少该仓库的 Contents 写入权限。');
    }
  }

  Future<void> check(String token, String repo) async {
    final res = await _request(token, 'GET', '/repos/$repo');
    if (res.statusCode == 404) {
      throw FormatException('找不到 $repo，请先在 GitHub 创建公开仓库，或检查令牌的仓库授权。');
    }
    if (res.statusCode != 200) {
      throw const FormatException('无法访问 GitHub 图库，请检查仓库名、令牌权限和网络。');
    }
    _check(res, repo);
  }

  static String imageName(String extension) {
    if (!['jpg', 'jpeg', 'png', 'gif', 'webp'].contains(extension)) {
      throw const FormatException('不支持的图片格式。');
    }
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final id = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final uuid =
        '${id.substring(0, 8)}-${id.substring(8, 12)}-${id.substring(12, 16)}-${id.substring(16, 20)}-${id.substring(20)}';
    return '$uuid.${extension == 'jpg' ? 'jpeg' : extension}';
  }

  Future<String> put(
    String token,
    String repo,
    String name,
    Uint8List bytes,
  ) async {
    if (!RegExp(
          r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\.(?:jpeg|png|gif|webp)$',
        ).hasMatch(name) ||
        bytes.isEmpty ||
        bytes.length > 5 * 1024 * 1024) {
      throw const FormatException('请选择 5 MB 以内的图片。');
    }
    final path = 'reviews/$name';
    final res = await _request(token, 'PUT', '/repos/$repo/contents/$path', {
      'message': '上传插件市场评论配图',
      'content': base64Encode(bytes),
    });
    if (res.statusCode != 201) {
      throw const FormatException(
        'GitHub 图片上传失败。请检查图库仓库的 Contents 读写权限和分支保护规则，或前往原帖添加图片。',
      );
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    final sha = data is Map && data['commit'] is Map
        ? data['commit']['sha']
        : null;
    if (sha is! String || !RegExp(r'^[0-9a-f]{40}$').hasMatch(sha)) {
      throw const FormatException('GitHub 未返回有效的图片版本，评论尚未发布。');
    }
    return 'https://raw.githubusercontent.com/$repo/$sha/$path';
  }
}
