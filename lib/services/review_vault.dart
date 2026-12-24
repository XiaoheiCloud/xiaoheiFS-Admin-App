import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api_client.dart';

typedef ReviewLogin = ({String user, String token, String repository});

class ReviewVault {
  ReviewVault(String site, int admin)
    : _key = 'review.github.1.${base64Url.encode(utf8.encode(site))}.$admin';
  final String _key;
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static Future<ReviewVault> forClient(ApiClient api) async {
    final result = await api.getJson('/admin/api/v1/profile');
    final profile = result['data'] is Map ? result['data'] : result;
    final id = int.tryParse(profile['id'].toString());
    if (id == null || id <= 0) throw const FormatException('无法识别管理员账号');
    final site = Uri.parse(api.baseUrl);
    return ReviewVault(
      site.origin + site.path.replaceFirst(RegExp(r'/+$'), ''),
      id,
    );
  }

  Future<ReviewLogin?> read() async {
    final value = await _storage.read(key: _key);
    if (value == null) return null;
    final record = jsonDecode(value);
    return (
      user: record['user'] as String,
      token: record['token'] as String,
      repository: record['repository'] as String? ?? '',
    );
  }

  Future<void> save(String user, String token, {String repository = ''}) =>
      _storage.write(
        key: _key,
        value: jsonEncode({
          'user': user,
          'token': token,
          'repository': repository,
        }),
      );
  Future<void> clear() => _storage.delete(key: _key);
}
